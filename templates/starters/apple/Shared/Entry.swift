import Foundation

/// One saved result of the first task. Replace its fields with what your product makes.
struct Entry: Identifiable, Hashable, Codable, Sendable {
    let id: UUID
    var title: String
    var created: Date

    init(id: UUID = UUID(), title: String, created: Date = .now) {
        self.id = id
        self.title = title
        self.created = created
    }

    /// Whether this result belongs under what the person typed in the search field. Case, accents, and the
    /// spaces around the query do not matter, and an empty query matches every result. Apple's
    /// `localizedStandardContains` is "a case and diacritic insensitive, locale-aware search", read 2026-12-14:
    /// https://developer.apple.com/documentation/foundation/nsstring/localizedstandardcontains(_:)
    ///
    /// The search field and Spotlight's entity query both call this, so the two never disagree.
    /// Add each field of your product's result that a person would search by.
    nonisolated func matches(_ query: String) -> Bool {
        let words = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return words.isEmpty || title.localizedStandardContains(words)
    }
}

/// What the results list shows for what is typed, worked out from the results and the query each time, so
/// it is never out of date.
nonisolated enum SearchState: Equatable {
    /// Nothing typed, or only spaces: every result is listed.
    case nothingTyped
    /// Something typed that some results match: only those are listed.
    case results
    /// Something typed that no result matches: the list is empty and says so.
    case noMatch
}

extension Sequence where Element == Entry {
    /// The results that match `query`, in the order they are in.
    nonisolated func matching(_ query: String) -> [Entry] {
        filter { $0.matches(query) }
    }

    /// The results at these rows of the list that `query` leaves. A delete while something is typed means the
    /// rows of the filtered list, not of every result.
    nonisolated func shown(at offsets: IndexSet, matching query: String) -> [Entry] {
        let rows = matching(query)
        return offsets.compactMap { rows.indices.contains($0) ? rows[$0] : nil }
    }

    nonisolated func searchState(for query: String) -> SearchState {
        if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .nothingTyped }
        return contains { $0.matches(query) } ? .results : .noMatch
    }
}

/// What an Undo did: the removed result came back under a new id.
struct EntryRestoration: Equatable {
    let old: Entry.ID
    let new: Entry.ID

    /// What a view that held `selection` holds after this Undo.
    func following(_ selection: Entry.ID?) -> Entry.ID? {
        selection == old ? new : selection
    }
}

/// Keeps something beside a result, under the result's id, in a store of its own.
protocol ResultFollower: AnyObject {
    /// The person removed the result. Undo can still bring it back, so keep what belongs to it until the app closes.
    func resultWasRemoved(_ id: Entry.ID)
    /// Undo brought the result back, and it has a new id.
    func resultCameBack(_ restoration: EntryRestoration)
}
