#if MODULE_WIDGETS
import AppIntents
import SwiftUI
import WidgetKit

/// The widget that shows the person's newest results and the ones they pinned, in every size the system offers.
///
/// It draws only from the snapshot the app writes (`Shared/GlanceSnapshot.swift`) and never reads the app's own files. It
/// reloads when the app says the snapshot changed, and at no other time, so it spends none of the system's budget on a
/// refresh that would show the same thing. A tap opens the app. Which result it shows first is the person's choice in the
/// widget's settings.
struct ProductWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: GlanceFile.kind, intent: ShowResultIntent.self, provider: Provider()) { entry in
            ProductWidgetView(entry: entry)
                .appTypography()
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName(Product.name)
        // A String, not a text with a value inside it: WidgetKit stops the widget on "Formatted
        // text for `description` is not supported".
        .description(String(localized: "Shows your newest results and the ones you pinned."))
        .supportedFamilies(Self.families)
    }

    /// Every family the platform has, so a person can put the widget wherever it fits. The Mac has no Lock Screen families,
    /// and the Watch has only the accessory ones.
    static var families: [WidgetFamily] {
        #if os(iOS)
        var all: [WidgetFamily] = [
            .systemSmall, .systemMedium, .systemLarge, .systemExtraLarge, .accessoryCircular, .accessoryRectangular,
            .accessoryInline,
        ]
        if #available(iOS 27, *) { all.append(.systemExtraLargePortrait) }
        return all
        #elseif os(macOS)
        var all: [WidgetFamily] = [.systemSmall, .systemMedium, .systemLarge, .systemExtraLarge]
        if #available(macOS 27, *) { all.append(.systemExtraLargePortrait) }
        return all
        #else
        return [.accessoryCircular, .accessoryRectangular, .accessoryInline, .accessoryCorner]
        #endif
    }
}

/// What a widget draws at one moment.
struct GlanceEntry: TimelineEntry {
    let date: Date
    /// Nil until the app has saved a result, and when the file cannot be read.
    let snapshot: GlanceSnapshot?
    /// The result the person chose in the widget's settings.
    var chosen: Item.ID?
    var relevance: TimelineEntryRelevance?

    typealias Item = GlanceSnapshot.Item

    var items: [Item] { snapshot?.items(chosen: chosen) ?? [] }
    var total: Int { snapshot?.total ?? 0 }
}

/// Reads the snapshot and never anything else. The timeline has one entry and never expires: the app reloads it.
struct Provider: AppIntentTimelineProvider {
    /// How long a new result keeps the widget in front in the Smart Stack. An hour, because a result a person just made
    /// is the one they come back to, and an older one is not worth a place in the stack.
    static let fresh = Duration.seconds(60 * 60)

    func placeholder(in context: Context) -> GlanceEntry {
        GlanceEntry(date: .now, snapshot: .sample, chosen: nil)
    }

    func snapshot(for configuration: ShowResultIntent, in context: Context) async -> GlanceEntry {
        context.isPreview ? placeholder(in: context) : entry(for: configuration)
    }

    func timeline(for configuration: ShowResultIntent, in context: Context) async -> Timeline<GlanceEntry> {
        Timeline(entries: [entry(for: configuration)], policy: .never)
    }

    private func entry(for configuration: ShowResultIntent, now: Date = .now) -> GlanceEntry {
        let snapshot = GlanceFile.read()
        var entry = GlanceEntry(date: now, snapshot: snapshot, chosen: configuration.result?.id)
        // The Smart Stack puts a widget forward by this score. A new result scores above zero for as long as it is fresh.
        if let made = entry.items.first?.made, now.timeIntervalSince(made) < Self.fresh.seconds {
            entry.relevance = TimelineEntryRelevance(score: 10, duration: Self.fresh.seconds - now.timeIntervalSince(made))
        }
        return entry
    }
}

/// The widget's one setting: which result comes first. Left empty, it is the newest.
struct ShowResultIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Result"
    static let description = IntentDescription("Shows one of your results first, or the newest.")

    @Parameter(title: "Result")
    var result: ResultChoice?
}

/// A result a person can pick in the widget's settings, read from the snapshot. With words off it has no title, so the
/// list names each result by its date.
struct ResultChoice: AppEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Result")
    static let defaultQuery = ResultChoiceQuery()

    let id: UUID
    let title: String?
    let made: Date

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: LocalizedStringResource("\(title ?? made.formatted(date: .abbreviated, time: .shortened))"))
    }
}

struct ResultChoiceQuery: EntityQuery {
    func entities(for identifiers: [UUID]) async throws -> [ResultChoice] {
        choices().filter { identifiers.contains($0.id) }
    }

    func suggestedEntities() async throws -> [ResultChoice] {
        choices()
    }

    private func choices() -> [ResultChoice] {
        (GlanceFile.read()?.items ?? []).map { ResultChoice(id: $0.id, title: $0.title, made: $0.made) }
    }
}

extension Duration {
    fileprivate var seconds: Double {
        Double(components.seconds) + Double(components.attoseconds) / 1e18
    }
}
#endif
