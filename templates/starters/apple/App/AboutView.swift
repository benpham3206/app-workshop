#if !os(macOS)
import SwiftUI

/// What the gear in the toolbar opens: every setting, then the app's version and the pages its
/// site publishes (privacy, support, and terms). On Mac the Settings window, the standard About
/// panel, and the Help menu do these jobs; see `AppMain.swift`.
struct AboutView: View {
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
            .navigationTitle("Settings")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

#Preview {
    AboutView()
}
#endif
