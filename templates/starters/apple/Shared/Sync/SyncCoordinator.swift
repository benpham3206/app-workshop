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

/// One change to an item, for `SyncCoordinator.edit`.
nonisolated enum SyncEdit: Equatable, Sendable {
    case save(item: SyncID, revision: SyncID, content: JSONValue)
    /// Removes the item and its words. See `SyncState.discard`.
    case discard(item: SyncID)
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

    /// Makes several changes in one write, all or none. A discard is refused in a scope with an account, where the
    /// delete is owed to the service, and nothing changes.
    mutating func edit(_ edits: [SyncEdit]) throws {
        if session.scope.account != nil, edits.contains(where: { if case .discard = $0 { true } else { false } }) {
            throw SyncError.accountScope
        }
        try commit { state in
            for edit in edits {
                switch edit {
                case .save(let item, let revision, let content): try state.save(item: item, revision: revision, content: content)
                case .discard(let item): try state.discard(item: item)
                }
            }
        }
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

    // MARK: Signed-out work

    /// Moves the work made with no account to the open account. It becomes pending there, and it leaves the
    /// device's file only after the account's file holds it, so a stop in between repeats the move and loses nothing.
    @discardableResult
    mutating func assignSignedOutWork() throws -> Int {
        guard session.scope.account != nil else { throw SyncError.noAccount }
        guard status == .ready else { throw SyncError.notEditable }
        let deviceStore = files.store(for: session.scope.signedOut)
        guard case .file(let file) = deviceStore.load() else { return 0 }
        var draft = file.state
        let live = Set(draft.heads.keys)
        let moving = draft.revisions.values.filter { live.contains($0.item) && draft.complete.contains($0.id) }
        guard !moving.isEmpty else { return 0 }
        try commit { $0.adopt(moving) }
        draft.revisions = draft.revisions.filter { !live.contains($0.value.item) }
        draft.complete.subtract(moving.map(\.id))
        draft.heads = [:]
        draft.pending = SyncPending()
        try deviceStore.save(draft)
        return moving.count
    }
}
