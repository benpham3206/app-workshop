import SwiftUI

/// The watch app: the same task and results as the other platforms, for a glance and one tap.
/// A list pushes a result; the one action sits in the toolbar and in the empty state.
struct WatchRootView: View {
    let task: FirstTask

    private var isEmpty: Bool { task.entries.isEmpty && !task.isSlow }

    var body: some View {
        NavigationStack {
            Group {
                if isEmpty {
                    // The empty state is taller than a 40mm screen, more so at large text sizes,
                    // so it scrolls.
                    ScrollView { EmptyEntries(task: task) }
                } else {
                    results
                }
            }
            .navigationTitle(Product.name)
            .navigationDestination(for: Entry.ID.self) { id in
                if let entry = task.entry(id) {
                    EntryDetail(entry: entry) { task.remove(entry) } more: {}
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        task.start()
                    } label: {
                        Label("Start", systemImage: "plus")
                    }
                    .disabled(!task.canStart)
                }
                #if SENSORS
                ToolbarItem(placement: .bottomBar) {
                    NavigationLink {
                        Form { SensorsSection() }
                    } label: {
                        Label("Sensors", systemImage: "sensor")
                    }
                }
                #endif
            }
            .failureAlert(for: task)
            .resultFeedback(for: task)
        }
    }
}

extension WatchRootView {
    private var results: some View {
        List {
            if task.save == .owed { UnsavedRow(task: task) }
            if task.isSlow { WorkingRow(stop: task.cancel) }
            ForEach(task.entries) { entry in
                NavigationLink(value: entry.id) { EntryRow(entry: entry) }
            }
            .onDelete { offsets in
                for entry in offsets.map({ task.entries[$0] }) { task.remove(entry) }
            }
        }
    }
}

#Preview {
    WatchRootView(task: FirstTask())
}
