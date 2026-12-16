#if MODULE_BADGES
import Foundation
import Testing

@testable import {{TEST_HOST_NAME}}

/// A badge is earned once, at its goal, and stays earned.
struct BadgesTests {
    /// Defaults of its own, so a test never reads the app's real badges.
    private func defaults() -> UserDefaults {
        UserDefaults(suiteName: "badges-\(UUID().uuidString)")!
    }

    @Test func theFirstResultEarnsTheFirstBadgeAndNoOther() {
        let shelf = BadgeShelf(defaults: defaults())
        #expect(shelf.record().map(\.id) == ["first"])
        #expect(shelf.newest?.id == "first")
        #expect(shelf.record().isEmpty, "a badge is earned once")
        #expect(shelf.earned.keys.sorted() == ["first"])
    }

    @Test func aBadgeIsEarnedAtItsGoalAndProgressSaysHowFar() {
        let shelf = BadgeShelf(defaults: defaults())
        let five = Badge.all[1]
        for _ in 1...4 { shelf.record() }
        #expect(shelf.earned[five.id] == nil)
        #expect(shelf.progress(toward: five) == 0.8)
        #expect(shelf.record().map(\.id) == [five.id])
        #expect(shelf.progress(toward: five) == 1)
    }

    @Test func erasingForgetsTheBadgesAndTheCount() {
        let defaults = defaults()
        let shelf = BadgeShelf(defaults: defaults)
        shelf.record()

        shelf.erase(through: 2)
        shelf.follow(finished: 2)  // The window reports a result that finished during the erase.

        #expect(shelf.count == 0)
        #expect(shelf.earned.isEmpty)
        #expect(BadgeShelf(defaults: defaults).count == 0)
    }

    @Test func badgesAndTheCountSurviveARelaunch() {
        let defaults = defaults()
        let when = Date(timeIntervalSince1970: 1_800_000_000)
        BadgeShelf(defaults: defaults).record(at: when)

        let relaunched = BadgeShelf(defaults: defaults)
        #expect(relaunched.count == 1)
        #expect(relaunched.earned == ["first": when])
        #expect(relaunched.newest == nil, "a relaunch does not announce an old badge")
    }

    @Test func twoWindowsReportingOneResultCountItOnce() {
        let shelf = BadgeShelf(defaults: defaults())
        shelf.follow(finished: 1)
        shelf.follow(finished: 1)
        #expect(shelf.count == 1)
        shelf.follow(finished: 3)
        #expect(shelf.count == 3)
    }

    @Test func everyBadgeHasItsOwnIdAndAGoalSomeoneCanReach() {
        #expect(Set(Badge.all.map(\.id)).count == Badge.all.count)
        #expect(Badge.all.allSatisfy { $0.goal > 0 })
    }
}
#endif
