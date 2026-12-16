#if MODULE_PINS
import Foundation
import Testing

@testable import {{TEST_HOST_NAME}}

/// A pinned result comes first, a delete at a row means the row the list shows, and a pin follows its result through
/// removal, Undo, a relaunch, and Erase Everything.
struct PinsTests {
    /// Defaults of their own, so a test never reads the app's real pins.
    private func defaults() -> UserDefaults {
        UserDefaults(suiteName: "pins-\(UUID().uuidString)")!
    }

    /// Results as the task keeps them, newest first.
    private func results(_ titles: String...) -> [Entry] {
        titles.map { Entry(title: $0) }
    }

    private func moment(_ minutes: Double) -> Date {
        Date(timeIntervalSince1970: 1_800_000_000 + minutes * 60)
    }

    // MARK: Order

    @Test func pinnedResultsComeFirstAndThePinnedLastIsOnTop() {
        let entries = results("d", "c", "b", "a")
        let shelf = PinShelf(defaults: defaults())
        shelf.pin(entries[3].id, at: moment(1))  // a
        shelf.pin(entries[1].id, at: moment(2))  // c

        #expect(shelf.ordered(entries).map(\.title) == ["c", "a", "d", "b"])
    }

    @Test func theRestStayNewestFirst() {
        let entries = results("e", "d", "c", "b", "a")
        let shelf = PinShelf(defaults: defaults())
        shelf.pin(entries[2].id)

        #expect(shelf.ordered(entries).map(\.title) == ["c", "e", "d", "b", "a"])
    }

    @Test func nothingPinnedLeavesTheOrderAlone() {
        let entries = results("c", "b", "a")

        #expect(PinShelf(defaults: defaults()).ordered(entries) == entries)
    }

    @Test func twoPinsAtOneMomentKeepTheNewerResultFirst() {
        let entries = results("c", "b", "a")
        let shelf = PinShelf(defaults: defaults())
        shelf.pin(entries[2].id, at: moment(1))
        shelf.pin(entries[0].id, at: moment(1))

        #expect(shelf.ordered(entries).map(\.title) == ["c", "a", "b"])
    }

    @Test func unpinningReturnsTheResultToItsPlaceInTime() {
        let entries = results("c", "b", "a")
        let shelf = PinShelf(defaults: defaults())
        shelf.pin(entries[2].id)
        #expect(shelf.ordered(entries).map(\.title) == ["a", "c", "b"])

        shelf.unpin(entries[2].id)

        #expect(shelf.ordered(entries) == entries)
    }

    @Test func aResultThatIsPinnedKeepsItsTimeWhenPinnedAgain() {
        let entries = results("b", "a")
        let shelf = PinShelf(defaults: defaults())
        shelf.pin(entries[1].id, at: moment(1))
        shelf.pin(entries[0].id, at: moment(2))

        shelf.pin(entries[1].id, at: moment(3))  // A second window reports the same swipe.

        #expect(shelf.ordered(entries).map(\.title) == ["b", "a"])
        #expect(shelf.pinned[entries[1].id] == moment(1))
    }

    @Test func toggleSaysWhetherTheResultIsPinnedNow() {
        let shelf = PinShelf(defaults: defaults())
        let id = Entry.ID()

        #expect(shelf.toggle(id))
        #expect(shelf.isPinned(id))
        #expect(!shelf.toggle(id))
        #expect(!shelf.isPinned(id))
    }

    @Test func aSearchKeepsTheOrderOfThePinnedAndTheRest() {
        let entries = results("tea 4", "coffee 3", "tea 2", "tea 1")
        let shelf = PinShelf(defaults: defaults())
        shelf.pin(entries[3].id, at: moment(1))
        shelf.pin(entries[1].id, at: moment(2))

        #expect(shelf.ordered(entries).matching("tea").map(\.title) == ["tea 1", "tea 4", "tea 2"])
        #expect(shelf.ordered(entries).matching("coffee").map(\.title) == ["coffee 3"])
        #expect(shelf.ordered(entries).matching("").map(\.title) == ["coffee 3", "tea 1", "tea 4", "tea 2"])
    }

    // MARK: Delete

    /// The list shows the pinned results first, so the row a person swipes is not that place in the task's own order.
    @Test func aDeleteAtARowRemovesTheResultThatRowShows() throws {
        let task = FirstTask(sampleEntries: results("d", "c", "b", "a"))
        let shelf = PinShelf(defaults: defaults())
        shelf.pin(try #require(task.entries.last).id)  // a, which the list shows in row 0.
        let shown = shelf.ordered(task.entries)
        #expect(shown.map(\.title) == ["a", "d", "c", "b"])

        for entry in shown.shown(at: [0], matching: "") { task.remove(entry) }

        #expect(task.entries.map(\.title) == ["d", "c", "b"])
    }

    @Test func aDeleteWhileSearchingMeansTheRowsOfTheFilteredList() throws {
        let task = FirstTask(sampleEntries: results("tea 3", "coffee 2", "tea 1"))
        let shelf = PinShelf(defaults: defaults())
        shelf.pin(try #require(task.entries.last).id)  // tea 1, so the list shows tea 1, then tea 3.

        let rows = shelf.ordered(task.entries).shown(at: [1], matching: "tea")

        #expect(rows.map(\.title) == ["tea 3"])
    }

    // MARK: Removal and Undo

    @Test func aRemovedResultTakesItsPinAndUndoBringsItBack() async throws {
        let defaults = defaults()
        let shelf = PinShelf(defaults: defaults)
        let task = FirstTask(sampleEntries: results("c", "b", "a"))
        let undo = UndoManager()
        undo.groupsByEvent = false
        let removed = try #require(task.entries.last)
        shelf.pin(removed.id, at: moment(5))

        undo.beginUndoGrouping()
        task.remove(removed, undo: undo)
        undo.endUndoGrouping()
        shelf.follow(task)
        #expect(shelf.pinned.isEmpty)
        #expect(defaults.object(forKey: Store.Key.pinned) == nil, "a removed result's pin is not kept")

        undo.undo()
        shelf.follow(task)
        let back = try #require(task.entries.last)
        #expect(back.id != removed.id)
        #expect(shelf.pinned == [back.id: moment(5)], "the pin comes back on the new result, with its old time")
        #expect(shelf.ordered(task.entries).first == back)
        #expect(PinShelf(defaults: defaults).pinned == [back.id: moment(5)])

        undo.redo()
        shelf.follow(task)
        #expect(shelf.pinned.isEmpty)

        undo.undo()
        shelf.follow(task)
        let again = try #require(task.entries.last)
        #expect(shelf.pinned == [again.id: moment(5)], "Undo after Redo brings it back once more")
    }

    /// A window hears of a removal and of its Undo from one change when both happen before it looks.
    @Test func anUndoThatComesBeforeAnyWindowHeardOfTheRemovalMovesThePin() async throws {
        let shelf = PinShelf(defaults: defaults())
        let task = FirstTask(sampleEntries: results("b", "a"))
        let undo = UndoManager()
        undo.groupsByEvent = false
        let removed = try #require(task.entries.last)
        shelf.pin(removed.id, at: moment(1))

        undo.beginUndoGrouping()
        task.remove(removed, undo: undo)
        undo.endUndoGrouping()
        undo.undo()
        shelf.follow(task)

        let back = try #require(task.entries.last)
        #expect(shelf.pinned == [back.id: moment(1)])
    }

    @Test func twoWindowsThatReportTheSameChangeMoveThePinOnce() async throws {
        let shelf = PinShelf(defaults: defaults())
        let task = FirstTask(sampleEntries: results("b", "a"))
        let undo = UndoManager()
        undo.groupsByEvent = false
        let removed = try #require(task.entries.last)
        shelf.pin(removed.id, at: moment(1))
        undo.beginUndoGrouping()
        task.remove(removed, undo: undo)
        undo.endUndoGrouping()
        shelf.follow(task)
        shelf.follow(task)

        undo.undo()
        shelf.follow(task)
        shelf.follow(task)

        let back = try #require(task.entries.last)
        #expect(shelf.pinned == [back.id: moment(1)])
    }

    // MARK: Relaunch

    @Test func pinsSurviveARelaunch() {
        let defaults = defaults()
        let entries = results("b", "a")
        let shelf = PinShelf(defaults: defaults)
        shelf.pin(entries[1].id, at: moment(1))

        let relaunched = PinShelf(defaults: defaults)

        #expect(relaunched.pinned == [entries[1].id: moment(1)])
        #expect(relaunched.ordered(entries).map(\.title) == ["a", "b"])
    }

    @Test func aRelaunchForgetsThePinOfAResultThatIsGone() {
        let defaults = defaults()
        let entries = results("b", "a")
        let gone = Entry.ID()
        let shelf = PinShelf(defaults: defaults)
        shelf.pin(entries[1].id, at: moment(1))
        shelf.pin(gone, at: moment(2))

        let relaunched = PinShelf(defaults: defaults)
        relaunched.follow(entries.map(\.id), readable: true)

        #expect(relaunched.pinned == [entries[1].id: moment(1)])
        #expect(PinShelf(defaults: defaults).pinned == [entries[1].id: moment(1)])
    }

    /// While the device is locked, the list is empty because the results are unknown, not because they are gone. Every pin
    /// stays until they can be read.
    @Test func aRelaunchWhileTheDeviceIsLockedKeepsEveryPinUntilTheResultsAreRead() throws {
        let defaults = defaults()
        let kept = results("b", "a")
        let gone = Entry.ID()
        let first = PinShelf(defaults: defaults)
        first.pin(kept[1].id, at: moment(1))
        first.pin(gone, at: moment(2))
        let disk = ClosedDisk(kept: kept)
        let task = FirstTask(store: disk)
        #expect(task.stored == .locked)

        let relaunched = PinShelf(defaults: defaults)
        relaunched.follow(task)
        #expect(relaunched.pinned.count == 2, "locked: nothing is known, so nothing is forgotten")
        #expect(PinShelf(defaults: defaults).pinned.count == 2)

        disk.state = .readable
        task.reload()
        relaunched.follow(task)

        #expect(task.stored == .readable)
        #expect(relaunched.pinned == [kept[1].id: moment(1)], "readable: the pin of the result that is gone goes")
        #expect(PinShelf(defaults: defaults).pinned == [kept[1].id: moment(1)])
    }

    /// A newer version's file shows no results either, and an update is what makes it readable.
    @Test func aRelaunchWithAFileANewerVersionSavedKeepsEveryPin() {
        let defaults = defaults()
        let shelf = PinShelf(defaults: defaults)
        shelf.pin(Entry.ID(), at: moment(1))
        let disk = ClosedDisk(kept: [])
        disk.state = .newer
        let task = FirstTask(store: disk)
        #expect(task.stored == .newer)

        shelf.follow(task)

        #expect(shelf.pinned.count == 1)
    }

    @Test func aValueOfAnotherKindUnderTheKeyIsNoPins() {
        let defaults = defaults()
        defaults.set("saved", forKey: Store.Key.pinned)

        #expect(PinShelf(defaults: defaults).pinned.isEmpty)

        defaults.set(["not an id": 1.0], forKey: Store.Key.pinned)

        #expect(PinShelf(defaults: defaults).pinned.isEmpty)
    }

    @Test func unpinningTheLastResultLeavesNoKey() {
        let defaults = defaults()
        let shelf = PinShelf(defaults: defaults)
        let id = Entry.ID()
        shelf.pin(id)
        #expect(defaults.object(forKey: Store.Key.pinned) != nil)

        shelf.unpin(id)

        #expect(defaults.object(forKey: Store.Key.pinned) == nil)
    }

    // MARK: The store

    @Test func theStoreKeepsPinsAsAPreferenceThatTravelsInABackup() {
        #expect(Store.pins.keys == [Store.Key.pinned])
        #expect(Store.pins.file == nil && Store.pins.folder == nil)
        #expect(Store.pins.protection == nil)
        #expect(Store.pins.travelsInBackup)
        #expect(Store.pins.isInThisApp)
    }

    /// A disk that says what the results are: readable, locked, or saved by a newer version.
    final class ClosedDisk: ResultsStore {
        enum State { case locked, newer, readable }
        var state = State.locked
        let kept: [Entry]

        init(kept: [Entry]) {
            self.kept = kept
        }

        func load() -> EntryStore.Loaded {
            switch state {
            case .locked: .locked
            case .newer: .newer
            case .readable: .entries(kept)
            }
        }

        func save(from old: [Entry], to new: [Entry]) -> Bool { true }
        func erase() -> Bool { true }
    }
}

/// Erase Everything and Export Your Data, which save a results file, so a locked screen cannot run them.
extension PinsTests {
    @Suite(.needsAnUnlockedScreen)
    struct WithYourData {
        @Test func eraseEverythingRemovesEveryPinAndWhatUndoCouldBringBack() async throws {
            let app = try YourDataTests.Sandbox()
            let shelf = PinShelf(defaults: app.storage.defaults)
            let task = FirstTask(store: app.results) { "kept" }
            await task.start().value
            await task.start().value
            let undo = UndoManager()
            undo.groupsByEvent = false
            shelf.pin(task.entries[0].id)
            shelf.pin(task.entries[1].id)
            undo.beginUndoGrouping()
            task.remove(task.entries[1], undo: undo)
            undo.endUndoGrouping()
            shelf.follow(task)
            #expect(app.keys().contains(Store.Key.pinned))

            let eraser = Eraser()
            await eraser.erase(Holdings(task: task, storage: app.storage, crashReports: app.reports, pins: shelf))
            shelf.follow(task)

            #expect(eraser.phase == .idle)
            #expect(shelf.pinned.isEmpty)
            #expect(app.keys() == [])
            #expect(PinShelf(defaults: app.storage.defaults).pinned.isEmpty)
        }

        @Test func theExportListsEachPinWithTheTimeItWasPinned() throws {
            let app = try YourDataTests.Sandbox()
            let shelf = PinShelf(defaults: app.storage.defaults)
            let id = Entry.ID()
            shelf.pin(id, at: Date(timeIntervalSince1970: 1_800_000_000))

            let data = try ExportFile(storage: app.storage).data()

            let export = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
            let settings = try #require(export["settings"] as? [String: Any])
            #expect(settings[Store.Key.pinned] as? [String: Double] == [id.uuidString: 1_800_000_000])
        }
    }
}
#endif
