import SwiftUI

/// Feed puts the saved results first. Canvas puts the next action first.
struct ThemeCollection<Status: View>: View {
    let entries: [Entry]
    let canStart: Bool
    let select: (Entry) -> Void
    let delete: (Entry) -> Void
    @ViewBuilder let status: () -> Status
    let start: () -> Void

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
                ForEach(entries) { entry in
                    Button {
                        select(entry)
                    } label: {
                        EntryRow(entry: entry)
                            .frame(maxWidth: .infinity, minHeight: Theme.target, alignment: .leading)
                            .padding(.horizontal, Theme.spacing)
                            .contentShape(Rectangle())
                    }
                    .themePlainButton()
                    .background(ThemeColor.surface, in: Theme.shape)
                    .overlay(alignment: .bottom) { Divider().overlay(ThemeColor.line) }
                    #if MODULE_PINS
                    .pinnable(entry) { delete(entry) }
                    #else
                    .contextMenu {
                        Button("Delete", role: .destructive) { delete(entry) }
                    }
                    #endif
                }
            }
            .padding(Theme.inset)
        }
        .foregroundStyle(ThemeColor.text)
        .background(ThemeColor.page)
    }
}

struct ThemeSettings: View {
    var body: some View {
        Form {
            if Product.themeButton != .native {
                Text("Settings")
                    .themeFont(.largeTitle, weight: .bold)
                    .foregroundStyle(ThemeColor.text)
                    .accessibilityAddTraits(.isHeader)
                    .listRowBackground(ThemeColor.page.resolve(in: environment))
            }
            AppSettings()
        }
        .formStyle(.grouped)
        .scrollContentBackground(Product.themeButton == .native ? .automatic : .hidden)
        .background {
            if Product.themeButton != .native { Rectangle().fill(ThemeColor.page) }
        }
    }

    @Environment(\.self) private var environment
}
