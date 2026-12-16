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
}
#endif
