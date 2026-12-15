import Foundation
import Testing

@testable import {{TEST_HOST_NAME}}

/// The search field above the results: what it keeps in the list, and the state it shows.
struct EntrySearchTests {
    private func results(_ titles: String...) -> [Entry] {
        titles.map { Entry(title: $0) }
    }

    @Test func caseDoesNotMatter() {
        let entries = results("Morning Walk", "evening run")

        #expect(entries.matching("MORNING").map(\.title) == ["Morning Walk"])
        #expect(entries.matching("Evening").map(\.title) == ["evening run"])
    }

    @Test func accentsDoNotMatter() {
        let entries = results("Café au lait", "Plain tea")

        #expect(entries.matching("cafe").map(\.title) == ["Café au lait"])
        #expect(entries.matching("CAFÉ").map(\.title) == ["Café au lait"])
        #expect(results("Cafe").matching("café").count == 1)
    }

    @Test func textWithNoSpacesBetweenWordsMatchesInsideIt() {
        #expect(results("東京湾 report", "Osaka").matching("東京").map(\.title) == ["東京湾 report"])
    }

    @Test func theSpacesAroundAQueryAreIgnored() {
        #expect(results("Café au lait").matching("  café ").count == 1)
    }

    @Test func nothingTypedListsEveryResultInItsOwnOrder() {
        let entries = results("b", "a", "c")

        #expect(entries.matching("").map(\.title) == ["b", "a", "c"])
        #expect(entries.matching("   ").map(\.title) == ["b", "a", "c"])
        #expect(entries.searchState(for: "") == .nothingTyped)
        #expect(entries.searchState(for: " \n") == .nothingTyped)
    }

    @Test func aQueryThatMatchesNothingIsItsOwnState() {
        let entries = results("Morning Walk")

        #expect(entries.matching("zebra").isEmpty)
        #expect(entries.searchState(for: "zebra") == .noMatch)
        #expect(entries.searchState(for: "walk") == .results)
    }

    /// With a query typed, a swipe on the second row is the second matching result, not the second of all.
    @Test func aDeleteWhileSomethingIsTypedReachesTheRowOnScreen() {
        let entries = results("tea one", "coffee", "tea two", "tea three")

        #expect(entries.shown(at: [1], matching: "tea").map(\.title) == ["tea two"])
        #expect(entries.shown(at: [0, 2], matching: "tea").map(\.title) == ["tea one", "tea three"])
        #expect(entries.shown(at: [1], matching: "").map(\.title) == ["coffee"])
    }

    @Test func aRowThatIsNoLongerThereDeletesNothing() {
        #expect(results("tea").shown(at: [4], matching: "tea").isEmpty)
    }

    /// The task keeps every result while the field hides some, so erasing or undoing never loses one.
    @Test func filteringNeverChangesWhatTheTaskKeeps() async {
        let task = FirstTask(sampleEntries: results("tea", "coffee"))

        _ = task.entries.matching("tea")

        #expect(task.entries.count == 2)
    }
}
