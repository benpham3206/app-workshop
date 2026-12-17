#if MODULE_REVIEW
#if !os(watchOS)
import Foundation
import Testing

@testable import {{TEST_HOST_NAME}}

/// A person is asked for a rating at most once for each version of the app, however many results and badges follow.
struct ReviewRequestTests {
    private func day(_ number: Double) -> Date {
        Date(timeIntervalSince1970: 1_800_000_000 + number * 86_400)
    }

    @Test func neverAsksTwiceForOneVersion() {
        var rule = ReviewRule(firstSeen: day(0), reached: ReviewRule.results)
        #expect(rule.asks(now: day(10), version: "1.0", newBadge: false))
        rule.asked(now: day(10), version: "1.0")
        #expect(!rule.asks(now: day(400), version: "1.0", newBadge: true))
        #expect(rule.asks(now: day(400), version: "1.1", newBadge: false))
    }
}
#endif
#endif
