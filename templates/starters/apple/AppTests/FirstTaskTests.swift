import Foundation
import Testing

@testable import {{TEST_HOST_NAME}}

/// Test the state transitions of the first task, not SwiftUI layout.
struct FirstTaskTests {
    actor Counter {
        var value = 0
        func increment() { value += 1 }
    }

    struct Failure: Error {}

    @Test func aResultBecomesTheNewestEntry() async {
        let task = FirstTask { "done" }
        await task.start().value
        #expect(task.entries.map(\.title) == ["done"])
        #expect(task.phase == .idle)
    }

    @Test func repeatedStartRunsOperationOnce() async {
        let counter = Counter()
        let task = FirstTask {
            await counter.increment()
            return "ok"
        }
        let first = task.start()
        let second = task.start()
        await first.value
        await second.value
        #expect(await counter.value == 1)
        #expect(task.entries.count == 1)
    }

    @Test func failureCanBeRetried() async {
        let task = FirstTask { throw Failure() }
        await task.start().value
        #expect(task.phase == .failed)
        #expect(!task.failure.isEmpty)
        task.start()
        #expect(task.phase == .working)
    }

    @Test func anEventAPhaseDoesNotExpectChangesNothing() {
        let task = FirstTask { "done" }
        task.dismissFailure()
        #expect(task.phase == .idle)
        #expect(TaskPhase.working.next(.dismissed) == nil)
    }

    @Test func aDismissedFailureReturnsToIdle() async {
        let task = FirstTask { throw Failure() }
        await task.start().value
        task.dismissFailure()
        #expect(task.phase == .idle)
    }

    @Test func stoppingReturnsToIdleAndAddsNoResult() async {
        let task = FirstTask {
            try await Task.sleep(for: .seconds(60))
            return "late"
        }
        let work = task.start()
        task.cancel()
        await work.value
        #expect(task.phase == .idle)
        #expect(task.entries.isEmpty)
    }

    @Test func quickWorkNeverShowsProgressAndSlowWorkDoes() async {
        let (hold, release) = AsyncStream<Void>.makeStream()
        let quick = FirstTask(patience: .seconds(60)) {
            for await _ in hold { break }
            return "done"
        }
        let running = quick.start()
        await Task.yield()
        #expect(quick.phase == .working)
        #expect(!quick.isSlow, "work that has only just started shows no progress")
        release.yield()
        await running.value
        #expect(!quick.isSlow)

        let (gate, open) = AsyncStream<Void>.makeStream()
        let slow = FirstTask(patience: .zero) {
            for await _ in gate { break }
            return "done"
        }
        let work = slow.start()
        await slow.patienceTimer?.value
        #expect(slow.isSlow)
        open.yield()
        await work.value
        #expect(!slow.isSlow, "progress leaves with the work")
    }

    @Test func onlyAResultCountsAsFinished() async {
        let task = FirstTask { "done" }
        await task.start().value
        #expect(task.finished == 1)
        let failing = FirstTask { throw Failure() }
        await failing.start().value
        #expect(failing.finished == 0)
    }

    @Test func undoPutsARemovedEntryBackAndRedoRemovesIt() async throws {
        let task = FirstTask { "kept" }
        let undo = UndoManager()
        undo.groupsByEvent = false
        await task.start().value
        let entry = try #require(task.entries.first)

        undo.beginUndoGrouping()
        task.remove(entry, undo: undo)
        undo.endUndoGrouping()
        #expect(task.entries.isEmpty)

        undo.undo()
        #expect(task.entries == [entry])

        undo.redo()
        #expect(task.entries.isEmpty)
    }
}
