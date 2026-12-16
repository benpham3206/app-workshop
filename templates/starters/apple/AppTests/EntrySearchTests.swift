import Foundation
import Testing

@testable import {{TEST_HOST_NAME}}

/// The search field above the results: what it keeps in the list, and the state it shows.
struct EntrySearchTests {
    private func results(_ titles: String...) -> [Entry] {
        titles.map { Entry(title: $0) }
    }

    /// With a query typed, a swipe on the second row is the second matching result, not the second of all.
    @Test func aDeleteWhileSomethingIsTypedReachesTheRowOnScreen() {
        let entries = results("tea one", "coffee", "tea two", "tea three")

        #expect(entries.shown(at: [1], matching: "tea").map(\.title) == ["tea two"])
        #expect(entries.shown(at: [0, 2], matching: "tea").map(\.title) == ["tea one", "tea three"])
        #expect(entries.shown(at: [1], matching: "").map(\.title) == ["coffee"])
    }
}
