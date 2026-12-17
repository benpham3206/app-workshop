#if MODULE_SYNC_CLOUDKIT
import Foundation

/// One edit. It is never changed after it is made, and an edit adds one of these and changes none.
nonisolated struct SyncRevision: Equatable, Sendable {
    var id: SyncID
    var item: SyncID
    /// The head of the item when this edit was made. Nil for the first edit of an item.
    var parent: SyncID?
    /// A logical clock: one more than the greatest counter the writer held when it made the edit.
    var counter: Int64
    var writer: SyncID
    var content: JSONValue
    /// Fields a newer build wrote. They go back to disk as they came.
    var unknown: [String: JSONValue] = [:]

    /// Whether `left` comes before `right`: counter, then writer id, then revision id.
    static func precedes(_ left: SyncRevision, _ right: SyncRevision) -> Bool {
        if left.counter != right.counter { return left.counter < right.counter }
        if left.writer != right.writer { return left.writer < right.writer }
        return left.id < right.id
    }

    /// The same edit, whatever fields a newer build added.
    func isSameEdit(as other: SyncRevision) -> Bool {
        id == other.id && item == other.item && parent == other.parent && counter == other.counter
            && writer == other.writer && content == other.content
    }
}

/// What this device still owes the service. Each part stays until the service says it has it.
nonisolated struct SyncPending: Equatable, Codable, Sendable {
    /// Revisions, in the order they were made, so a parent goes before its child.
    var revisions: [SyncID] = []
    /// Revisions whose head update has not been accepted.
    var heads: [SyncID] = []
    /// Items whose delete record has not been accepted.
    var deletes: [SyncID] = []
    /// The records the service refused, by record name, with the reason it gave. Each is also in a list above, since
    /// the work is still owed. A record here is not sent again until the person edits its item or the caller asks.
    /// A file written before this field has none.
    var refused: [String: String] = [:]

    init(revisions: [SyncID] = [], heads: [SyncID] = [], deletes: [SyncID] = [], refused: [String: String] = [:]) {
        self.revisions = revisions
        self.heads = heads
        self.deletes = deletes
        self.refused = refused
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        revisions = try container.decode([SyncID].self, forKey: .revisions)
        heads = try container.decode([SyncID].self, forKey: .heads)
        deletes = try container.decode([SyncID].self, forKey: .deletes)
        refused = try container.decodeIfPresent([String: String].self, forKey: .refused) ?? [:]
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(revisions, forKey: .revisions)
        try container.encode(heads, forKey: .heads)
        try container.encode(deletes, forKey: .deletes)
        if !refused.isEmpty { try container.encode(refused, forKey: .refused) }
    }

    private enum CodingKeys: String, CodingKey { case revisions, heads, deletes, refused }

    var isEmpty: Bool { revisions.isEmpty && heads.isEmpty && deletes.isEmpty }
}

nonisolated enum SyncError: Error, Equatable, Sendable {
    /// The clock is at the largest counter a JavaScript number holds exactly, so no edit can follow.
    case counterExhausted
    case itemDeleted(SyncID)
    /// Revisions of the item are held, and none is complete, so there is no head to edit.
    case itemNotAvailable(SyncID)
    case unknownItem(SyncID)
    case duplicateRevision(SyncID)
    /// The file came from a newer build, or could not be read, so nothing may change it.
    case notEditable
    case noAccount
    /// Work made signed out was handed to an account, and that account's file cannot be read now, so the move
    /// cannot tell whether the work arrived. Nothing changed, and the move can be asked for again.
    case destinationUnreadable
    /// A scope with an account may not discard an item's words, because the delete is owed to the service.
    case accountScope
}

nonisolated enum SyncRefusal: Equatable, Sendable {
    case counterOutOfRange
    /// A revision with this id is held, with other contents. A revision never changes, so the held one stays.
    case differsFromHeld
}

nonisolated enum SyncReceived: Equatable, Sendable {
    case stored
    case duplicate
    case refused(SyncRefusal)
}

/// Everything one device holds for one scope, and the rules that change it.
///
/// Every function is pure over this value: the clock, the ids, and the contents come from the caller.
/// A function that can fail throws before it changes anything, so the caller keeps the old value.
nonisolated struct SyncState: Equatable, Sendable {
    /// This installation. A restore takes a new one.
    var writer: SyncID
    /// The greatest counter this device has held, whoever wrote it.
    var clock: Int64 = 0
    var revisions: [SyncID: SyncRevision] = [:]
    var complete: Set<SyncID> = []
    /// Revisions that wait for a parent, by the parent they wait for. Rebuilt on load.
    private(set) var waiting: [SyncID: [SyncID]] = [:]
    /// The head of each live item: its greatest complete revision. A deleted item has none.
    var heads: [SyncID: SyncID] = [:]
    /// Items whose delete record is in force. It never leaves.
    var deleted: Set<SyncID> = []
    var pending = SyncPending()
    /// The accounts that work in this file was handed to and may not have left it. Only a device's file has any.
    /// `SyncCoordinator.assignSignedOutWork` writes it before it writes the account's file and clears it after.
    var handedTo: [String] = []
    /// The service's own state, kept whole. CKSyncEngine hands one over and asks for it back.
    var serviceState: Data?
    /// Fields a newer build wrote at the top of the file.
    var unknown: [String: JSONValue] = [:]

    init(writer: SyncID) {
        self.writer = writer
    }

    /// Builds the state from what a file holds. The waiting list comes from the revisions that are not complete.
    init(
        writer: SyncID, clock: Int64, revisions: [SyncRevision], complete: Set<SyncID>, heads: [SyncID: SyncID],
        deleted: Set<SyncID>, pending: SyncPending, handedTo: [String] = [], serviceState: Data?, unknown: [String: JSONValue]
    ) {
        self.writer = writer
        self.clock = clock
        self.revisions = Dictionary(revisions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        self.complete = complete
        self.heads = heads
        self.deleted = deleted
        self.pending = pending
        self.handedTo = handedTo
        self.serviceState = serviceState
        self.unknown = unknown
        for revision in revisions where !complete.contains(revision.id) {
            if let parent = revision.parent { waiting[parent, default: []].append(revision.id) }
        }
    }

    func head(of item: SyncID) -> SyncRevision? {
        heads[item].flatMap { revisions[$0] }
    }

    /// Whether any revision of the item is held, complete or not.
    func knows(_ item: SyncID) -> Bool {
        deleted.contains(item) || heads[item] != nil || revisions.values.contains { $0.item == item }
    }

    // MARK: Edits made here

    /// Saves an edit. The item's head is its parent, and a new item has no parent.
    @discardableResult
    mutating func save(item: SyncID, revision id: SyncID, content: JSONValue) throws -> SyncRevision {
        guard revisions[id] == nil else { throw SyncError.duplicateRevision(id) }
        guard !deleted.contains(item) else { throw SyncError.itemDeleted(item) }
        let parent = heads[item]
        if parent == nil, revisions.values.contains(where: { $0.item == item }) { throw SyncError.itemNotAvailable(item) }
        guard clock < SyncLimits.maxCounter else { throw SyncError.counterExhausted }
        let revision = SyncRevision(id: id, item: item, parent: parent, counter: clock + 1, writer: writer, content: content)
        revisions[id] = revision
        complete.insert(id)
        heads[item] = id
        clock = revision.counter
        pending.revisions.append(id)
        pending.heads.append(id)
        // A new edit is a reason to try the item's refused records again.
        retryRefused(item: item)
        return revision
    }

    /// Deletes an item. The delete is a record that stays in force, and the item's history stays.
    mutating func delete(item: SyncID) throws {
        guard knows(item) else { throw SyncError.unknownItem(item) }
        guard deleted.insert(item).inserted else { return }
        heads[item] = nil
        pending.deletes.append(item)
    }

    /// Removes an item and its words, for a scope that has never sent anything. Its revisions, its head, and its
    /// pending work leave, so no title or text of it stays in the file. The id stays in `deleted`, so nothing can be
    /// saved under it again and a repeat of an import skips it. A scope with an account cannot do this: the service
    /// holds the words and the delete is owed to it, so `scope` with an account throws `accountScope` and nothing
    /// changes. The rule for an account is still open (`modules/sync/README.md`).
    mutating func discard(item: SyncID, in scope: SyncScope) throws {
        guard scope.account == nil else { throw SyncError.accountScope }
        guard knows(item) else { throw SyncError.unknownItem(item) }
        let gone = Set(revisions.values.filter { $0.item == item }.map(\.id))
        revisions = revisions.filter { !gone.contains($0.key) }
        complete.subtract(gone)
        heads[item] = nil
        deleted.insert(item)
        pending.revisions.removeAll { gone.contains($0) }
        pending.heads.removeAll { gone.contains($0) }
        pending.deletes.removeAll { $0 == item }
        for (parent, children) in waiting {
            let kept = children.filter { !gone.contains($0) }
            waiting[parent] = gone.contains(parent) || kept.isEmpty ? nil : kept
        }
    }

    // MARK: Changes that arrive

    /// Takes a revision from the service. A repeat changes nothing.
    @discardableResult
    mutating func receive(_ revision: SyncRevision) -> SyncReceived {
        guard revision.counter >= 1, revision.counter <= SyncLimits.maxCounter else { return .refused(.counterOutOfRange) }
        if let held = revisions[revision.id] {
            return held.isSameEdit(as: revision) ? .duplicate : .refused(.differsFromHeld)
        }
        revisions[revision.id] = revision
        clock = max(clock, revision.counter)
        if let parent = revision.parent, !complete.contains(parent) {
            waiting[parent, default: []].append(revision.id)
        } else {
            integrate(revision.id)
        }
        return .stored
    }

    /// Takes a delete record. The item has no head from now on, and its history stays.
    mutating func receiveDelete(item: SyncID) {
        deleted.insert(item)
        heads[item] = nil
    }

    /// Makes a revision complete, then each revision that waited for it. A late edit under a deleted item
    /// becomes history and gives the item no head.
    private mutating func integrate(_ first: SyncID) {
        var queue = [first]
        while let next = queue.popLast() {
            guard let revision = revisions[next] else { continue }
            complete.insert(next)
            if !deleted.contains(revision.item) {
                if let held = head(of: revision.item), !SyncRevision.precedes(held, revision) {
                    // The head already holds a greater revision.
                } else {
                    heads[revision.item] = next
                }
            }
            queue += waiting.removeValue(forKey: next) ?? []
        }
    }

    // MARK: A restore

    /// After a backup comes back: a new writer, at the clock the backup held. The old writer may have
    /// used counters after the backup, so it must not use any again.
    mutating func restored(as newWriter: SyncID) {
        writer = newWriter
    }

    // MARK: Records the service refused

    /// The records set aside, with the reasons the service gave, by record name. An edit of an item the person has
    /// deleted since is left out, because nobody waits for it.
    var setAside: [SyncRefused] {
        let gone = pending.revisions.compactMap { revisions[$0] }.filter { deleted.contains($0.item) }
        let moot = Set(gone.flatMap { [SyncRecord.name(revision: $0.id), SyncRecord.name(headOf: $0.item)] })
        return pending.refused.filter { !moot.contains($0.key) }.sorted { $0.key < $1.key }.map { SyncRefused(record: $0.key, reason: $0.value) }
    }

    /// How many records are set aside.
    var setAsideCount: Int { setAside.count }

    /// Sends the set-aside records again with the next batch: those of one item, or all of them. Returns how many.
    @discardableResult
    mutating func retryRefused(item: SyncID? = nil) -> Int {
        guard let item else {
            let count = pending.refused.count
            pending.refused = [:]
            return count
        }
        let ofItem = pending.revisions.compactMap { revisions[$0] }.filter { $0.item == item }
        let names = ofItem.map { SyncRecord.name(revision: $0.id) } + [SyncRecord.name(headOf: item), SyncRecord.name(deleted: item)]
        return names.filter { pending.refused.removeValue(forKey: $0) != nil }.count
    }

    // MARK: Sending

    /// The next batch to send, in the order content must arrive: revisions, then heads, then deletes.
    /// A prefix of that order never holds a head without its revision, so the batch can be cut at the limit.
    ///
    /// A record the service refused stays out until `retryRefused` releases it. A revision that follows a refused
    /// one stays out with it, since the service would hold a revision with no parent, and so does the head that names
    /// it. Everything else goes, deletes included, so one refused record does not block the queue.
    func nextBatch(limit: Int = SyncLimits.batchRecords) -> SyncBatch? {
        var records: [SyncRecord] = []
        var held: Set<SyncID> = []
        for id in pending.revisions {
            guard let revision = revisions[id] else { continue }
            if pending.refused[SyncRecord.name(revision: id)] != nil || revision.parent.map(held.contains) == true {
                held.insert(id)
            } else {
                records.append(.revision(revision))
            }
        }
        // One head record for each item, since a batch holds a record once. The greatest revision stands for the
        // rest of the item's pending heads, which it passes.
        var covered: [SyncID: [SyncID]] = [:]
        var itemOrder: [SyncID] = []
        for id in pending.heads where !held.contains(id) {
            guard let item = revisions[id]?.item, pending.refused[SyncRecord.name(headOf: item)] == nil else { continue }
            if covered[item] == nil { itemOrder.append(item) }
            covered[item, default: []].append(id)
        }
        for item in itemOrder {
            let ids = covered[item] ?? []
            if let top = ids.compactMap({ revisions[$0] }).max(by: SyncRevision.precedes) {
                records.append(.head(item: item, revision: top.id, covers: ids))
            }
        }
        for item in pending.deletes where pending.refused[SyncRecord.name(deleted: item)] == nil {
            records.append(.deleted(item: item))
        }
        guard !records.isEmpty else { return nil }
        return SyncBatch(records: Array(records.prefix(limit)))
    }

    /// Takes the service's answer to a batch. Pending work leaves only for a record the service accepted. A record it
    /// refused is set aside with its reason, and work that follows a refused revision stays, whatever the answer was.
    @discardableResult
    mutating func apply(_ outcomes: [SyncOutcome], to batch: SyncBatch) -> SyncApplied {
        guard outcomes.count == batch.records.count else { return SyncApplied() }
        var applied = SyncApplied()
        var revisionsSent: Set<SyncID> = []
        var headsSent: Set<SyncID> = []
        var deletesSent: Set<SyncID> = []
        var held: Set<SyncID> = []
        for (record, outcome) in zip(batch.records, outcomes) {
            switch (record, outcome) {
            case (.revision(let revision), .saved) where revision.parent.map(held.contains) == true:
                // The service took it, and its parent was refused, so it waits for the parent.
                held.insert(revision.id)
                applied.kept += 1
            case (.revision(let revision), .saved): revisionsSent.insert(revision.id)
            case (.head(_, _, let covers), .saved), (.head(_, _, let covers), .serverHolds): headsSent.formUnion(covers)
            case (.deleted(let item), .saved): deletesSent.insert(item)
            case (_, .refused(let reason)):
                if case .revision(let revision) = record { held.insert(revision.id) }
                pending.refused[record.id] = reason
                applied.refused.append(SyncRefused(record: record.id, reason: reason))
            default: applied.kept += 1
            }
        }
        pending.revisions.removeAll { revisionsSent.contains($0) }
        // A head follows its revision, so one whose revision is still pending stays.
        let stillPending = Set(pending.revisions)
        pending.heads.removeAll { headsSent.contains($0) && !stillPending.contains($0) }
        pending.deletes.removeAll { deletesSent.contains($0) }
        applied.sent = revisionsSent.count + headsSent.count + deletesSent.count
        return applied
    }

    /// Takes a batch of fetched changes. One answer for each revision, in order.
    @discardableResult
    mutating func apply(_ changes: SyncChanges) -> [SyncReceived] {
        var results: [SyncReceived] = []
        for revision in changes.revisions { results.append(receive(revision)) }
        for item in changes.deleted { receiveDelete(item: item) }
        if let state = changes.serviceState { serviceState = state }
        return results
    }

    /// Takes revisions from a signed-out store as this scope's own work: complete, and pending for the service.
    mutating func adopt(_ draft: [SyncRevision]) {
        for revision in draft.sorted(by: SyncRevision.precedes) where revisions[revision.id] == nil {
            receive(revision)
            pending.revisions.append(revision.id)
            pending.heads.append(revision.id)
        }
    }
}
#endif
