import SwiftUI

struct AcknowledgementsEntry: View {
    @State private var showsLicenses = false

    var body: some View {
        if !Product.acknowledgements.isEmpty {
            Section {
                Button("Acknowledgements") { showsLicenses = true }
                    .sheet(isPresented: $showsLicenses) { Acknowledgements() }
            }
        }
    }
}

private struct Acknowledgements: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(Product.acknowledgements, id: \.name) { entry in
                Section {
                    Text(verbatim: entry.license)
                        .textSelection(.enabled)
                } header: {
                    Text(verbatim: entry.name)
                }
            }
            .navigationTitle("Acknowledgements")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .close) { dismiss() }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 320)
        #endif
    }
}
