import SwiftUI

/// Feed puts the saved results first. Canvas puts the next action first.
struct ThemeCollection<Status: View>: View {
    let entries: [Entry]
    let canStart: Bool
    let select: (Entry) -> Void
    let delete: (Entry) -> Void
    @ViewBuilder let status: () -> Status
    let start: () -> Void
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Theme.spacing) {
                Text(Product.name)
                    .themeFont(.largeTitle, weight: .bold)
                    .accessibilityAddTraits(.isHeader)
                if Product.themeLayout == .canvas {
                    Button("Start", action: start)
                        .themePrimaryButton()
                        .disabled(!canStart)
                }
                status()
                switch Product.themeRows {
                case .tile:
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 136), spacing: Theme.spacing)], spacing: Theme.spacing * 2) {
                        rows
                    }
                case .ruled, .ledger:
                    // The lines say where a row ends, so no gap does.
                    LazyVStack(alignment: .leading, spacing: 0) { rows }
                case .card:
                    rows
                }
            }
            .padding(Theme.inset)
        }
        .foregroundStyle(ThemeColor.text)
        .background(ThemeColor.page)
    }
    private var rows: some View {
        ForEach(entries) { entry in
            Button {
                select(entry)
            } label: {
                row(entry)
                    .contentShape(Rectangle())
            }
            .themePlainButton()
            .accessibilityAction(named: Text("Delete")) { delete(entry) }
            #if MODULE_PINS
            .pinnable(entry) { delete(entry) }
            #else
            .contextMenu {
                Button("Delete", role: .destructive) { delete(entry) }
            }
            #endif
        }
    }

    @ViewBuilder
    private func row(_ entry: Entry) -> some View {
        let content = EntryRow(entry: entry, themedSurface: true)
            .frame(maxWidth: .infinity, minHeight: Theme.target, alignment: .leading)
        switch Product.themeRows {
        case .card:
            content
                .padding(.horizontal, Theme.inset)
                .padding(.vertical, Theme.spacing / 2)
                .background(ThemeColor.surface, in: Theme.shape)
                .overlay { Theme.shape.strokeBorder(ThemeColor.line, lineWidth: contrast == .increased ? 1 : 0) }
        case .ruled, .ledger:
            content
                .padding(.vertical, Theme.spacing / 2)
                .overlay(alignment: .top) { ThemeRule(heavy: Product.themeRows == .ledger && entry.id == entries.first?.id) }
                .overlay(alignment: .bottom) { ThemeRule() }
        case .tile:
            VStack(alignment: .leading, spacing: Theme.spacing / 2) {
                ThemeRule(heavy: true)
                content
            }
        }
    }
}

struct ThemeSettings: View {
    var body: some View {
        Form { AppSettings() }
            .formStyle(.grouped)
            .themeForm()
    }
}

extension View {
    /// A settings form in the product's colors. The controls and the groups stay the system's, so a person finds each
    /// setting where every other app keeps it.
    func themeForm() -> some View { modifier(ThemeForm()) }
}

private struct ThemeForm: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        if Product.themeColors == nil || Product.themeButton == .native {
            content
        } else {
            content
                .scrollContentBackground(.hidden)
                .background(ThemeColor.page)
                .foregroundStyle(ThemeColor.text)
        }
    }
}
