import SwiftUI

// The pieces every platform shows the same way. Each root view (App/RootView.swift,
// Watch/WatchRootView.swift) places them in that platform's own navigation.
//
// They use system controls, text styles, and symbols only, so Dynamic Type, Dark Mode,
// increased contrast, right-to-left layout, and VoiceOver work without code here.

/// One row of the results list.
struct EntryRow: View {
    let entry: Entry

    var body: some View {
        VStack(alignment: .leading) {
            Text(entry.title)
                .font(.headline)
            Text(entry.created, format: .dateTime.hour().minute().second())
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }
}

/// The row that holds a result's place while the task runs. The result arrives where this row was.
/// The person can stop the work from the same row.
struct WorkingRow: View {
    let stop: () -> Void

    var body: some View {
        LabeledContent {
            // Borderless, so a tap stops the work instead of selecting the row.
            Button("Stop", action: stop)
                .buttonStyle(.borderless)
        } label: {
            Label {
                Text("Working")
            } icon: {
                ProgressView()
            }
            .foregroundStyle(.secondary)
        }
    }
}

/// What the list shows before the first result: what is missing and the one action that fixes it.
struct EmptyEntries: View {
    let task: FirstTask

    var body: some View {
        ContentUnavailableView {
            Label("No Results Yet", systemImage: "tray")
        } description: {
            Text("Start the first task to see its result here.")
        } actions: {
            Button("Start") { task.start() }
                .buttonStyle(.borderedProminent)
        }
    }
}

/// One result, in full.
struct EntryDetail: View {
    let entry: Entry
    let delete: () -> Void

    var body: some View {
        Form {
            LabeledContent("Result", value: entry.title)
            LabeledContent("Created") {
                Text(entry.created, format: .dateTime)
            }
        }
        .formStyle(.grouped)
        .navigationTitle(entry.title)
        .toolbar {
            // A toolbar item has a title and a symbol. iPhone Duo shows the symbol when bars
            // stand on the side and the title in the overflow menu.
            ToolbarItem(placement: .destructiveAction) {
                Button(role: .destructive, action: delete) {
                    Label("Delete", systemImage: "trash")
                }
            }
        }
    }
}

extension View {
    /// Shows a failed task's message with a way to try again. Closing it returns the task to idle.
    func failureAlert(for task: FirstTask) -> some View {
        alert("That Did Not Work", isPresented: Binding(
            get: { if case .failed = task.phase { true } else { false } },
            set: { if !$0 { task.dismissFailure() } }
        )) {
            Button("Try Again") { task.start() }
            Button("Cancel", role: .cancel) {}
        } message: {
            if case .failed(let message) = task.phase { Text(message) }
        }
    }
}
