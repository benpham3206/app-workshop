#if MODULE_INTELLIGENCE
import Foundation
import Testing

@testable import {{TEST_HOST_NAME}}

/// A suggestion is written by the device, and nothing in the results changes until the person takes it.
///
/// Every test talks to a scripted model, so none of them needs Apple Intelligence, a network, or a clock that runs
/// longer than a blink.
struct IntelligenceTests {
    /// The titles the owner handed back, in order.
    final class Taken {
        var titles: [String] = []
    }

    private func owner(
        _ steps: [ScriptedIntelligence.Step] = [], availability: IntelligenceAvailability = .ready,
        timeLimit: Duration = .seconds(30)
    ) -> (Intelligence, ScriptedIntelligence) {
        let model = ScriptedIntelligence(availability: availability, steps: steps)
        return (Intelligence(model: model, timeLimit: timeLimit), model)
    }

    /// Lets the tasks that feed the owner run until `condition` holds.
    private func until(_ condition: () -> Bool) async {
        var turns = 0
        while !condition() && turns < 5_000 {
            await Task.yield()
            turns += 1
        }
    }

    // MARK: Taking a title is an ordinary change that Undo reverses

    @Test func takingATitleRenamesTheResultAndUndoAndRedoMoveItBack() async throws {
        let task = FirstTask(sampleEntries: [Entry(title: "plan")])
        let id = try #require(task.entries.first?.id)
        let undo = UndoManager()
        undo.groupsByEvent = false
        let (intelligence, _) = owner([.words("Weekly plan")])

        await intelligence.suggestTitle(for: "plan") { title in
            undo.beginUndoGrouping()
            task.rename(id, to: title, undo: undo)
            undo.endUndoGrouping()
        }.value
        #expect(task.entries.map(\.title) == ["plan"], "the result is as it was while the suggestion waits")

        intelligence.take()
        #expect(task.entries.map(\.title) == ["Weekly plan"])
        #expect(task.entries.first?.id == id, "the result keeps its id")

        undo.undo()
        #expect(task.entries.map(\.title) == ["plan"])
        undo.redo()
        #expect(task.entries.map(\.title) == ["Weekly plan"])
    }

    // MARK: The person's text is data
}
#endif
