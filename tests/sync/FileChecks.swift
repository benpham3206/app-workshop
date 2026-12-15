import Foundation

/// Rules of the file under the store that no history of steps reaches: when the app may write, and what it keeps
/// when a file cannot be read. The model has no disk, so these are checks of the code and not of a model.
enum FileChecks {
    static let scope = UnitChecks.scope
    static func id(_ text: String) -> SyncID { SyncID(text)! }

    /// Reading closes at a moment the check picks, the way a device does when it locks. Writing stays open.
    nonisolated final class Lock: @unchecked Sendable {
        // The runner runs on one thread.
        var reading = true
    }

    static func all(root: URL) -> [UnitChecks.Result] {
        [
            UnitChecks.check("a-result-that-arrives-after-the-device-locks-is-written") { try writeAfterLock(root) },
            UnitChecks.check("no-change-writes-before-a-read-in-this-run-succeeded") { try nothingBeforeARead(root) },
            UnitChecks.check("a-second-file-that-cannot-be-read-is-kept-beside-the-first") { try secondSetAside(root) },
            UnitChecks.check("the-set-aside-copies-stop-at-the-limit-and-keep-the-oldest") { try asideLimit(root) },
        ]
    }

    static func files(_ disk: MemoryDisk, lock: Lock, root: URL) -> SyncFiles {
        var files = UnitChecks.files(disk, root: root)
        let read = files.steps.read
        files.steps.read = { url in
            if !lock.reading { throw CocoaError(.fileReadNoPermission) }
            return try read(url)
        }
        return files
    }

    /// The rule for `write`: nobody calls it before a read in this run succeeded. A result can arrive after the
    /// device locks, when reading is closed and writing is open, and it must still be saved.
    static func writeAfterLock(_ root: URL) throws {
        let disk = MemoryDisk()
        let lock = Lock()
        let files = files(disk, lock: lock, root: root)
        var coordinator = try SyncCoordinator(files: files, scope: scope)
        try UnitChecks.require(coordinator.status == .ready, "The scope did not open: \(coordinator.status).")
        lock.reading = false
        try coordinator.save(item: id("note"), revision: id("r1"), content: .string("after the lock"))
        lock.reading = true
        let reopened = try SyncCoordinator(files: files, scope: scope)
        try UnitChecks.require(reopened.state.revisions[id("r1")]?.content == .string("after the lock"), "A save after the device locked did not reach the disk.")
    }

    /// A coordinator that never read its file does not write: not a save, a delete, a move of signed-out work,
    /// or a reply.
    static func nothingBeforeARead(_ root: URL) throws {
        let disk = MemoryDisk()
        let lock = Lock()
        let files = files(disk, lock: lock, root: root)
        _ = try SyncCoordinator(files: files, scope: scope)
        let device = SyncScope(environment: scope.environment, container: scope.container, account: nil)
        _ = try SyncCoordinator(files: files, scope: device)
        lock.reading = false
        let before = disk.files
        var coordinator = try SyncCoordinator(files: files, scope: scope)
        try UnitChecks.require(coordinator.status == .locked, "A file that cannot be read must open as locked, and it opened as \(coordinator.status).")
        func refused(_ name: String, _ body: (inout SyncCoordinator) throws -> Void) throws {
            do {
                try body(&coordinator)
                throw UnitChecks.Problem("\(name) succeeded while the file could not be read.")
            } catch SyncError.notEditable {
                // Expected.
            }
        }
        try refused("A save") { try $0.save(item: id("note"), revision: id("r1"), content: .null) }
        try refused("A delete") { try $0.delete(item: id("note")) }
        try refused("Moving signed-out work") { _ = try $0.assignSignedOutWork() }
        try UnitChecks.require(disk.files == before, "Something wrote before a read in this run succeeded.")
        // The lock opens, and the next open reads the file and may write.
        lock.reading = true
        try coordinator.reopen()
        try UnitChecks.require(coordinator.status == .ready, "The file did not open once it could be read: \(coordinator.status).")
    }

    static func breakFile(_ disk: MemoryDisk, _ files: SyncFiles, with text: String) {
        disk.files[UnitChecks.path(files)] = Data(text.utf8)
    }

    /// A file that cannot be read is set aside, and a second one never replaces the first.
    static func secondSetAside(_ root: URL) throws {
        let disk = MemoryDisk()
        let files = UnitChecks.files(disk, root: root)
        let path = UnitChecks.path(files)
        breakFile(disk, files, with: "first break")
        _ = try SyncCoordinator(files: files, scope: scope)
        let first = VersionedFile.asideName(path)
        try UnitChecks.require(disk.files[first] == Data("first break".utf8), "The first broken file was not kept.")
        breakFile(disk, files, with: "second break")
        let coordinator = try SyncCoordinator(files: files, scope: scope)
        guard case .setAside = coordinator.status else { throw UnitChecks.Problem("A second broken file must be set aside, and the status is \(coordinator.status).") }
        try UnitChecks.require(disk.files[first] == Data("first break".utf8), "The second broken file replaced the first.")
        try UnitChecks.require(disk.files[VersionedFile.asideName(path, copy: 2)] == Data("second break".utf8), "The second broken file was not kept beside the first.")
    }

    /// Past the limit the newest copy is replaced, so the oldest ones stay and the disk cost has a bound.
    static func asideLimit(_ root: URL) throws {
        let disk = MemoryDisk()
        let files = UnitChecks.files(disk, root: root)
        let path = UnitChecks.path(files)
        let limit = VersionedFile.asideLimit
        for number in 1...(limit + 3) {
            breakFile(disk, files, with: "break \(number)")
            _ = try SyncCoordinator(files: files, scope: scope)
        }
        let copies = VersionedFile.asideNames(path)
        try UnitChecks.require(copies.count == limit, "There are \(copies.count) names for the copies, and the limit is \(limit).")
        for (index, name) in copies.enumerated() where index < limit - 1 {
            try UnitChecks.require(disk.files[name] == Data("break \(index + 1)".utf8), "Copy \(index + 1) was replaced.")
        }
        try UnitChecks.require(disk.files[copies[limit - 1]] == Data("break \(limit + 3)".utf8), "The newest copy is not the last file that broke.")
        let held = disk.files.keys.filter { $0.contains(".unreadable") }.count
        try UnitChecks.require(held == limit, "The disk holds \(held) copies, and the limit is \(limit).")
    }
}
