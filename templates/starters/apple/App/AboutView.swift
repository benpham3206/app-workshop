#if !os(macOS)
import SwiftUI

/// What the settings button in the toolbar opens: every setting, then the app's version and the pages its
/// site publishes (privacy, support, and terms). On Mac the Settings window, the standard About
/// panel, and the Help menu do these jobs; see `AppMain.swift`.
struct AboutView: View {
    /// "Settings" when the side menu opens it, and the toolbar button's own name when that button does.
    var title = Product.settingsEntry.title
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                AppSettings()
                Section {
                    LabeledContent("Version", value: Product.version)
                    ForEach(Product.links) { link in
                        if let url = link.url {
                            Link(destination: url) {
                                Label(link.title, systemImage: link.symbol)
                            }
                        }
                    }
                }
            }
            .themeForm()
            .navigationTitle(Text(title))
            // A large title would take a third of the half-height sheet.
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // Settings changes apply as they are made, so the sheet has nothing to confirm. Apple's Toolbars page (read
                // 2026-12-14) says "Use the standard Back and Close buttons" and "Prefer the standard symbols for each".
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .close) { dismiss() }
                }
            }
        }
    }
}

#Preview {
    AboutView()
}
#endif
