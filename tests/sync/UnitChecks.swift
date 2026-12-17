import Foundation

/// Rules of the store and the batch that a history of steps does not reach: a file from a newer build, an unknown
/// field, a file that cannot be parsed, one file for each scope, and the limit on a batch.
enum UnitChecks {
    struct Result {
        var name: String
        var problem: String?
    }

    static let scope = SyncScope(environment: "development", container: "container", account: "x")
    static func id(_ text: String) -> SyncID { SyncID(text)! }

    static func files(_ disk: MemoryDisk, root: URL, installation: String = "install") -> SyncFiles {
        var files = SyncFiles(folder: root, installation: installation, newWriter: { SyncID("w-new")! })
        files.steps = disk.steps
        return files
    }

    static func all(root: URL) -> [Result] {
        [
            check("a-newer-file-is-left-alone-and-read-as-far-as-it-can-be") { try newerFile(root) },
            check("an-unknown-field-survives-a-round-trip") { try unknownFields(root) },
            check("a-file-that-cannot-be-parsed-is-set-aside-and-the-scope-starts-again-under-a-new-writer") { try brokenFile(root) },
            check("a-file-that-cannot-be-read-yet-is-not-written-over") { try lockedFile(root) },
            check("each-scope-has-its-own-file-and-no-name-shows-an-account") { try scopeFiles(root) },
            check("a-file-under-another-scope-is-not-read-as-this-one") { try wrongScope(root) },
            check("a-batch-holds-at-most-the-limit-and-never-a-head-without-its-revision") { try batchLimit() },
            check("an-id-outside-the-alphabet-is-not-an-id") { try ids() },
            check("a-save-reaches-the-disk-in-one-write") { try oneWrite(root) },
            check("a-fetched-revision-that-is-refused-is-named-to-the-caller") { try refusedFetch(root) },
            check("the-service-state-is-saved-with-the-changes-it-covers") { try serviceState(root) },
            check("a-file-that-names-a-revision-it-does-not-hold-is-set-aside") { try missingRevision(root) },
            check("a-head-stays-pending-until-its-revision-is-accepted") { try headWaits() },
            check("a-discard-removes-the-words-the-revisions-and-the-pending-work-and-the-id-stays-deleted") { try discardRemovesTheWords(root) },
            check("a-discard-is-refused-in-a-scope-with-an-account-and-changes-nothing") { try discardNeedsNoAccount(root) },
            check("a-discard-leaves-no-revision-waiting-for-a-parent") { try discardClearsWaiting() },
        ]
    }

    static func check(_ name: String, _ body: () throws -> Void) -> Result {
        do {
            try body()
            return Result(name: name, problem: nil)
        } catch {
            return Result(name: name, problem: "\(error)")
        }
    }

    struct Problem: Error, CustomStringConvertible {
        var description: String
        init(_ description: String) { self.description = description }
    }

    static func require(_ condition: Bool, _ message: @autoclosure () -> String) throws {
        if !condition { throw Problem(message()) }
    }

    static func path(_ files: SyncFiles) -> String { files.store(for: scope).url.path }

    static func newerFile(_ root: URL) throws {
        let disk = MemoryDisk()
        let files = files(disk, root: root)
        var coordinator = try SyncCoordinator(files: files, scope: scope)
        try coordinator.save(item: id("note"), revision: id("r1"), content: .string("kept"))
        guard var object = try JSONSerialization.jsonObject(with: disk.files[path(files)] ?? Data()) as? [String: Any] else { throw Problem("no file") }
        object["version"] = SyncStore.version + 1
        object["future"] = ["from": "a newer build"]
        let newer = try JSONSerialization.data(withJSONObject: object, options: .sortedKeys)
        disk.files[path(files)] = newer
        var reopened = try SyncCoordinator(files: files, scope: scope)
        try require(reopened.status == .readOnly, "A newer file must open read only, and it opened as \(reopened.status).")
        try require(reopened.state.revisions[id("r1")]?.content == .string("kept"), "What this build can read must still show.")
        do {
            try reopened.save(item: id("note"), revision: id("r2"), content: .string("no"))
            throw Problem("A save succeeded on a newer file.")
        } catch SyncError.notEditable {
            // Expected.
        }
        try require(disk.files[path(files)] == newer, "The newer file changed.")
        try require(SyncStore(url: files.store(for: scope).url, scope: scope, installation: "install", steps: disk.steps).load() != .missing, "The newer file was lost.")
    }

    static func unknownFields(_ root: URL) throws {
        let disk = MemoryDisk()
        let files = files(disk, root: root)
        var coordinator = try SyncCoordinator(files: files, scope: scope)
        try coordinator.save(item: id("note"), revision: id("r1"), content: .object(["text": .string("hello"), "extra": .array([.integer(1), .null])]))
        guard var object = try JSONSerialization.jsonObject(with: disk.files[path(files)] ?? Data()) as? [String: Any] else { throw Problem("no file") }
        object["future"] = ["list": [1, 2, 3], "name": "later"]
        if var revisions = object["revisions"] as? [[String: Any]] {
            revisions[0]["hue"] = "red"
            object["revisions"] = revisions
        }
        disk.files[path(files)] = try JSONSerialization.data(withJSONObject: object, options: .sortedKeys)
        var reopened = try SyncCoordinator(files: files, scope: scope)
        try reopened.save(item: id("note"), revision: id("r2"), content: .string("another"))
        guard let written = try JSONSerialization.jsonObject(with: disk.files[path(files)] ?? Data()) as? [String: Any] else { throw Problem("no file") }
        try require((written["future"] as? [String: Any])?["name"] as? String == "later", "A field at the top of the file was lost.")
        let revisions = written["revisions"] as? [[String: Any]] ?? []
        try require(revisions.contains { $0["hue"] as? String == "red" }, "A field of a revision was lost.")
        try require(revisions.contains { ($0["content"] as? [String: Any])?["extra"] != nil }, "A field inside a revision's contents was lost.")
    }

    static func brokenFile(_ root: URL) throws {
        let disk = MemoryDisk()
        let files = files(disk, root: root)
        disk.files[path(files)] = Data("not json".utf8)
        let coordinator = try SyncCoordinator(files: files, scope: scope)
        guard case .setAside = coordinator.status else { throw Problem("A broken file must be set aside, and the status is \(coordinator.status).") }
        try require(coordinator.state.writer == id("w-new"), "The scope must start again under a new writer.")
        try require(disk.files[VersionedFile.asideName(path(files))] != nil || disk.files.keys.contains { $0.hasSuffix(".unreadable.json") }, "The broken file was not kept beside it.")
    }

    static func lockedFile(_ root: URL) throws {
        let disk = MemoryDisk()
        let files = files(disk, root: root)
        _ = try SyncCoordinator(files: files, scope: scope)
        var locked = files
        locked.steps.read = { _ in throw CocoaError(.fileReadNoPermission) }
        let before = disk.files
        var coordinator = try SyncCoordinator(files: locked, scope: scope)
        try require(coordinator.status == .locked, "A file that cannot be read yet must open as locked, and it opened as \(coordinator.status).")
        do {
            try coordinator.save(item: id("note"), revision: id("r1"), content: .null)
            throw Problem("A save succeeded while the file was locked.")
        } catch SyncError.notEditable {
            // Expected.
        }
        try require(disk.files == before, "Something wrote over a file that could not be read.")
    }

    static func scopeFiles(_ root: URL) throws {
        let one = SyncScope(environment: "development", container: "container", account: "alice")
        let others = [
            SyncScope(environment: "production", container: "container", account: "alice"),
            SyncScope(environment: "development", container: "other", account: "alice"),
            SyncScope(environment: "development", container: "container", account: "bob"),
            SyncScope(environment: "development", container: "container", account: nil),
            SyncScope(environment: "development", container: "container", account: ""),
        ]
        let name = SyncStore.fileName(for: one)
        try require(!name.contains("alice") && !name.contains("container"), "A name shows what it belongs to: \(name)")
        for other in others {
            try require(SyncStore.fileName(for: other) != name, "\(other) shares a file with \(one).")
        }
        try require(Set(others.map(SyncStore.fileName(for:))).count == others.count, "Two of the other scopes share a file.")
    }

    static func wrongScope(_ root: URL) throws {
        let disk = MemoryDisk()
        let files = files(disk, root: root)
        _ = try SyncCoordinator(files: files, scope: scope)
        let other = SyncScope(environment: "development", container: "container", account: "bob")
        // The file of another scope sits where this scope's file belongs.
        disk.files[files.store(for: other).url.path] = disk.files[path(files)]
        let coordinator = try SyncCoordinator(files: files, scope: other)
        guard case .setAside = coordinator.status else { throw Problem("Another scope's file must not be read as this one's, and the status is \(coordinator.status).") }
    }

    static func batchLimit() throws {
        var state = SyncState(writer: id("w"))
        for number in 1...300 { try state.save(item: id("note"), revision: id("r\(number)"), content: .integer(Int64(number))) }
        let first = try state.nextBatch().unwrap()
        try require(first.records.count == SyncLimits.batchRecords, "A batch held \(first.records.count) records, and the limit is \(SyncLimits.batchRecords).")
        var seen: Set<SyncID> = []
        for record in first.records {
            switch record {
            case .revision(let revision):
                try require(revision.parent == nil || seen.contains(revision.parent!) || state.revisions[revision.parent!] == nil, "A revision came before its parent.")
                seen.insert(revision.id)
            case .head(_, let revision, _):
                try require(seen.contains(revision), "A head came before its revision.")
            case .deleted: break
            }
        }
        state.apply(first.records.map { _ in SyncOutcome.saved }, to: first)
        let second = try state.nextBatch().unwrap()
        try require(state.pending.revisions.count == 50 && second.records.count == 51, "The rest did not follow: \(second.records.count) records.")
        state.apply(second.records.map { _ in SyncOutcome.saved }, to: second)
        try require(state.pending.isEmpty, "Pending work is left after the last batch.")
    }

    static func ids() throws {
        for text in ["", "A", "a b", "é", "a_b", String(repeating: "a", count: 65), "w\u{0301}"] {
            try require(SyncID(text) == nil, "\(text.debugDescription) is not an id.")
        }
        for text in ["a", "w10", "0", "a-b", String(repeating: "a", count: 64), UUID().uuidString.lowercased()] {
            try require(SyncID(text) != nil, "\(text) is an id.")
        }
        try require(SyncID("w10")! < SyncID("w9")!, "w10 comes before w9, byte by byte.")
        try require(SyncLimits.maxCounter == 9_007_199_254_740_991, "The counter limit is not 2^53 - 1.")
    }

    static func oneWrite(_ root: URL) throws {
        let disk = MemoryDisk()
        var coordinator = try SyncCoordinator(files: files(disk, root: root), scope: scope)
        let before = disk.writes
        try coordinator.save(item: id("note"), revision: id("r1"), content: .null)
        try require(disk.writes - before == 1, "A save made \(disk.writes - before) writes.")
        try coordinator.save(item: id("note"), revision: id("r2"), content: .null)
        try coordinator.delete(item: id("note"))
        try require(disk.writes - before == 3, "Three changes made \(disk.writes - before) writes.")
    }
}

extension UnitChecks {
    /// A revision the service names, made by another device.
    static func remote(_ revision: String, counter: Int64, content: JSONValue) -> SyncRevision {
        SyncRevision(id: id(revision), item: id("note"), parent: nil, counter: counter, writer: id("other"), content: content)
    }

    static func refusedFetch(_ root: URL) throws {
        var coordinator = try SyncCoordinator(files: files(MemoryDisk(), root: root), scope: scope)
        let held = remote("r1", counter: 1, content: .string("first"))
        try require(try coordinator.apply(SyncReply(session: coordinator.session, body: .fetched(SyncChanges(revisions: [held])))) == .fetched(refused: []), "A good revision was refused.")
        let changes = SyncChanges(revisions: [
            remote("r1", counter: 1, content: .string("other contents")),
            remote("r2", counter: 2, content: .string("second")),
            remote("r3", counter: SyncLimits.maxCounter + 1, content: .null),
        ])
        let answer = try coordinator.apply(SyncReply(session: coordinator.session, body: .fetched(changes)))
        try require(answer == .fetched(refused: [id("r1"), id("r3")]), "The caller was told \(answer).")
        try require(coordinator.state.revisions[id("r1")] == held && coordinator.state.head(of: id("note"))?.id == id("r2"), "The held revision or the head is wrong.")
    }

    static func serviceState(_ root: URL) throws {
        let files = files(MemoryDisk(), root: root)
        var coordinator = try SyncCoordinator(files: files, scope: scope)
        let token = Data("where the last fetch ended".utf8)
        try coordinator.apply(SyncReply(session: coordinator.session, body: .fetched(SyncChanges(revisions: [remote("r1", counter: 1, content: .null)], serviceState: token))))
        let reopened = try SyncCoordinator(files: files, scope: scope)
        try require(reopened.state.serviceState == token && reopened.state.revisions[id("r1")] != nil, "The service's state did not come back with the revision it covers.")
    }

    static func missingRevision(_ root: URL) throws {
        for list in ["revisions", "heads"] {
            let disk = MemoryDisk()
            let files = files(disk, root: root)
            var coordinator = try SyncCoordinator(files: files, scope: scope)
            try coordinator.save(item: id("note"), revision: id("r1"), content: .null)
            guard var object = try JSONSerialization.jsonObject(with: disk.files[path(files)] ?? Data()) as? [String: Any],
                var pending = object["pending"] as? [String: Any]
            else { throw Problem("no file") }
            pending[list] = ["r1", "gone"]
            object["pending"] = pending
            disk.files[path(files)] = try JSONSerialization.data(withJSONObject: object)
            guard case .setAside = try SyncCoordinator(files: files, scope: scope).status else { throw Problem("A file whose pending \(list) name a missing revision was opened.") }
        }
    }

    /// The fake service takes a whole batch or none of it. CloudKit can take part of one.
    static func headWaits() throws {
        var state = SyncState(writer: id("w"))
        try state.save(item: id("note"), revision: id("r1"), content: .null)
        let batch = try state.nextBatch().unwrap()
        state.apply([.retry, .saved], to: batch)
        try require(state.pending.revisions == [id("r1")] && state.pending.heads == [id("r1")], "The head left before its revision: \(state.pending).")
    }
}

extension UnitChecks {
    /// The device's own scope: nothing was ever sent from it.
    static let device = SyncScope(environment: "development", container: "container", account: nil)

    static func discardRemovesTheWords(_ root: URL) throws {
        let disk = MemoryDisk()
        let files = files(disk, root: root)
        var coordinator = try SyncCoordinator(files: files, scope: device)
        try coordinator.commit { state in
            try state.save(item: id("note"), revision: id("r1"), content: .string("first secret words"))
            try state.save(item: id("other"), revision: id("o1"), content: .string("kept words"))
            try state.save(item: id("old"), revision: id("d1"), content: .string("deleted secret words"))
        }
        try coordinator.save(item: id("note"), revision: id("r2"), content: .string("second secret words"))
        // An item deleted before, whose delete record is still pending, is discarded too.
        try coordinator.delete(item: id("old"))
        let before = disk.writes
        try coordinator.commit { state in
            try state.discard(item: id("note"), in: device)
            try state.discard(item: id("old"), in: device)
        }
        try require(disk.writes - before == 1, "Two discards made \(disk.writes - before) writes.")
        let url = files.store(for: device).url.path
        let bytes = String(decoding: disk.files[url] ?? Data(), as: UTF8.self)
        try require(!bytes.contains("secret words"), "The words of a discarded item are still in the file.")
        try require(bytes.contains("kept words"), "Another item's words went with it.")
        let state = coordinator.state
        try require(state.revisions.values.allSatisfy { $0.item == id("other") }, "A revision of a discarded item is still held.")
        for revision in ["r1", "r2", "d1"] {
            try require(!state.pending.revisions.contains(id(revision)) && !state.pending.heads.contains(id(revision)) && !state.complete.contains(id(revision)), "\(revision) is still pending or complete.")
        }
        try require(state.pending.deletes.isEmpty, "A delete record of a discarded item is still pending.")
        try require(state.heads[id("note")] == nil && state.head(of: id("other"))?.id == id("o1"), "The heads are wrong.")
        try require(state.pending.revisions == [id("o1")], "The other item's pending work changed: \(state.pending).")
        try require(state.deleted == [id("note"), id("old")], "The ids of the discarded items are not both deleted: \(state.deleted).")
        for item in ["note", "old"] {
            do {
                try coordinator.save(item: id(item), revision: id("again-\(item)"), content: .string("again"))
                throw Problem("A save under the discarded item \(item) succeeded.")
            } catch SyncError.itemDeleted {
                // Expected.
            }
        }
        let reopened = try SyncCoordinator(files: files, scope: device)
        try require(reopened.status == .ready && reopened.state == coordinator.state, "The file does not open as the state that wrote it.")
        // An item the state has never held cannot be discarded, and the change that asked changes nothing.
        let held = coordinator.state, written = disk.writes
        do {
            try coordinator.commit { state in
                try state.save(item: id("late"), revision: id("r9"), content: .null)
                try state.discard(item: id("never-saved"), in: device)
            }
            throw Problem("A discard of an unknown item worked.")
        } catch SyncError.unknownItem {
            // Expected.
        }
        try require(coordinator.state == held && disk.writes == written, "A failed change changed the state or wrote.")
    }

    static func discardNeedsNoAccount(_ root: URL) throws {
        let disk = MemoryDisk()
        let files = files(disk, root: root)
        var coordinator = try SyncCoordinator(files: files, scope: scope)
        try coordinator.save(item: id("note"), revision: id("r1"), content: .string("kept words"))
        let before = disk.files, state = coordinator.state
        var alone = state
        do {
            try alone.discard(item: id("note"), in: scope)
            throw Problem("A state dropped the words of an item in a scope with an account.")
        } catch SyncError.accountScope {
            try require(alone == state, "A refused discard changed the state.")
        }
        // The second scope is the device's, so a caller that names the wrong one is refused by the open session.
        for named in [scope, SyncScope(environment: scope.environment, container: scope.container)] {
            do {
                try coordinator.commit { state in
                    try state.save(item: id("other"), revision: id("r2"), content: .null)
                    try state.discard(item: id("note"), in: named)
                }
                throw Problem("A discard worked in a scope with an account.")
            } catch SyncError.accountScope {
                // Expected.
            }
            try require(disk.files == before, "A refused discard wrote to the file.")
            try require(coordinator.state == state, "A refused discard changed the state, and its save too.")
        }
        // The id of the dropped words comes back in the same write, with others under it.
        do {
            try coordinator.commit { state in
                try state.discard(item: id("note"), in: device)
                try state.save(item: id("other"), revision: id("r1"), content: .string("other words"))
            }
            throw Problem("A change put other words under the id of an account's.")
        } catch SyncError.accountScope {
            try require(disk.files == before && coordinator.state == state, "A refused change wrote, or changed the state.")
        }
    }

    static func discardClearsWaiting() throws {
        var state = SyncState(writer: id("w"))
        state.receive(SyncRevision(id: id("child"), item: id("note"), parent: id("ghost"), counter: 2, writer: id("other"), content: .string("waiting words")))
        try require(state.waiting.count == 1, "The child does not wait for its parent.")
        try state.discard(item: id("note"), in: device)
        try require(state.waiting.isEmpty && state.revisions.isEmpty, "A discarded item's revision still waits: \(state.waiting).")
    }
}

extension Optional {
    func unwrap() throws -> Wrapped {
        guard let self else { throw UnitChecks.Problem("Nothing was there.") }
        return self
    }
}
