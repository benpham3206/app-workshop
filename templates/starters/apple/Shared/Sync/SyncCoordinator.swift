#if MODULE_SYNC_CLOUDKIT
import Foundation

/// What is open: a ready store, or the reason there is none.
nonisolated enum SyncStatus: Equatable, Sendable {
    case ready
    /// A newer build wrote the file. The state shows what this build can read, and nothing can change it.
    case readOnly
    /// The file cannot be read now, such as before the device is unlocked. `reopen()` tries again.
    case locked
    /// The file was not in this format and has been set aside. The scope starts empty under a new writer.
    case setAside(String)
}

/// The rules for accounts. One scope is open at a time, each scope has its own file, and a reply that does not
/// belong to the open session changes nothing.
///
/// This is a value, and the adapter owns it from one place, such as an actor or the main actor. Every function
/// that changes it saves first and reports a failed save to the caller, and the value changes only when the save
/// worked.
nonisolated struct SyncCoordinator: Sendable {
    let files: SyncFiles
    private(set) var session: SyncSession
    private(set) var state: SyncState
    private(set) var status: SyncStatus

    /// The writer of a state that is not open. Nothing is saved under it.
    private static let unopened = SyncID("unopened")!

    /// Opens a scope: its file, or a new one under a new writer. A file that came from a backup gets a new writer.
    init(files: SyncFiles, scope: SyncScope) throws {
        self.files = files
        (session, state, status) = (SyncSession(scope: scope, number: 0), SyncState(writer: Self.unopened), .locked)
        try open(scope)
    }

    /// Opens another scope. The session ends first, so every reply that is still on its way belongs to the old
    /// one. The old scope's file stays as it is.
    mutating func change(to scope: SyncScope) throws {
        guard scope != session.scope else { return }
        session = SyncSession(scope: scope, number: session.number + 1)
        state = SyncState(writer: Self.unopened)
        status = .locked
        try open(scope)
    }

    /// Tries again to open the scope, such as after the device unlocks.
    mutating func reopen() throws {
        try open(session.scope)
    }

    private mutating func open(_ scope: SyncScope) throws {
        let store = files.store(for: scope)
        switch store.load() {
        case .missing:
            let fresh = SyncState(writer: files.newWriter())
            try store.save(fresh)
            (state, status) = (fresh, .ready)
        case .file(let file):
            var loaded = file.state
            if file.installation != files.installation {
                loaded.restored(as: files.newWriter())
                try store.save(loaded)
            }
            (state, status) = (loaded, .ready)
        case .newer(let readable):
            (state, status) = (readable?.state ?? SyncState(writer: files.newWriter()), .readOnly)
        case .locked:
            status = .locked
        case .broken(let reason):
            let fresh = SyncState(writer: files.newWriter())
            try store.save(fresh)
            (state, status) = (fresh, .setAside(reason))
        }
    }

    // MARK: Work made here

    /// Runs one change on a copy, saves the copy in one write, and keeps it only when the write worked.
    mutating func commit<Result>(_ work: (inout SyncState) throws -> Result) throws -> Result {
        guard status == .ready else { throw SyncError.notEditable }
        var next = state
        let result = try work(&next)
        // The service holds an account's words, so no change made here may drop one, or put others under its id.
        // `SyncState.discard` is told a scope and refuses an account's. This asks the open session, so a change that
        // named another scope is refused too.
        guard session.scope.account == nil || state.revisions.allSatisfy({ next.revisions[$0.key]?.isSameEdit(as: $0.value) == true }) else {
            throw SyncError.accountScope
        }
        try files.store(for: session.scope).save(next)
        state = next
        return result
    }

    @discardableResult
    mutating func save(item: SyncID, revision: SyncID, content: JSONValue) throws -> SyncRevision {
        try commit { try $0.save(item: item, revision: revision, content: content) }
    }

    mutating func delete(item: SyncID) throws {
        try commit { try $0.delete(item: item) }
    }

    // MARK: Sending and receiving

    /// The next batch for the open session, or nil when nothing is pending or there is no account to send to.
    func request(limit: Int = SyncLimits.batchRecords) -> SyncRequest? {
        guard status == .ready, session.scope.account != nil, let batch = state.nextBatch(limit: limit) else { return nil }
        return SyncRequest(session: session, batch: batch)
    }

    enum Applied: Equatable, Sendable {
        /// The reply was for an earlier session. Nothing changed.
        case dropped
        case applied
        case sent(SyncApplied)
        /// The fetched changes are saved, except these revisions: one with a counter out of range, or with the id of a
        /// held revision and other contents. The service will not send them again, so the caller has to say so.
        case fetched(refused: [SyncID])
    }

    /// Takes a reply. A reply from another session is dropped, whoever the account was.
    @discardableResult
    mutating func apply(_ reply: SyncReply) throws -> Applied {
        guard reply.session == session, status == .ready else { return .dropped }
        switch reply.body {
        case .unavailable:
            return .applied
        case .sent(let batch, let outcomes):
            return .sent(try commit { $0.apply(outcomes, to: batch) })
        case .fetched(let changes):
            let received = try commit { $0.apply(changes) }
            return .fetched(
                refused: zip(changes.revisions, received).compactMap { revision, answer in
                    if case .refused = answer { revision.id } else { nil }
                })
        }
    }

    // MARK: Records the service refused

    /// How many records the service refused and the core set aside. The work is still owed.
    var setAsideCount: Int { state.setAsideCount }

    /// Sends the set-aside records again with the next batch: those of one item, or all of them. Returns how many.
    @discardableResult
    mutating func retryRefused(item: SyncID? = nil) throws -> Int {
        guard status == .ready else { throw SyncError.notEditable }
        var preview = state
        guard preview.retryRefused(item: item) > 0 else { return 0 }
        return try commit { $0.retryRefused(item: item) }
    }

    // MARK: Signed-out work

    /// Moves the work made with no account to the open account, so that it is in one account's file and in no
    /// other, whatever stops the move. It writes three times, in this order:
    ///
    /// 1. The device's file names the account the work goes to.
    /// 2. The account's file takes the work, and the work is pending there.
    /// 3. The device's file loses the work and the name.
    ///
    /// A stop before a write leaves the files as the writes before it made them, and the next move reads them. A
    /// move looks at the file of each account the device's file names. Work that file holds is that account's, so
    /// it leaves the device's file and goes nowhere else. Work it does not hold never arrived, so it goes to the
    /// open account. When a file it has to read cannot be read now, the move changes nothing and throws
    /// `destinationUnreadable`, because it could not tell which of the two it is.
    ///
    /// An item that a named account holds in part stays in the device's file until that account is open. That
    /// happens when the person edits an item again signed out after a stop: the new edit has a parent that only
    /// the named account holds. Returns how many revisions went to the open account.
    @discardableResult
    mutating func assignSignedOutWork() throws -> Int {
        guard let account = session.scope.account else { throw SyncError.noAccount }
        guard status == .ready else { throw SyncError.notEditable }
        let deviceStore = files.store(for: session.scope.signedOut)
        guard case .file(let file) = deviceStore.load() else { return 0 }
        let plan = try Handoff(device: file.state, to: account, openState: state, files: files, scope: session.scope)
        let emptied = plan.deviceAfter(file.state)
        guard emptied != file.state else { return 0 }
        if !plan.move.isEmpty {
            var noted = file.state
            noted.handedTo = plan.named(account)
            if noted != file.state { try deviceStore.save(noted) }
            try commit { $0.adopt(plan.move) }
        }
        try deviceStore.save(emptied)
        return plan.move.count
    }

    /// What one move does with the device's work, decided from the files and nothing else.
    private struct Handoff {
        /// Revisions that go to the open account.
        var move: [SyncRevision] = []
        /// Items that leave the device's file: moved, or already held by the account they were handed to.
        var leaving: Set<SyncID> = []
        /// The accounts that hold part of an item that stays. The device's file keeps their names.
        var keep: [String] = []

        init(device draft: SyncState, to account: String, openState: SyncState, files: SyncFiles, scope: SyncScope) throws {
            let live = Set(draft.heads.keys)
            var byItem: [SyncID: [SyncRevision]] = [:]
            for revision in draft.revisions.values where live.contains(revision.item) { byItem[revision.item, default: []].append(revision) }
            guard !byItem.isEmpty else { return }
            // What each named account holds of the device's work. The open account's file was read when it opened.
            var held: [String: Set<SyncID>] = [:]
            for name in draft.handedTo {
                let revisions: Set<SyncID>
                if name == account {
                    revisions = Set(openState.revisions.keys)
                } else {
                    switch files.store(for: SyncScope(environment: scope.environment, container: scope.container, account: name)).load() {
                    case .file(let theirs): revisions = Set(theirs.state.revisions.keys)
                    case .missing, .broken: revisions = []
                    case .locked, .newer: throw SyncError.destinationUnreadable
                    }
                }
                held[name] = revisions.intersection(draft.revisions.keys)
            }
            var staying: Set<String> = []
            for (item, revisions) in byItem {
                let ids = Set(revisions.map(\.id))
                let owners = held.filter { !$0.value.isDisjoint(with: ids) }
                let holds = owners.values.reduce(into: Set<SyncID>()) { $0.formUnion($1) }.intersection(ids)
                if holds.isEmpty {
                    // Nothing of it arrived anywhere, so it goes to the open account.
                    move += revisions.filter { draft.complete.contains($0.id) }
                    leaving.insert(item)
                } else if holds == ids {
                    // The account it was handed to holds all of it.
                    leaving.insert(item)
                } else if owners.keys.allSatisfy({ $0 == account }) {
                    // The open account holds the first part, and the rest follows its parent.
                    move += revisions.filter { draft.complete.contains($0.id) && !holds.contains($0.id) }
                    leaving.insert(item)
                } else {
                    staying.formUnion(owners.keys)
                }
            }
            move.sort(by: SyncRevision.precedes)
            keep = staying.sorted()
        }

        /// The names the device's file holds while the account's file takes the work.
        func named(_ account: String) -> [String] { Set(keep).union([account]).sorted() }

        /// The device's file once the move is done: without the items that left, and naming only the accounts that
        /// hold part of an item that stays.
        func deviceAfter(_ draft: SyncState) -> SyncState {
            var next = draft
            next.handedTo = keep
            guard !leaving.isEmpty else { return next }
            let gone = Set(draft.revisions.values.filter { leaving.contains($0.item) }.map(\.id))
            next.revisions = draft.revisions.filter { !gone.contains($0.key) }
            next.complete.subtract(gone)
            for item in leaving { next.heads[item] = nil }
            // Nothing sends from a file with no account, so its pending list means nothing once work leaves.
            next.pending = SyncPending()
            return next
        }
    }
}
#endif
