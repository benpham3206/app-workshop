import Foundation

/// The move of work made signed out to an account, at every stop and with every file the move reads. The model has
/// the move as one step, so a stop inside it is the code's to hold, and these checks hold it.
enum MoveChecks {
    static func id(_ text: String) -> SyncID { SyncID(text)! }
    static func scope(_ account: String?) -> SyncScope { SyncScope(environment: "development", container: "container", account: account) }

    static func all(root: URL) -> [UnitChecks.Result] {
        [
            UnitChecks.check("a-stop-before-any-write-of-a-move-leaves-the-work-in-one-account-only") { try everyStop(root) },
            UnitChecks.check("a-move-whose-named-account-file-cannot-be-read-changes-nothing-and-says-why") { try unreadableDestination(root) },
            UnitChecks.check("a-move-whose-named-account-never-got-the-work-starts-again-with-the-open-account") { try neverArrived(root) },
            UnitChecks.check("an-item-edited-after-a-stop-waits-for-the-account-that-holds-the-rest-of-it") { try editedAfterAStop(root) },
            UnitChecks.check("the-account-a-move-names-is-in-the-device-file-before-the-account-file-is-written") { try noteComesFirst(root) },
        ]
    }

    /// A device with work for two items, signed out, and the disk it lives on.
    struct Device {
        var disk: MemoryDisk
        var files: SyncFiles
        var coordinator: SyncCoordinator

        init(root: URL, work: [(item: String, revision: String)] = [("note", "r1"), ("list", "r2")]) throws {
            let disk = MemoryDisk()
            var files = UnitChecks.files(disk, root: root)
            let writers = WriterSource(prefix: "w", first: [])
            files.newWriter = { writers.next() }
            self.disk = disk
            self.files = files
            coordinator = try SyncCoordinator(files: files, scope: scope(nil))
            for (item, revision) in work {
                try coordinator.save(item: MoveChecks.id(item), revision: MoveChecks.id(revision), content: .string(revision))
            }
        }

        /// Starts again from the disk, in the scope that was open.
        mutating func restart(in account: String?) throws {
            disk.killBefore = nil
            coordinator = try SyncCoordinator(files: files, scope: scope(account))
        }

        mutating func signIn(_ account: String) throws { try coordinator.change(to: scope(account)) }

        func state(_ account: String?) -> SyncState? {
            if case .file(let file) = files.store(for: scope(account)).load() { return file.state }
            return nil
        }

        func holds(_ account: String?, _ revision: String) -> Bool { state(account)?.revisions[MoveChecks.id(revision)] != nil }

        /// Runs the move with a stop before write `cut`, or none. Returns whether the stop came.
        mutating func assign(cut: Int?) throws -> Bool {
            disk.killBefore = cut
            defer { disk.killBefore = nil }
            do {
                try coordinator.assignSignedOutWork()
                return false
            } catch is MemoryDisk.Killed {
                return true
            }
        }
    }

    /// A stop before the first, second, or third write, then the same account again or another one.
    static func everyStop(_ root: URL) throws {
        for cut in 0...2 {
            for next in ["a", "b"] {
                let label = "stop before write \(cut), then \(next == "a" ? "the same account" : "another account")"
                var device = try Device(root: root.appending(path: "stop-\(cut)-\(next)", directoryHint: .isDirectory))
                try device.signIn("a")
                let stopped = try device.assign(cut: cut)
                try UnitChecks.require(stopped, "\(label): the move made fewer than \(cut + 1) writes.")
                try device.restart(in: "a")
                if next == "b" { try device.signIn("b") }
                try device.coordinator.assignSignedOutWork()
                for revision in ["r1", "r2"] {
                    let owners = ["a", "b"].filter { device.holds($0, revision) }
                    try UnitChecks.require(owners.count == 1, "\(label): \(revision) is in \(owners.isEmpty ? "no account" : "both accounts").")
                    try UnitChecks.require(!device.holds(nil, revision), "\(label): \(revision) is still in the device's file.")
                }
                // The work is pending once, in the account that holds it.
                for account in ["a", "b"] {
                    let pending = device.state(account)?.pending.revisions ?? []
                    try UnitChecks.require(pending.count == Set(pending).count, "\(label): pending work of \(account) holds a revision twice.")
                }
                let kept = device.state(nil)
                try UnitChecks.require(kept?.heads.isEmpty == true && kept?.pending.isEmpty == true, "\(label): the device's file still holds work.")
            }
        }
    }

    static func everyFile(_ disk: MemoryDisk) -> [String: Data] { disk.files }

    /// The named account's file cannot be read now, or comes from a newer build, so the move cannot tell.
    static func unreadableDestination(_ root: URL) throws {
        for kind in ["locked", "newer"] {
            var device = try Device(root: root.appending(path: "unreadable-\(kind)", directoryHint: .isDirectory))
            try device.signIn("a")
            try UnitChecks.require(try device.assign(cut: 2), "The move made fewer than three writes.")
            try device.restart(in: "a")
            try device.signIn("b")
            let accountFile = device.files.store(for: scope("a")).url.path
            var closed = device
            if kind == "locked" {
                let read = device.files.steps.read
                var steps = device.files.steps
                steps.read = { url in
                    if url.path == accountFile { throw CocoaError(.fileReadNoPermission) }
                    return try read(url)
                }
                closed.files.steps = steps
            } else {
                guard var object = try JSONSerialization.jsonObject(with: device.disk.files[accountFile] ?? Data()) as? [String: Any] else { throw UnitChecks.Problem("no file") }
                object["version"] = SyncStore.version + 1
                device.disk.files[accountFile] = try JSONSerialization.data(withJSONObject: object, options: .sortedKeys)
            }
            var coordinator = try SyncCoordinator(files: closed.files, scope: scope("b"))
            let before = device.disk.files
            do {
                try coordinator.assignSignedOutWork()
                throw UnitChecks.Problem("\(kind): the move went on without reading the named account's file.")
            } catch SyncError.destinationUnreadable {
                // Expected.
            }
            try UnitChecks.require(device.disk.files == before, "\(kind): the move wrote something it could not check.")
        }
    }

    /// The named account's file is missing, or was broken and set aside: the work never arrived there.
    static func neverArrived(_ root: URL) throws {
        for kind in ["missing", "broken", "another-account-holds-other-work"] {
            var device = try Device(root: root.appending(path: "never-\(kind)", directoryHint: .isDirectory))
            try device.signIn("a")
            try UnitChecks.require(try device.assign(cut: 1), "The move made fewer than two writes.")
            try device.restart(in: "a")
            let accountFile = device.files.store(for: scope("a")).url.path
            switch kind {
            case "missing": device.disk.files[accountFile] = nil
            case "broken": device.disk.files[accountFile] = Data("not json".utf8)
            default:
                try device.coordinator.save(item: id("other"), revision: id("r9"), content: .null)
            }
            try device.signIn("b")
            try device.coordinator.assignSignedOutWork()
            for revision in ["r1", "r2"] {
                try UnitChecks.require(device.holds("b", revision), "\(kind): \(revision) did not reach the open account.")
                try UnitChecks.require(!device.holds("a", revision), "\(kind): \(revision) is in the first account.")
            }
        }
    }

    /// After a stop the first account holds an item's first edit, and the person edits it again signed out. The new
    /// edit has a parent that only the first account holds, so it waits for that account.
    static func editedAfterAStop(_ root: URL) throws {
        var device = try Device(root: root, work: [("note", "r1"), ("list", "r2")])
        try device.signIn("a")
        try UnitChecks.require(try device.assign(cut: 2), "The move made fewer than three writes.")
        // The device is signed out, and the person edits the note again.
        try device.restart(in: nil)
        try device.coordinator.save(item: id("note"), revision: id("r3"), content: .string("again"))
        try device.signIn("b")
        let moved = try device.coordinator.assignSignedOutWork()
        try UnitChecks.require(!device.holds("b", "r1") && !device.holds("b", "r2"), "Work the first account holds went to the second.")
        try UnitChecks.require(!device.holds("b", "r3"), "An edit whose parent only the first account holds went to the second.")
        try UnitChecks.require(moved == 0, "The move reports \(moved) revisions moved, and none moved.")
        try UnitChecks.require(device.holds(nil, "r3"), "The new edit left the device's file.")
        // The first account opens again, and the edit follows its parent.
        try device.signIn("a")
        try device.coordinator.assignSignedOutWork()
        try UnitChecks.require(device.holds("a", "r3"), "The edit did not reach the account that holds its parent.")
        try UnitChecks.require(device.state("a")?.heads[id("note")] == id("r3"), "The edit is not the head of its item.")
        try UnitChecks.require(device.state("a")?.revisions.count == 3, "The first account holds \(device.state("a")?.revisions.count ?? 0) revisions, and there are three.")
        try UnitChecks.require(device.state(nil)?.revisions.isEmpty == true, "The device's file still holds work.")
        try UnitChecks.require(!device.holds("b", "r3"), "The edit is in the second account.")
    }

    /// The device's file names the account before any file of that account is written.
    static func noteComesFirst(_ root: URL) throws {
        var device = try Device(root: root)
        try device.signIn("a")
        try UnitChecks.require(try device.assign(cut: 1), "The move made fewer than two writes.")
        let accountFile = device.files.store(for: scope("a")).url.path
        let deviceFile = device.files.store(for: scope(nil)).url.path
        try UnitChecks.require(device.holds(nil, "r1"), "The work left the device's file before the account held it.")
        try UnitChecks.require(!device.holds("a", "r1"), "The account's file holds the work after a stop before its write.")
        guard let object = try JSONSerialization.jsonObject(with: device.disk.files[deviceFile] ?? Data()) as? [String: Any] else { throw UnitChecks.Problem("no file") }
        try UnitChecks.require(object["handedTo"] as? [String] == ["a"], "The device's file does not name the account: \(String(describing: object["handedTo"])).")
        _ = accountFile
    }
}
