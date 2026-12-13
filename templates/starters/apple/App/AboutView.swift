#if !os(macOS)
import SwiftUI

/// The app's version, its sensor switches when it reads any, and the pages its site publishes:
/// privacy, support, and terms. On Mac the standard About panel, the Settings window, and the
/// Help menu do these jobs; see `AppMain.swift`.
struct AboutView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                LabeledContent("Version", value: Product.version)
                #if SENSORS
                SensorsSection()
                #endif
                Section {
                    ForEach(Product.links) { link in
                        if let url = link.url {
                            Link(destination: url) {
                                Label(link.title, systemImage: link.symbol)
                            }
                        }
                    }
                }
            }
            .navigationTitle(Product.name)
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
