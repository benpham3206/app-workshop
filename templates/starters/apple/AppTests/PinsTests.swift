#if MODULE_PINS
import Foundation
import Testing

@testable import {{TEST_HOST_NAME}}

/// A delete at a row means the row the list shows, a pin follows its result through removal and Undo, and no pin is
/// forgotten for a result that is out of sight.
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

    @Test func aRemovedResultTakesItsPinAndUndoBringsItBack() async throws {
        let defaults = defaults()
        let shelf = PinShelf(defaults: defaults)
        let task = FirstTask(sampleEntries: results("c", "b", "a"))
        let undo = UndoManager()
        undo.groupsByEvent = false
        task.tell(shelf)
        let removed = try #require(task.entries.last)
        shelf.pin(removed.id, at: moment(5))

        undo.beginUndoGrouping()
        task.remove(removed, undo: undo)
        undo.endUndoGrouping()
        #expect(shelf.pinned.isEmpty)
        #expect(defaults.object(forKey: Store.Key.pinned) == nil, "a removed result's pin is not kept")

        undo.undo()
        let back = try #require(task.entries.last)
        #expect(back.id != removed.id)
        #expect(shelf.pinned == [back.id: moment(5)], "the pin comes back on the new result, with its old time")
        #expect(shelf.ordered(task.entries).first == back)
        #expect(PinShelf(defaults: defaults).pinned == [back.id: moment(5)])

        undo.redo()
        #expect(shelf.pinned.isEmpty)

        undo.undo()
        let again = try #require(task.entries.last)
        #expect(shelf.pinned == [again.id: moment(5)], "Undo after Redo brings it back once more")
    }

    /// While the device is locked the list is empty because the results are unknown, not because they are gone. A newer
    /// version's file and another account look the same.
    @Test func noPinIsForgottenForAResultThatIsOutOfSight() {
        let defaults = defaults()
        PinShelf(defaults: defaults).pin(Entry.ID(), at: moment(1))

        let relaunched = PinShelf(defaults: defaults)
        FirstTask(sampleEntries: []).tell(relaunched)

        #expect(relaunched.pinned.count == 1)
        #expect(PinShelf(defaults: defaults).pinned.count == 1)
    }
}
#endif
