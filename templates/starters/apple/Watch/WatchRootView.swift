import SwiftUI

/// The watch app: the same task and results as the other platforms, for a glance and one tap.
/// A list pushes a result; the one action sits in the toolbar and in the empty state.
struct WatchRootView: View {
    let task: FirstTask
    @State private var path: [Entry.ID] = []
    @State private var deletedEntry: Entry?
    @State private var undoManager = UndoManager()

    private var isEmpty: Bool { task.entries.isEmpty && !task.isSlow }

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if isEmpty {
                    // The empty state is taller than a 40mm screen, more so at large text sizes,
                    // so it scrolls.
                    ScrollView { EmptyEntries(task: task) }
                } else {
                    results
                }
            }
            .phaseMotion(value: isEmpty)
            .navigationTitle(Product.name)
            .navigationDestination(for: Entry.ID.self) { id in
                if let entry = task.entry(id) {
                    EntryDetail(entry: entry) { delete(entry) }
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
        .sheet(item: $deletedEntry, onDismiss: forgetUndo) { entry in
            undoSheet(for: entry)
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
                    .swipeActions {
                        Button(role: .destructive) {
                            delete(entry)
                        } label: {
                            Label("Delete", systemImage: "trash")
                        }
                    }
            }
        }
        .phaseMotion(value: task.entries)
        .phaseMotion(value: task.isSlow)
        .phaseMotion(value: task.save)
    }

    private func forgetUndo() {
        undoManager.removeAllActions()
    }

    private func delete(_ entry: Entry) {
        guard deletedEntry == nil, task.entry(entry.id) == entry else { return }
        task.remove(entry, undo: undoManager)
        path.removeAll()
        deletedEntry = entry
    }

    // Apple’s Designing for watchOS and Undo and redo (2026-12-16) guide the scrollable action
    // and its label. The sheet gives VoiceOver and large text users time to reach the action.
    private func undoSheet(for entry: Entry) -> some View {
        NavigationStack {
            List {
                Button {
                    undoManager.undo()
                    deletedEntry = nil
                } label: {
                    VStack(alignment: .leading) {
                        Label("Undo", systemImage: "arrow.uturn.backward")
                        EntryRow(entry: entry)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .close) { deletedEntry = nil }
                }
            }
        }
    }
}

#Preview {
    WatchRootView(task: FirstTask())
}
