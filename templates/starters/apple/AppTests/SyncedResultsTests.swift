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

    @Test func theMoveWritesTheTokenThenTheStoreThenEveryResultInOneWriteAndOnlyThenRemovesTheOldFile() throws {
        let device = try Device()
        try device.put(StoresTests.versionTwo, at: device.oldFile)

        _ = device.launch()

        let name = device.scopeFile.lastPathComponent
        #expect(device.faults.events == ["write installation", "exclude installation", "write \(name)", "write \(name)"])
        #expect(device.faults.writes == 3)
        #expect(device.faults.removals == [[device.oldFile, device.oldCopy]])
        #expect(device.listed() == results, "the one write after the empty store holds every result")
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

    @Test func aCleanUpThatStopsLeavesTheOldFileAndTheNextLaunchMakesNoSecondCopy() throws {
        let device = try Device()
        try device.put(StoresTests.versionTwo, at: device.oldFile)
        device.faults.refusesRemoval = true

        let first = device.launch()

        #expect(first.entries == results)
        #expect(device.exists(device.oldFile), "the clean-up did not happen")
        #expect(device.listed() == results)

        device.faults.relaunch()
        let second = device.launch()

        #expect(second.entries == results)
        #expect(device.state()?.revisions.count == results.count, "a result was copied twice")
        #expect(!device.exists(device.oldFile))
    }

    @Test func aResultDeletedAfterAFailedCleanUpStaysDeletedAtTheNextLaunch() throws {
        let device = try Device()
        try device.put(StoresTests.versionTwo, at: device.oldFile)
        device.faults.refusesRemoval = true
        let task = device.launch()
        let removed = try #require(task.entries.first)

        task.remove(removed)
        #expect(device.exists(device.oldFile), "the old file still holds the result")

        device.faults.relaunch()
        let relaunched = device.launch()

        #expect(relaunched.entries == [results[1]])
        #expect(device.listed() == [results[1]])
        #expect(device.state()?.deleted.contains(SyncedResults.item(removed)) == true)
        #expect(!device.exists(device.oldFile))
        #expect(try !device.holds(removed.title))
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

    @Test func aBrokenFileIsSetAsideAndItsCopyOutlivesTheMove() async throws {
        let device = try Device()
        let broken = Data("not the results".utf8)
        try device.put(broken, at: device.oldFile)

        let task = device.launch()
        #expect(task.entries.isEmpty)
        await task.start().value

        #expect(task.entries.count == 1)
        #expect(try Data(contentsOf: device.unreadable) == broken, "the copy that could not be read was removed")
        #expect(!device.exists(device.oldFile))
        #expect(device.listed() == task.entries)
    }

    @Test(arguments: [0, 1, 2]) func theDiskIsFullDuringTheMoveAndTheNextChangeFinishesIt(_ refuseFrom: Int) async throws {
        let device = try Device()
        try device.put(StoresTests.versionTwo, at: device.oldFile)
        device.faults.refuseFrom = refuseFrom

        let task = device.launch()

        #expect(task.entries == results, "the results stay on screen")
        #expect(task.save == .saved, "nothing the person did is unsaved")
        #expect(try Data(contentsOf: device.oldFile) == StoresTests.versionTwo)

        device.faults.relaunch()
        device.faults.titles = ["new"]
        await task.start().value

        #expect(task.entries.count == 3 && task.save == .saved)
        // The token if it was not written, the empty store if it was not written, and then one write for all of it.
        #expect(device.faults.writes == 3 - refuseFrom)
        #expect(device.listed() == task.entries)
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

    @Test func aResultThatCouldNotBeSavedIsSavedAgainWhenTheAppBecomesActive() async throws {
        let device = try Device()
        let task = device.launch()
        device.faults.refuseFrom = 0
        await task.start().value
        #expect(task.save == .owed)

        task.reload()
        #expect(task.save == .owed, "the disk is still full")

        device.faults.relaunch()
        task.reload()

        #expect(task.save == .saved)
        #expect(device.faults.writes == 1)
        #expect(device.launch().entries == task.entries)
    }

    @Test func aDeleteThatCouldNotBeSavedStaysOnScreenAndGoesInWithTheNextChange() async throws {
        let device = try Device()
        device.faults.titles = ["a result to remove", "kept"]
        let task = device.launch()
        await task.start().value
        await task.start().value
        let removed = try #require(task.entries.last)

        device.faults.refuseFrom = 0
        task.remove(removed)
        #expect(task.entries.map(\.title) == ["kept"] && task.save == .owed)
        device.faults.relaunch()
        #expect(device.launch().entries.map(\.title) == ["kept", "a result to remove"], "a relaunch before the retry brings it back")

        device.faults.titles = ["next"]
        await task.start().value

        #expect(task.entries.map(\.title) == ["next", "kept"] && task.save == .saved)
        #expect(device.launch().entries == task.entries)
        #expect(try !device.holds("a result to remove"))
    }

    @Test func theStoreRemovesOnlyWhatTheScreenRemovedNotAResultThatArrivedElsewhere() throws {
        let device = try Device()
        let store = device.store()
        let (screen, arrived) = (results[0], results[1])
        // The store holds a result the lists never named, as one from another device will be.
        #expect(store.save(from: [], to: [screen, arrived]))

        #expect(store.save(from: [screen], to: []))

        #expect(device.listed() == [arrived])
    }

    @Test func aRemovedResultCannotBeSavedAgainUnderItsId() throws {
        let device = try Device()
        let store = device.store()
        let entry = results[0]
        #expect(store.save(from: [], to: [entry]))
        #expect(store.save(from: [entry], to: []))

        #expect(!store.save(from: [], to: [entry]), "a deleted id stays deleted")

        #expect(device.listed().isEmpty)
    }

    @Test func theDiskRefusesAnEraseAndTheNextEraseFinishesIt() async throws {
        let device = try Device()
        device.faults.titles = ["kept"]
        let task = device.launch()
        await task.start().value
        device.faults.refusesRemoval = true

        #expect(await task.erase() == false)

        #expect(task.entries.isEmpty)
        #expect(device.exists(device.folder))

        device.faults.relaunch()
        #expect(await task.erase())
        #expect(try device.files().isEmpty)
    }

    @Test func theDiskIsFullDuringAnEraseAndNothingIsOwedAfterIt() async throws {
        let device = try Device()
        device.faults.titles = ["kept"]
        let task = device.launch()
        await task.start().value
        device.faults.refuseFrom = 0

        #expect(await task.erase())

        #expect(task.save == .saved)
        #expect(try device.files().isEmpty)
    }

    @Test func eraseEverythingWhileASaveIsOwedWritesNothingAfterwardsAndTheNextResultStartsANewStore() async throws {
        let device = try Device()
        device.faults.titles = ["kept", "owed", "after"]
        let task = device.launch()
        await task.start().value
        let writer = try #require(device.state()?.writer)
        let token = try String(contentsOf: device.token, encoding: .utf8)
        device.faults.refuseFrom = 0
        await task.start().value
        #expect(task.save == .owed)
        device.faults.relaunch()

        #expect(await task.erase())

        #expect(task.save == .saved)
        let written = device.faults.writes
        task.reload()
        task.trySavingAgain()
        #expect(device.faults.writes == written, "something was written after the erase")
        #expect(try device.files().isEmpty)

        await task.start().value

        #expect(task.entries.map(\.title) == ["after"])
        #expect(device.listed() == task.entries)
        #expect(try #require(device.state()).writer != writer, "the new store reused the old writer")
        #expect(try String(contentsOf: device.token, encoding: .utf8) != token, "the new store reused the old token")
    }

    // MARK: What a result looks like

    @Test func twoResultsMadeAtTheSameInstantKeepOneOrderWhateverOrderTheyArrive() throws {
        let when = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let low = Entry(id: UUID(uuidString: "00000000-0000-4000-8000-000000000001")!, title: "low", created: when)
        let high = Entry(id: UUID(uuidString: "ffffffff-0000-4000-8000-000000000002")!, title: "high", created: when)
        let older = Entry(title: "older", created: when.addingTimeInterval(-60))

        for arrival in [[low, high, older], [older, high, low], [high, older, low]] {
            let device = try Device()
            #expect(device.store().save(from: [], to: arrival))
            #expect(device.listed() == [low, high, older], "\(arrival.map(\.title))")
        }

        // The old file lists them the other way round, and the move puts them in the same order.
        let device = try Device()
        try device.put(EntryStore.versionTwo(JSONEncoder().encode([high, low, older])), at: device.oldFile)
        #expect(device.launch().entries == [low, high, older])
    }

    @Test func aResultKeepsItsDateExactlyAndItsIdInLowerCase() throws {
        let device = try Device()
        let exact = Entry(
            id: UUID(uuidString: "6F9619FF-8B86-D011-B42D-00C04FC964FF")!, title: "東京湾 \"exact\"",
            created: Date(timeIntervalSinceReferenceDate: 800_000_060.123456789))
        #expect(device.store().save(from: [], to: [exact]))

        #expect(device.launch().entries == [exact], "the date changed by a bit")
        let item = try #require(SyncID("6f9619ff-8b86-d011-b42d-00c04fc964ff"))
        let content = try #require(device.state()?.head(of: item)?.content)
        guard case .object(let fields) = content else {
            Issue.record("The content is not an object.")
            return
        }
        #expect(Set(fields.keys) == ["type", "title", "created"])
        #expect(fields["type"] == .string("result") && fields["title"] == .string("東京湾 \"exact\""))
        #expect(fields["created"] == .number(exact.created.timeIntervalSinceReferenceDate))
        // A whole number of seconds is written as a whole number, as an old file wrote it.
        let whole = Entry(title: "whole", created: Date(timeIntervalSinceReferenceDate: 800_000_000))
        #expect(
            SyncedResults.content(of: whole, over: nil)
                == .object(["type": .string("result"), "title": .string("whole"), "created": .integer(800_000_000)]))
    }

    @Test func aKeyAnotherBuildWroteInsideAResultStaysWhenThisBuildEditsIt() throws {
        let device = try Device()
        let entry = results[0]
        #expect(device.store().save(from: [], to: [entry]))
        let item = SyncedResults.item(entry)
        try device.edit { state in
            guard case .object(var fields)? = state.head(of: item)?.content else { throw Stopped() }
            fields["colour"] = .array([.string("red")])
            _ = try state.save(item: item, revision: SyncID("another-build")!, content: .object(fields))
        }

        let reopened = device.store()
        #expect(reopened.load() == .entries([entry]))
        var changed = entry
        changed.title = "edited"
        #expect(reopened.save(from: [entry], to: [changed]))

        guard case .object(let fields)? = device.state()?.head(of: item)?.content else {
            Issue.record("The content is not an object.")
            return
        }
        #expect(fields["colour"] == .array([.string("red")]) && fields["title"] == .string("edited"))
    }

    @Test func anItemOfAnotherTypeStaysInTheFileAndIsNotListed() throws {
        let device = try Device()
        #expect(device.store().save(from: [], to: [results[0]]))
        try device.edit { state in
            _ = try state.save(
                item: SyncID("other-item")!, revision: SyncID("other-revision")!,
                content: .object(["type": .string("note"), "text": .string("a note")]))
        }

        let reopened = device.store()
        #expect(reopened.load() == .entries([results[0]]))
        #expect(reopened.save(from: [results[0]], to: [results[0], results[1]]))

        #expect(device.listed() == [results[0], results[1]])
        #expect(try String(contentsOf: device.scopeFile, encoding: .utf8).contains("a note"))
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

    // MARK: A backup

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

    @Test func aDeviceRestoredToAnOlderDayReusesNoCounterTheOldWriterSpent() async throws {
        let device = try Device()
        device.faults.titles = ["one", "two", "three"]
        let task = device.launch()
        await task.start().value
        let day = try backup(of: device)
        let older = try #require(day.state())
        await task.start().value
        await task.start().value
        let spent = try #require(device.state())

        // The same device is restored to that day, and the token is not in what comes back.
        try FileManager.default.removeItem(at: device.folder)
        try FileManager.default.copyItem(at: day.folder, to: device.folder)
        let restored = device.launch()
        #expect(restored.entries.map(\.title) == ["one"])
        device.faults.titles = ["again"]
        await restored.start().value

        let newest = try #require(device.state()?.head(of: SyncedResults.item(restored.entries[0])))
        #expect(newest.writer != spent.writer)
        #expect(newest.counter > (older.revisions.values.map(\.counter).max() ?? 0), "the counter is not above the older day's")
        #expect(!spent.revisions.values.contains { $0.writer == newest.writer && $0.counter == newest.counter })
    }

    @Test func aRestoredFolderWhoseTokenCannotBeWrittenStillShowsItsResultsAndOwesTheNextChange() async throws {
        let device = try Device()
        device.faults.titles = ["one", "two"]
        let first = device.launch()
        await first.start().value
        await first.start().value
        // The store file came back from a backup and the token did not, and the disk refuses every write.
        let restored = try backup(of: device)
        restored.faults.refuseFrom = 0
        restored.faults.titles = ["new"]

        let task = restored.launch()

        #expect(task.entries.map(\.title) == ["two", "one"], "a person with results sees an empty list")
        await task.start().value
        #expect(task.entries.map(\.title) == ["new", "two", "one"])
        #expect(task.save == .owed)

        restored.faults.relaunch()
        task.reload()

        #expect(task.save == .saved)
        #expect(restored.listed() == task.entries)
        #expect(restored.state()?.revisions.count == 3, "a result is in the store once")
    }

    @Test func theStoreAndAnOldFileThatWasNeverMovedAreBothOnScreenWhenNothingCanBeWritten() throws {
        let device = try Device()
        #expect(device.store().save(from: [], to: [results[0]]))
        // The store, with the first result, came back from a backup without its token, and an old file holds the second.
        let restored = try backup(of: device)
        let oldFile = try EntryStore.versionTwo(JSONEncoder().encode([results[1]]))
        try restored.put(oldFile, at: restored.oldFile)
        restored.faults.refuseFrom = 0

        let task = restored.launch()

        #expect(task.entries == results, "each result once, newest first")
        #expect(try Data(contentsOf: restored.oldFile) == oldFile)
    }

    // MARK: The token and the mark that keeps it out of a backup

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

    @Test func theTokenIsOutOfBackupAfterEachTimeItIsWritten() throws {
        let device = try Device()
        _ = device.launch()
        #expect(try isOutOfBackup(device.token), "the token travels in a backup")

        try FileManager.default.removeItem(at: device.token)
        _ = device.launch()

        #expect(try isOutOfBackup(device.token))
        let events = device.faults.events.filter { $0.hasSuffix("installation") }
        #expect(events == ["write installation", "exclude installation", "write installation", "exclude installation"])
    }

    @Test func aStopBetweenWritingTheTokenAndMarkingItLeavesItMarkedAtTheNextLaunch() throws {
        let device = try Device()
        device.faults.marksToFail = 1

        _ = device.launch()
        #expect(device.exists(device.token))
        #expect(try !isOutOfBackup(device.token), "this step is the stop: the token was written and not marked")

        device.faults.relaunch()
        _ = device.launch()

        #expect(try isOutOfBackup(device.token), "the token stayed in every backup")
    }

    @Test func aMarkThatCannotBeSetDoesNotStopTheStoreFromOpeningAndIsSetWhenItWorks() async throws {
        let device = try Device()
        device.faults.marksToFail = 100
        device.faults.titles = ["kept", "again"]

        let task = device.launch()
        await task.start().value
        let relaunched = device.launch()

        #expect(task.save == .saved, "the store did not open while the mark failed")
        #expect(relaunched.entries == task.entries)
        #expect(try !isOutOfBackup(device.token))

        device.faults.marksToFail = 0
        let marked = device.launch()
        await marked.start().value

        #expect(marked.save == .saved && marked.entries.count == 2)
        #expect(try isOutOfBackup(device.token))
    }

    @Test func aWriteInOneStepOverAMarkedFileDropsTheMarkWhichIsWhyTheMarkFollowsEachWrite() throws {
        let file = URL.temporaryDirectory.appending(path: "marked-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: file) }
        try Data("first".utf8).write(to: file, options: .atomic)
        try SyncToken.excludeFromBackup(file)
        #expect(try isOutOfBackup(file))

        try Data("second".utf8).write(to: file, options: .atomic)

        #expect(try !isOutOfBackup(file), "this platform keeps the mark through a write in one step")
    }

    @Test func theStoreFileTravelsInABackupAndOnlyTheTokenDoesNot() async throws {
        let device = try Device()
        let task = device.launch()
        await task.start().value

        #expect(try isOutOfBackup(device.token))
        #expect(try !isOutOfBackup(device.scopeFile))
        #expect(Store.sync.travelsInBackup)
    }

    @Test func theStoreHasTheCoreVersionAndTheClassTheResultsHad() {
        #expect(Store.sync.version == SyncStore.version)
        #expect(Store.sync.protection == Store.results.protection)
    }

    @Test func theFolderHoldsTheTokenAndOneStoreFileAndNothingElse() throws {
        let device = try Device()
        _ = device.launch()

        let names = try device.files().map(\.lastPathComponent).sorted()

        #expect(names == [Store.installationToken, device.scopeFile.lastPathComponent].sorted())
    }

    // MARK: Export

    #if !os(watchOS)
    @Test func theExportOfTheStoreIsTheExportOfTheOldFile() throws {
        let old = try Device()
        try old.put(StoresTests.versionTwo, at: old.oldFile)
        let synced = try Device()
        #expect(synced.store().save(from: [], to: results))
        let when = Date(timeIntervalSince1970: 1_800_000_000)

        let expected = try ExportFile(storage: old.storage).data(exported: when)
        let found = try ExportFile(storage: synced.storage).data(exported: when)

        #expect(found == expected, "a person's file looks different with sync")
    }

    @Test func aStoreFileFromANewerBuildGoesInTheExportWholeAndNoResultsAreClaimed() throws {
        let device = try Device()
        #expect(device.store().save(from: [], to: results))
        var file = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: device.scopeFile)) as? [String: Any])
        file["version"] = SyncStore.version + 1
        let newer = try JSONSerialization.data(withJSONObject: file, options: .sortedKeys)
        try newer.write(to: device.scopeFile)

        let data = try ExportFile(storage: device.storage).data()
        let export = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])

        #expect(export["results"] == nil)
        let files = try #require(export["files"] as? [[String: String]])
        #expect(files.map { $0["name"] } == ["Sync/" + device.scopeFile.lastPathComponent])
        #expect(files.first.flatMap { $0["base64"] }.flatMap { Data(base64Encoded: $0) } == newer)
        #expect(try Data(contentsOf: device.scopeFile) == newer)
    }

    @Test func theExportHoldsResultsFromTheOldFileThatNoMoveHasTakenYetAndStartsNoStore() throws {
        let device = try Device()
        try device.put(StoresTests.versionTwo, at: device.oldFile)

        let export = try #require(JSONSerialization.jsonObject(with: ExportFile(storage: device.storage).data()) as? [String: Any])

        #expect((export["results"] as? [[String: Any]])?.count == results.count)
        #expect(!device.exists(device.folder), "an export started a store")
    }

    @Test func theExportCarriesTheCopyOfABrokenFileAfterTheMove() throws {
        let device = try Device()
        let broken = Data("not the results".utf8)
        try device.put(broken, at: device.oldFile)
        _ = device.launch()

        let export = try #require(JSONSerialization.jsonObject(with: ExportFile(storage: device.storage).data()) as? [String: Any])

        let files = try #require(export["files"] as? [[String: String]])
        #expect(files.map { $0["name"] } == [VersionedFile.asideName(Store.results.file!)])
        #expect(files.first.flatMap { $0["base64"] }.flatMap { Data(base64Encoded: $0) } == broken)
    }

    @Test func theExportLeavesTheTokenOut() async throws {
        let device = try Device()
        let task = device.launch()
        await task.start().value
        let data = try ExportFile(storage: device.storage).data()
        let export = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let token = try String(contentsOf: device.token, encoding: .utf8)

        #expect(export["files"] == nil)
        #expect(!String(decoding: data, as: UTF8.self).contains(token))
    }
    #endif
}
#endif
