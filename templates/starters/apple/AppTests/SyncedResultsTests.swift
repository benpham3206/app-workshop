#if MODULE_SYNC_CLOUDKIT
import Foundation
import Testing

@testable import {{TEST_HOST_NAME}}

/// An app with the sync option keeps its results in the sync store and moves the old file in once. A person updates and
/// finds every result where it was, deletes one and knows its words are gone, and loses nothing when the app stops at any
/// moment. `modules/sync/failures.md` lists each failure these tests cover.
///
/// Every test works in a folder of its own, with the file steps replaced so it can stop, refuse, or lock any of them, and
/// with no wait. A relaunch is a new `SyncedResults` on the same folder.
@Suite(.needsAnUnlockedScreen)
struct SyncedResultsTests {
    nonisolated struct Stopped: Error {}

    /// What goes wrong on the disk, from outside the code under test. The file steps call it from wherever they run.
    nonisolated final class Faults: @unchecked Sendable {
        /// The writes tried, counted from 0.
        var writes = 0
        /// A write from this one on fails as a full disk does.
        var refuseFrom: Int?
        /// The write with this index never happens, because the app stopped before it.
        var stopAt: Int?
        /// Names of files whose read fails as a locked file does.
        var locked: Set<String> = []
        var refusesRemoval = false
        /// The next this many tries to mark a file out of backup fail.
        var marksToFail = 0
        var removals: [[URL]] = []
        /// What reached the disk, in order.
        var events: [String] = []
        /// The titles the next results get.
        var titles: [String] = []

        /// The disk is whole again, and counting starts over. The titles stay.
        func relaunch() {
            writes = 0
            refuseFrom = nil
            stopAt = nil
            refusesRemoval = false
            marksToFail = 0
            locked = []
        }
    }

    /// One app's folder, where it can be launched again.
    struct Device {
        let storage: Storage
        let faults = Faults()

        init() throws {
            let support = URL.temporaryDirectory.appending(path: "synced-results-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
            storage = Storage(support: support)
        }

        var oldFile: URL { storage.url(Store.results.file!) }
        var oldCopy: URL { storage.url(VersionedFile.nextName(Store.results.file!)) }
        var unreadable: URL { storage.url(VersionedFile.asideName(Store.results.file!)) }
        var folder: URL { storage.url(Store.sync.folder!) }
        var scopeFile: URL { folder.appending(path: SyncStore.fileName(for: SyncedResults.scope)) }
        var token: URL { folder.appending(path: Store.installationToken) }

        private var steps: SyncedResults.Steps {
            let faults = faults
            let real = VersionedFile.Steps()
            var steps = SyncedResults.Steps()
            steps.files.write = { data, url, options in
                let index = faults.writes
                faults.writes += 1
                if faults.stopAt == index { throw Stopped() }
                if let from = faults.refuseFrom, index >= from { throw CocoaError(.fileWriteOutOfSpace) }
                faults.events.append("write \(url.lastPathComponent)")
                try real.write(data, url, options)
            }
            steps.files.read = { url in
                if faults.locked.contains(url.lastPathComponent) { throw CocoaError(.fileReadNoPermission) }
                return try real.read(url)
            }
            steps.remove = { urls in
                faults.removals.append(urls)
                return faults.refusesRemoval ? false : Storage.remove(urls)
            }
            steps.exclude = { url in
                faults.events.append("exclude \(url.lastPathComponent)")
                if faults.marksToFail > 0 {
                    faults.marksToFail -= 1
                    throw Stopped()
                }
                try SyncToken.excludeFromBackup(url)
            }
            return steps
        }

        /// The store the app opens on this folder.
        func store() -> SyncedResults { SyncedResults(storage: storage, steps: steps) }

        /// The first task, started the way the app does, on this folder. Each Start takes the next title.
        func launch() -> FirstTask {
            let faults = faults
            return FirstTask(store: store()) { faults.titles.isEmpty ? "result" : faults.titles.removeFirst() }
        }

        func put(_ data: Data, at file: URL) throws {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: file)
        }

        func exists(_ file: URL) -> Bool { FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) }

        private var stored: SyncStore { SyncStore(url: scopeFile, scope: SyncedResults.scope, installation: "") }

        /// What the store file holds, read the way a launch reads it. Nil when there is no file.
        func state() -> SyncState? {
            guard case .file(let file) = stored.load() else { return nil }
            return file.state
        }

        func listed() -> [Entry] { state().map(SyncedResults.results(in:)) ?? [] }

        /// A change another build made to the file, made through the core.
        func edit(_ work: (inout SyncState) throws -> Void) throws {
            guard case .file(var file) = stored.load() else { throw Stopped() }
            try work(&file.state)
            try SyncStore(url: scopeFile, scope: SyncedResults.scope, installation: file.installation).save(file.state)
        }

        /// Every file under the folder.
        func files() throws -> [URL] {
            try FileManager.default.subpathsOfDirectory(atPath: storage.support.path(percentEncoded: false))
                .map(storage.url).filter { !isFolder($0) }
        }

        private func isFolder(_ url: URL) -> Bool {
            var folder: ObjCBool = false
            return FileManager.default.fileExists(atPath: url.path(percentEncoded: false), isDirectory: &folder) && folder.boolValue
        }

        /// Whether any file under the folder holds these bytes.
        func holds(_ words: String) throws -> Bool {
            try files().contains { try Data(contentsOf: $0).range(of: Data(words.utf8)) != nil }
        }
    }

    private let results = StoresTests.entries

    // MARK: The move from the old file

    @Test func aFileVersionOneWroteMovesInWithEveryResultAndIsGone() throws {
        let device = try Device()
        try device.put(StoresTests.versionOne, at: device.oldFile)

        let task = device.launch()

        #expect(task.entries == results)
        #expect(task.stored == .readable)
        #expect(!device.exists(device.oldFile) && !device.exists(device.oldCopy))
        #expect(device.listed() == results)
        #expect(device.launch().entries == results)
    }

    @Test(arguments: [0, 1, 2]) func aStopBeforeAnyWriteOfTheMoveRepeatsItAndLosesNothing(_ cut: Int) throws {
        let device = try Device()
        try device.put(StoresTests.versionTwo, at: device.oldFile)
        device.faults.stopAt = cut

        let stopped = device.launch()

        #expect(stopped.entries == results, "the screen still shows every result")
        #expect(device.listed().isEmpty, "no write reached the results")
        #expect(try Data(contentsOf: device.oldFile) == StoresTests.versionTwo)

        device.faults.relaunch()
        let relaunched = device.launch()

        #expect(relaunched.entries == results)
        #expect(device.listed() == results)
        #expect(!device.exists(device.oldFile))
    }

    @Test func aNewerFileStaysAndNoStoreStartsBesideIt() async throws {
        let device = try Device()
        let newer = Data(#"{"version":3,"entries":[{"title":"kept","colour":"red"}]}"#.utf8)
        try device.put(newer, at: device.oldFile)

        let task = device.launch()
        await task.start().value

        #expect(task.stored == .newer)
        #expect(!task.canStart)
        #expect(task.entries.isEmpty)
        #expect(try Data(contentsOf: device.oldFile) == newer)
        #expect(!device.exists(device.folder), "a store was started beside a file from a newer version")
    }

    @Test func aLockedFileStaysAndTheMoveWaitsForTheUnlock() async throws {
        let device = try Device()
        try device.put(StoresTests.versionTwo, at: device.oldFile)
        device.faults.locked = [device.oldFile.lastPathComponent]

        let task = device.launch()
        await task.start().value

        #expect(task.stored == .locked)
        #expect(task.entries.isEmpty)
        #expect(try Data(contentsOf: device.oldFile) == StoresTests.versionTwo)
        #expect(device.faults.writes == 0)
        #expect(!device.exists(device.folder))

        device.faults.locked = []
        task.reload()

        #expect(task.stored == .readable)
        #expect(task.entries == results)
        #expect(device.listed() == results)
        #expect(!device.exists(device.oldFile))
    }

    // MARK: Saving, deleting, and erasing

    @Test func aResultIsThereAfterARelaunchAndOnlyTheStoreHoldsIt() async throws {
        let device = try Device()
        device.faults.titles = ["kept"]
        let first = device.launch()
        await first.start().value

        let relaunched = device.launch()

        #expect(relaunched.entries == first.entries)
        #expect(relaunched.entries.map(\.title) == ["kept"])
        #expect(!device.exists(device.oldFile))
    }

    @Test func theDiskIsFullDuringASaveAndTheResultStaysOnScreenAndGoesInWithTheNextChange() async throws {
        let device = try Device()
        device.faults.titles = ["first", "second", "third"]
        let task = device.launch()
        await task.start().value
        let before = try Data(contentsOf: device.scopeFile)

        device.faults.refuseFrom = 0
        await task.start().value

        #expect(task.entries.map(\.title) == ["second", "first"], "the result stays on screen")
        #expect(task.save == .owed)
        #expect(try Data(contentsOf: device.scopeFile) == before)
        device.faults.relaunch()
        #expect(device.launch().entries.map(\.title) == ["first"], "a relaunch before the retry loses it, which is why the person is told")

        await task.start().value

        #expect(task.entries.map(\.title) == ["third", "second", "first"])
        #expect(task.save == .saved)
        #expect(device.faults.writes == 1, "what was owed goes in with the change, in one write")
        #expect(device.launch().entries == task.entries)
    }

    @Test func aDeletedResultsWordsAreNowhereInTheFolder() async throws {
        let device = try Device()
        device.faults.titles = ["needle in the folder", "other"]
        let task = device.launch()
        await task.start().value
        await task.start().value
        #expect(try device.holds("needle in the folder"), "the search finds the words while the result is there")
        let removed = try #require(task.entries.last)

        task.remove(removed)

        #expect(try !device.holds("needle in the folder"))
        #expect(try device.holds("other"))
        _ = device.launch()
        #expect(try !device.holds("needle in the folder"), "a launch after it brought them back")
    }

    @Test func undoMakesANewResultAndTheStoreKeepsTheOldIdDeleted() async throws {
        let device = try Device()
        device.faults.titles = ["kept"]
        let task = device.launch()
        let undo = UndoManager()
        undo.groupsByEvent = false
        await task.start().value
        let entry = try #require(task.entries.first)

        undo.beginUndoGrouping()
        task.remove(entry, undo: undo)
        undo.endUndoGrouping()
        undo.undo()

        let back = try #require(task.entries.first)
        #expect(task.entries.count == 1 && back.title == entry.title && back.created == entry.created && back.id != entry.id)
        #expect(device.listed() == [back])
        let state = try #require(device.state())
        #expect(state.deleted.contains(SyncedResults.item(entry)) && state.head(of: SyncedResults.item(entry)) == nil)

        undo.redo()

        #expect(task.entries.isEmpty)
        #expect(device.listed().isEmpty)
        #expect(device.launch().entries.isEmpty)
    }

    /// A copy of the folder as a backup holds it: the token is marked out of backup, so it is not there.
    private func backup(of device: Device) throws -> Device {
        let copy = try Device()
        try FileManager.default.copyItem(at: device.folder, to: copy.folder)
        try FileManager.default.removeItem(at: copy.token)
        return copy
    }

    @Test func aFolderRestoredFromABackupHasNoTokenAndOpensUnderANewWriter() async throws {
        let device = try Device()
        device.faults.titles = ["one", "two"]
        let task = device.launch()
        await task.start().value
        await task.start().value
        let writer = try #require(device.state()?.writer)
        let restored = try backup(of: device)

        let reopened = restored.launch()

        #expect(reopened.entries == task.entries)
        #expect(try #require(restored.state()).writer != writer)
        #expect(try String(contentsOf: restored.token, encoding: .utf8) != String(contentsOf: device.token, encoding: .utf8))
        restored.faults.titles = ["three"]
        await reopened.start().value
        #expect(restored.listed().count == 3)
    }

    /// Whether the system leaves the file out of a backup. On a Mac it reads the attribute the value is kept in, as the
    /// crash reports' tests do, because asking Foundation can wait on Time Machine's service.
    private func isOutOfBackup(_ file: URL) throws -> Bool {
        #if os(macOS)
        getxattr(file.path(percentEncoded: false), "com.apple.metadata:com_apple_backup_excludeItem", nil, 0, 0, XATTR_NOFOLLOW) >= 0
        #else
        let fresh = URL(filePath: file.path(percentEncoded: false))
        return try fresh.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true
        #endif
    }

    #if !os(watchOS)

    @Test func theExportLeavesTheTokenOut() async throws {
        let device = try Device()
        let task = device.launch()
        await task.start().value
        let data = try ExportFile(storage: device.storage).data()
        let export = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let token = try String(contentsOf: device.token, encoding: .utf8)

        #expect((export["results"] as? [[String: Any]])?.count == 1, "the export holds the result the store holds")
        #expect(export["files"] == nil)
        #expect(!String(decoding: data, as: UTF8.self).contains(token))
    }
    #endif
}
#endif
