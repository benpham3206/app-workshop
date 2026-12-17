import Foundation

/// A record the service refuses. The model has no refusal, so no history reaches it, and these checks hold what the
/// cases show at the edges: the limit of a batch, a service that does not follow the order, a file from before,
/// and what the caller can read.
enum RefusalChecks {
    static func id(_ text: String) -> SyncID { SyncID(text)! }

    static func all(root: URL) -> [UnitChecks.Result] {
        [
            UnitChecks.check("a-refused-record-is-set-aside-with-its-reason-and-saved-with-the-rest") { try savedWithTheRest(root) },
            UnitChecks.check("a-refused-record-does-not-take-a-place-in-a-full-batch") { try fullBatch() },
            UnitChecks.check("a-revision-after-a-refused-one-and-the-head-that-names-it-wait-and-other-items-go") { try followersWait() },
            UnitChecks.check("a-service-that-takes-a-child-of-a-refused-revision-does-not-clear-it-from-the-queue") { try lenientService() },
            UnitChecks.check("a-new-edit-sets-free-the-records-of-its-item-and-no-others") { try newEdit() },
            UnitChecks.check("the-caller-sets-free-one-item-or-all-and-a-call-with-nothing-set-aside-writes-nothing") { try callerAsks(root) },
            UnitChecks.check("a-refused-delete-is-set-aside-and-the-other-deletes-go") { try refusedDelete() },
            UnitChecks.check("a-refused-edit-of-an-item-the-person-deleted-is-not-counted") { try deletedItem() },
            UnitChecks.check("a-file-written-before-set-aside-records-opens-with-none") { try olderFile(root) },
        ]
    }

    /// A state with the given items, each saved once, and the batch the core would send for it.
    static func state(_ items: [String]) throws -> SyncState {
        var state = SyncState(writer: id("w"))
        for (number, item) in items.enumerated() { try state.save(item: id(item), revision: id("r\(number + 1)"), content: .integer(Int64(number))) }
        return state
    }

    static func refuse(_ state: inout SyncState, _ names: [String], reason: String = "too large") throws -> SyncBatch {
        guard let batch = state.nextBatch() else { throw UnitChecks.Problem("There was no batch to send.") }
        let outcomes: [SyncOutcome] = batch.records.map { names.contains($0.id) ? .refused(reason) : .retry }
        state.apply(outcomes, to: batch)
        return batch
    }

    static func names(_ batch: SyncBatch?) -> [String] { batch?.records.map(\.id) ?? [] }

    static func savedWithTheRest(_ root: URL) throws {
        let disk = MemoryDisk()
        let files = UnitChecks.files(disk, root: root)
        var coordinator = try SyncCoordinator(files: files, scope: UnitChecks.scope)
        try coordinator.save(item: id("note"), revision: id("r1"), content: .string("first"))
        let request = try coordinator.request().unwrap()
        let outcomes: [SyncOutcome] = request.batch.records.map { $0.id == "revision.r1" ? .refused("The record is too large.") : .retry }
        let applied = try coordinator.apply(SyncReply(session: request.session, body: .sent(request.batch, outcomes)))
        guard case .sent(let result) = applied else { throw UnitChecks.Problem("The reply was not applied: \(applied).") }
        try UnitChecks.require(result.refused == [SyncRefused(record: "revision.r1", reason: "The record is too large.")], "The caller was not told: \(result.refused).")
        try UnitChecks.require(coordinator.setAsideCount == 1, "The caller reads \(coordinator.setAsideCount) set aside, and one is.")
        try UnitChecks.require(coordinator.request() == nil, "A set-aside record is in the next batch.")
        let reopened = try SyncCoordinator(files: files, scope: UnitChecks.scope)
        try UnitChecks.require(reopened.state.setAside == [SyncRefused(record: "revision.r1", reason: "The record is too large.")], "The record and its reason were not saved: \(reopened.state.setAside).")
        try UnitChecks.require(reopened.request() == nil, "A launch sent a set-aside record again.")
        try UnitChecks.require(reopened.state.pending.revisions == [id("r1")], "The work is no longer owed.")
    }

    /// The first record is refused, and a full batch is still full: the set-aside record does not use a place.
    static func fullBatch() throws {
        var state = try state((1...300).map { "item-\($0)" })
        _ = try refuse(&state, ["revision.r1"])
        let batch = state.nextBatch()
        try UnitChecks.require(batch?.records.count == SyncLimits.batchRecords, "A batch holds \(batch?.records.count ?? 0) records, and the limit is \(SyncLimits.batchRecords).")
        try UnitChecks.require(!names(batch).contains("revision.r1") && !names(batch).contains("head.item-1"), "A set-aside record, or the head that names it, is in the batch.")
    }

    static func followersWait() throws {
        var state = SyncState(writer: id("w"))
        try state.save(item: id("doc"), revision: id("r1"), content: .string("first"))
        try state.save(item: id("doc"), revision: id("r2"), content: .string("second"))
        try state.save(item: id("other"), revision: id("r3"), content: .string("elsewhere"))
        _ = try refuse(&state, ["revision.r1"])
        let sent = names(state.nextBatch())
        try UnitChecks.require(sent == ["revision.r3", "head.other"], "The batch holds \(sent), and only the other item's work may go.")
        try UnitChecks.require(state.pending.revisions == [id("r1"), id("r2"), id("r3")], "Pending work is \(state.pending.revisions).")
        try UnitChecks.require(state.setAsideCount == 1, "Only the refused record is set aside, and \(state.setAsideCount) are.")
        // A new edit sets the record free, and then the whole chain goes in order.
        try state.save(item: id("doc"), revision: id("r4"), content: .string("third"))
        let chain = names(state.nextBatch())
        let expected = ["revision.r1", "revision.r2", "revision.r3", "revision.r4", "head.doc", "head.other"]
        try UnitChecks.require(chain == expected, "The chain went as \(chain), and it should go as \(expected).")
    }

    /// A service that does not refuse the whole batch takes the child of a refused revision. The queue keeps it.
    static func lenientService() throws {
        var state = SyncState(writer: id("w"))
        try state.save(item: id("doc"), revision: id("r1"), content: .string("first"))
        try state.save(item: id("doc"), revision: id("r2"), content: .string("second"))
        try state.save(item: id("doc"), revision: id("r3"), content: .string("third"))
        guard let batch = state.nextBatch() else { throw UnitChecks.Problem("There was no batch.") }
        let outcomes: [SyncOutcome] = batch.records.map { record in
            switch record {
            case .revision(let revision) where revision.id == id("r1"): .refused("no")
            default: .saved
            }
        }
        state.apply(outcomes, to: batch)
        try UnitChecks.require(state.pending.revisions == [id("r1"), id("r2"), id("r3")], "A child of a refused revision left the queue: \(state.pending.revisions).")
        try UnitChecks.require(state.pending.heads.count == 3, "A head of the refused chain left the queue: \(state.pending.heads).")
    }

    static func newEdit() throws {
        var state = try state(["one", "two"])
        _ = try refuse(&state, ["revision.r1", "revision.r2"])
        try UnitChecks.require(state.setAsideCount == 2, "Two records were refused, and \(state.setAsideCount) are set aside.")
        try state.save(item: id("one"), revision: id("r3"), content: .null)
        try UnitChecks.require(state.setAside.map(\.record) == ["revision.r2"], "A new edit of one item left \(state.setAside.map(\.record)) set aside.")
        let batch = names(state.nextBatch())
        try UnitChecks.require(batch.contains("revision.r1") && batch.contains("revision.r3") && !batch.contains("revision.r2"), "The batch is \(batch).")
    }

    static func callerAsks(_ root: URL) throws {
        let disk = MemoryDisk()
        var coordinator = try SyncCoordinator(files: UnitChecks.files(disk, root: root), scope: UnitChecks.scope)
        let writes = disk.writes
        try UnitChecks.require(try coordinator.retryRefused() == 0, "A call with nothing set aside released something.")
        try UnitChecks.require(disk.writes == writes, "A call with nothing set aside wrote the file.")
        for (number, item) in ["one", "two", "three"].enumerated() { try coordinator.save(item: id(item), revision: id("r\(number + 1)"), content: .null) }
        let request = try coordinator.request().unwrap()
        let outcomes: [SyncOutcome] = request.batch.records.map { ["revision.r1", "revision.r2", "revision.r3"].contains($0.id) ? .refused("no") : .retry }
        try coordinator.apply(SyncReply(session: request.session, body: .sent(request.batch, outcomes)))
        try UnitChecks.require(try coordinator.retryRefused(item: id("two")) == 1, "The call for one item released something else.")
        try UnitChecks.require(coordinator.setAsideCount == 2, "Two should stay set aside, and \(coordinator.setAsideCount) do.")
        try UnitChecks.require(names(coordinator.request()?.batch) == ["revision.r2", "head.two"], "The batch is \(names(coordinator.request()?.batch)).")
        try UnitChecks.require(try coordinator.retryRefused() == 2, "The call for every item did not release the rest.")
        try UnitChecks.require(coordinator.setAsideCount == 0, "Records are still set aside.")
        // Nothing changes while the file cannot be changed.
        var closed = UnitChecks.files(disk, root: root)
        closed.steps.read = { _ in throw CocoaError(.fileReadNoPermission) }
        var locked = try SyncCoordinator(files: closed, scope: UnitChecks.scope)
        do {
            try locked.retryRefused()
            throw UnitChecks.Problem("A locked file was asked to release records.")
        } catch SyncError.notEditable {
            // Expected.
        }
    }

    static func refusedDelete() throws {
        var state = try state(["one", "two"])
        state.apply([.saved, .saved, .saved, .saved], to: try state.nextBatch().unwrap())
        try state.delete(item: id("one"))
        try state.delete(item: id("two"))
        _ = try refuse(&state, ["deleted.one"])
        try UnitChecks.require(names(state.nextBatch()) == ["deleted.two"], "The batch holds \(names(state.nextBatch())).")
        try UnitChecks.require(state.setAside == [SyncRefused(record: "deleted.one", reason: "too large")], "The delete is not set aside: \(state.setAside).")
    }

    /// A person is told how many records wait. An item they deleted is not one of them, and its delete still goes.
    static func deletedItem() throws {
        var state = try state(["one", "two"])
        _ = try refuse(&state, ["revision.r1", "head.one", "revision.r2"])
        try state.delete(item: id("one"))
        try UnitChecks.require(state.setAside.map(\.record) == ["revision.r2"], "After the delete, \(state.setAside.map(\.record)) are set aside.")
        try UnitChecks.require(state.setAsideCount == 1, "The count is \(state.setAsideCount), and one record waits that the person still has.")
        try UnitChecks.require(names(state.nextBatch()) == ["deleted.one"], "The batch holds \(names(state.nextBatch())).")
    }

    static func olderFile(_ root: URL) throws {
        let disk = MemoryDisk()
        let files = UnitChecks.files(disk, root: root)
        var coordinator = try SyncCoordinator(files: files, scope: UnitChecks.scope)
        try coordinator.save(item: id("note"), revision: id("r1"), content: .string("kept"))
        guard var object = try JSONSerialization.jsonObject(with: disk.files[UnitChecks.path(files)] ?? Data()) as? [String: Any] else { throw UnitChecks.Problem("no file") }
        try UnitChecks.require((object["pending"] as? [String: Any])?["refused"] == nil, "A file with nothing set aside holds a refused field.")
        // A file from before the field has the other three lists and nothing more.
        object["pending"] = ["revisions": ["r1"], "heads": ["r1"], "deletes": []]
        disk.files[UnitChecks.path(files)] = try JSONSerialization.data(withJSONObject: object, options: .sortedKeys)
        let reopened = try SyncCoordinator(files: files, scope: UnitChecks.scope)
        try UnitChecks.require(reopened.status == .ready, "A file from before the field did not open: \(reopened.status).")
        try UnitChecks.require(reopened.setAsideCount == 0 && reopened.state.pending.revisions == [id("r1")], "Its work changed on opening.")
    }
}
