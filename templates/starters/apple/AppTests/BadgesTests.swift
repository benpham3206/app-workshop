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
}
#endif
