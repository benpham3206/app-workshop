#if MODULE_WIDGETS
import SwiftUI
import WidgetKit

/// Draws the entry for the family the system asks for. Each family has its own layout, because a result that reads well
/// in a Home Screen square does not fit a Lock Screen line.
///
/// The words are marked private, so a locked device shows a bar where the system hides them, and the person can keep
/// words out of every widget in Settings. Nothing here holds a size: a layout asks the system how much room it has, and
/// the list fits as many rows as that room holds.
struct ProductWidgetView: View {
    let entry: GlanceEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        #if os(iOS)
        case .accessoryCircular:
            AccessoryCircularGlance(entry: entry)
        case .accessoryRectangular:
            AccessoryRectangularGlance(entry: entry)
        case .accessoryInline:
            AccessoryInlineGlance(entry: entry)
        #endif
        case .systemSmall:
            SmallGlance(entry: entry)
        default:
            // The medium, large, and extra large families, and any the system adds, hold a list of what fits.
            ListGlance(entry: entry)
        }
    }
}

/// The one result in full, for the smallest square.
private struct SmallGlance: View {
    let entry: GlanceEntry

    var body: some View {
        if let item = entry.items.first {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Image(systemName: item.isPinned ? "pin.fill" : "tray")
                        .widgetAccentable()
                        .foregroundStyle(.tint)
                        .accessibilityLabel(item.isPinned ? "Pinned" : "Result")
                    Spacer()
                    if entry.total > 1 {
                        Text("\(entry.total) Results")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                ResultTitle(item: item, lines: 3)
                    .font(.headline)
                Text(item.made, style: .relative)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        } else {
            EmptyGlance(showsStart: false)
        }
    }
}

/// As many rows as the room holds, newest or pinned first, and a Start button under them when the family is large enough.
private struct ListGlance: View {
    let entry: GlanceEntry

    var body: some View {
        let items = entry.items
        if items.isEmpty {
            EmptyGlance(showsStart: true)
        } else {
            // The system proposes the room, and the first layout that fits it is drawn, so no size of ours is in here.
            ViewThatFits(in: .vertical) {
                ForEach(Array((1...items.count).reversed()), id: \.self) { rows in
                    Rows(items: Array(items.prefix(rows)), total: entry.total, showsStart: rows > 1)
                }
            }
        }
    }
}

/// A column of results with the Start button at its foot.
private struct Rows: View {
    let items: [GlanceEntry.Item]
    let total: Int
    let showsStart: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(items) { item in
                ResultRow(item: item)
            }
            if total > items.count {
                Text("\(total - items.count) more")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if showsStart {
                StartButton()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct ResultRow: View {
    let item: GlanceEntry.Item

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if item.isPinned {
                Image(systemName: "pin.fill")
                    .font(.caption)
                    .widgetAccentable()
                    .foregroundStyle(.tint)
                    .accessibilityLabel("Pinned")
            }
            ResultTitle(item: item, lines: 1)
                .font(.subheadline.weight(.semibold))
            Spacer(minLength: 4)
            if item.attachments > 0 {
                Label {
                    Text(item.attachments, format: .number)
                } icon: {
                    Image(systemName: "paperclip")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Attachments")
                .accessibilityValue(Text(item.attachments, format: .number))
            }
            Text(item.made, style: .relative)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: 90, alignment: .trailing)
        }
    }
}

/// The result's words, which the system hides on a locked device. With words off the file holds none, and this says only
/// that there is a result.
private struct ResultTitle: View {
    let item: GlanceEntry.Item
    let lines: Int

    var body: some View {
        if let title = item.title {
            Text(title)
                .privacySensitive()
                .lineLimit(lines)
        } else {
            Text("Result")
                .lineLimit(1)
        }
    }
}

private struct StartButton: View {
    var body: some View {
        Button(intent: StartFromWidgetIntent()) {
            Label("Start", systemImage: "play.fill")
                .font(.footnote.weight(.semibold))
        }
        .buttonStyle(.plain)
        .foregroundStyle(.tint)
        .widgetAccentable()
    }
}

/// What a widget says before the app has saved a result.
private struct EmptyGlance: View {
    let showsStart: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: "tray")
                .font(.title2)
                .widgetAccentable()
                .foregroundStyle(.tint)
                .accessibilityHidden(true)
            Spacer(minLength: 0)
            Text("No Results Yet")
                .font(.headline)
            if showsStart {
                Text("Start the first task to see its result here.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                StartButton()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

#if os(iOS)
/// The count of results in a ring, for the Lock Screen's round slot. Only the count: the slot is too small for words.
private struct AccessoryCircularGlance: View {
    let entry: GlanceEntry

    var body: some View {
        ZStack {
            AccessoryWidgetBackground()
            VStack(spacing: 0) {
                Image(systemName: "tray")
                    .widgetAccentable()
                Text(entry.total, format: .number)
                    .font(.headline)
                    .minimumScaleFactor(0.6)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(entry.total) Results")
    }
}

/// The newest result and when it was made, for the Lock Screen's wide slot.
private struct AccessoryRectangularGlance: View {
    let entry: GlanceEntry

    var body: some View {
        if let item = entry.items.first {
            VStack(alignment: .leading, spacing: 2) {
                ResultTitle(item: item, lines: 2)
                    .font(.headline)
                    .widgetAccentable()
                Text(item.made, style: .relative)
                    .font(.caption)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            Text("No Results Yet")
                .font(.headline)
                .widgetAccentable()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// One line above the clock: the newest result, or the count when words are off or there is none.
private struct AccessoryInlineGlance: View {
    let entry: GlanceEntry

    var body: some View {
        if let title = entry.items.first?.title {
            Text(title)
                .privacySensitive()
        } else {
            Text("\(entry.total) Results")
        }
    }
}
#endif

extension GlanceSnapshot {
    /// Results for the placeholder and the previews. The system hides the words of a placeholder, so only their length
    /// matters there.
    static let sample = GlanceSnapshot(
        items: [
            Item(id: UUID(), title: "Morning notes", made: .now.addingTimeInterval(-600), isPinned: true, attachments: 2),
            Item(id: UUID(), title: "Plan for the week", made: .now.addingTimeInterval(-7_200), isPinned: false, attachments: 0),
            Item(id: UUID(), title: "Ideas to try", made: .now.addingTimeInterval(-86_400), isPinned: false, attachments: 1),
            Item(id: UUID(), title: "Packing list", made: .now.addingTimeInterval(-172_800), isPinned: false, attachments: 0),
            Item(id: UUID(), title: "Reading list", made: .now.addingTimeInterval(-259_200), isPinned: false, attachments: 0),
            Item(id: UUID(), title: "Birthday gifts", made: .now.addingTimeInterval(-345_600), isPinned: false, attachments: 0),
        ],
        total: 12, showsWords: true)

    /// The same results with no words, as the file holds them when the person turns words off.
    static var sampleWithoutWords: GlanceSnapshot {
        var snapshot = sample
        snapshot.showsWords = false
        snapshot.items = snapshot.items.map { item in
            var item = item
            item.title = nil
            return item
        }
        return snapshot
    }
}

extension GlanceEntry {
    fileprivate static let sample = GlanceEntry(date: .now, snapshot: .sample)
    fileprivate static let withoutWords = GlanceEntry(date: .now, snapshot: .sampleWithoutWords)
    fileprivate static let empty = GlanceEntry(date: .now, snapshot: nil)
}

#Preview("Small", as: .systemSmall) {
    ProductWidget()
} timeline: {
    GlanceEntry.sample
    GlanceEntry.withoutWords
    GlanceEntry.empty
}

#Preview("Medium", as: .systemMedium) {
    ProductWidget()
} timeline: {
    GlanceEntry.sample
    GlanceEntry.withoutWords
    GlanceEntry.empty
}

#Preview("Large", as: .systemLarge) {
    ProductWidget()
} timeline: {
    GlanceEntry.sample
    GlanceEntry.empty
}

#Preview("Extra large", as: .systemExtraLarge) {
    ProductWidget()
} timeline: {
    GlanceEntry.sample
    GlanceEntry.empty
}

#if os(iOS)
#Preview("Lock Screen circular", as: .accessoryCircular) {
    ProductWidget()
} timeline: {
    GlanceEntry.sample
}

#Preview("Lock Screen rectangular", as: .accessoryRectangular) {
    ProductWidget()
} timeline: {
    GlanceEntry.sample
    GlanceEntry.withoutWords
    GlanceEntry.empty
}

#Preview("Lock Screen inline", as: .accessoryInline) {
    ProductWidget()
} timeline: {
    GlanceEntry.sample
    GlanceEntry.withoutWords
}
#endif
#endif
