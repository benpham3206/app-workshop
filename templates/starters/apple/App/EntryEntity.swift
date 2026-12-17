#if MODULE_APP_INTENTS
import AppIntents
import Foundation

/// A saved result, as the system knows it: for Spotlight, Siri, and Shortcuts.
///
/// It keeps the result's own id, so a result found in Spotlight, or one named in a shortcut, is the same result
/// after the app quits and opens again. It holds the title and the date and nothing else, which is what leaves the
/// app when a person turns the switch on. Add the fields of your product's result that a person would search by.
struct EntryEntity: IndexedEntity {
    /// What the system calls one of these, such as in a shortcut's list of types. The build reads this as written,
    /// so it is a literal.
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Result")
    static let defaultQuery = EntryQuery()

    let id: Entry.ID
    let title: String
    let created: Date

    init(_ entry: Entry) {
        id = entry.id
        title = entry.title
        created = entry.created
    }

    /// The title and the date, each as the text itself. A title never goes through the String Catalog, so a result
    /// named like one of the app's own words stays as the person or the task wrote it.
    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: LocalizedStringResource("\(title)"),
            subtitle: LocalizedStringResource("\(created, format: .dateTime.month().day().hour().minute())"))
    }
}

/// How the system finds results: by id, by what a person says or types, and as suggestions.
///
/// The matching is `Entry.matches`, the rule the search field uses. A result that is no longer saved is left
/// out of the answer, as Apple asks (Entity queries, read 2026-12-14).
struct EntryQuery: EntityStringQuery {
    @Dependency var context: IntentContext

    @MainActor
    func entities(for identifiers: [Entry.ID]) async throws -> [EntryEntity] {
        try context.entities(for: identifiers)
    }

    @MainActor
    func entities(matching string: String) async throws -> [EntryEntity] {
        try context.entities(matching: string)
    }

    @MainActor
    func suggestedEntities() async throws -> [EntryEntity] {
        try context.suggested()
    }
}

/// Each throws while the results cannot be read, so a locked device never answers that a result is gone.
extension IntentContext {
    /// The saved results among `ids`. An id with no result is left out.
    func entities(for ids: [Entry.ID]) throws -> [EntryEntity] {
        try readable().entries.filter { ids.contains($0.id) }.map(EntryEntity.init)
    }

    func entities(matching text: String) throws -> [EntryEntity] {
        try readable().entries.matching(text).map(EntryEntity.init)
    }

    /// The newest results, for the system to offer when nothing has been said.
    func suggested() throws -> [EntryEntity] {
        try readable().entries.prefix(10).map(EntryEntity.init)
    }
}
#endif
