#if MODULE_ACTIVE_ACTIVITY
import Foundation
import Testing

@testable import {{TEST_HOST_NAME}}

/// What the Live Activity says when the task ends. The Lock Screen is readable by anyone who holds the phone, and a
/// state the system refuses leaves the activity on "Working" for good.
struct TaskActivityTests {
    @Test func aStoppedRunShowsNoWordsAndALeftBehindOneNeverClaimsAResult() {
        let stopped = TaskActivityEnding(wasWorking: true, savedAResult: false, failed: false, latest: "Morning walk", showsResult: true)
        #expect(stopped == TaskActivityEnding(wasWorking: true, savedAResult: false, failed: false, latest: nil, showsResult: true))
        #expect(stopped.phase == .stopped)
        #expect(stopped.words == nil)

        // An activity from an earlier launch has no run behind it, so a newest result is not its result.
        let leftBehind = TaskActivityEnding(wasWorking: false, savedAResult: true, failed: false, latest: "Morning walk", showsResult: true)
        #expect(leftBehind.phase == .stopped)
        #expect(leftBehind.words == nil)
    }

    @Test func theResultsWordsReachTheLockScreenOnlyWhenTheProductTurnsThemOn() {
        let hidden = TaskActivityEnding(wasWorking: true, savedAResult: true, failed: false, latest: "Morning walk", showsResult: false)
        #expect(hidden.phase == .done)
        #expect(hidden.words == nil)

        let shown = TaskActivityEnding(wasWorking: true, savedAResult: true, failed: false, latest: "Morning walk", showsResult: true)
        #expect(shown.words == "Morning walk")

        let failed = TaskActivityEnding(wasWorking: true, savedAResult: true, failed: true, latest: "Morning walk", showsResult: true)
        #expect(failed.phase == .failed)
        #expect(failed.words == nil)
    }

    @Test func aLongResultIsCutBeforeTheSystemWouldRefuseTheUpdate() throws {
        let long = String(repeating: "walk ", count: 5_000)
        let ending = TaskActivityEnding(wasWorking: true, savedAResult: true, failed: false, latest: long, showsResult: true)
        let words = try #require(ending.words)
        #expect(words.count <= TaskActivityEnding.longestWords)
        // ActivityKit allows 4 KB of state.
        #expect(words.utf8.count < 1_024)
    }
}
#endif
