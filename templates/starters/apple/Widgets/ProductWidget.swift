#if MODULE_WIDGETS
import SwiftUI
import WidgetKit

/// A widget that names the product and opens it.
///
/// Give it the one fact worth a glance once the product has one: put the fact in `Entry`, and
/// return a timeline that reloads when the fact changes. A widget can read what the app wrote
/// only through an app group; `modules/widgets/CONTRACT.md` says when to add one.
struct ProductWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "product", provider: Provider()) { _ in
            ProductWidgetView()
                .appTypography()
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName(Product.name)
        // A String, not a text with a value inside it: WidgetKit stops the widget on "Formatted
        // text for `description` is not supported".
        .description(String(localized: "Opens \(Product.name)."))
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

extension ProductWidget {
    struct Entry: TimelineEntry {
        let date: Date
    }

    /// One entry that never expires: the widget has nothing that changes yet.
    struct Provider: TimelineProvider {
        func placeholder(in context: Context) -> Entry { Entry(date: .now) }

        func getSnapshot(in context: Context, completion: @escaping @Sendable (Entry) -> Void) {
            completion(Entry(date: .now))
        }

        func getTimeline(in context: Context, completion: @escaping @Sendable (Timeline<Entry>) -> Void) {
            completion(Timeline(entries: [Entry(date: .now)], policy: .never))
        }
    }
}

struct ProductWidgetView: View {
    var body: some View {
        VStack(alignment: .leading) {
            Image(systemName: "tray")
                .font(.title2)
                .foregroundStyle(.tint)
            Spacer()
            Text(Product.name)
                .font(.headline)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

#Preview(as: .systemSmall) {
    ProductWidget()
} timeline: {
    ProductWidget.Entry(date: .now)
}
#endif
