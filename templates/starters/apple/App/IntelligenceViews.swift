#if MODULE_INTELLIGENCE
import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

// The suggestion's screens. `Intelligence` (Shared/Intelligence.swift) holds the state. These say what it is doing.
//
// Apple's Generative AI page, read 2026-12-15, asks for four things this file does: "Clearly identify when and where
// you use AI", "Give them the ability to dismiss new content they don't want", "Make it easy for people to refine or
// revert generated results", and "Ensure a great experience even when generative features aren't available". The sheet
// says the device wrote the words, it holds Stop and Cancel, the person can change the words before they use them, Undo
// takes a title back, and a device that cannot write suggestions shows no action at all.

extension View {
    /// Adds "Suggest Title" to one result's window. The title changes only when the person taps Use Title in the sheet,
    /// and Undo changes it back.
    func suggestsTitle(of entry: Entry, in task: FirstTask, using intelligence: Intelligence) -> some View {
        modifier(TitleSuggester(entry: entry, task: task, intelligence: intelligence))
    }

    /// The sheet that shows a suggestion, for the window that asked. It closes itself when the suggestion ends.
    func suggestions(from intelligence: Intelligence, task: FirstTask) -> some View {
        modifier(SuggestionPresenter(intelligence: intelligence, task: task))
    }
}

/// "Suggest Title", in the result's toolbar.
private struct TitleSuggester: ViewModifier {
    let entry: Entry
    let task: FirstTask
    let intelligence: Intelligence
    @Environment(\.undoManager) private var undoManager

    func body(content: Content) -> some View {
        content.toolbar {
            if intelligence.offers {
                ToolbarItem(placement: .primaryAction) {
                    Button(action: suggest) {
                        Label("Suggest Title", systemImage: "pencil.line")
                    }
                    .disabled(task.stored != .readable)
                }
            }
        }
    }

    private func suggest() {
        let (id, undo) = (entry.id, undoManager)
        intelligence.suggestTitle(for: entry.title) { title in
            // An ordinary change: Undo puts the old title back, and Redo takes the new one again.
            task.rename(id, to: title, undo: undo)
            undo?.setActionName(String(localized: "Use Suggested Title"))
        }
    }
}

/// "Summarize", in the list's toolbar. Put it in the same toolbar as the list's other actions.
struct SummaryAction: ToolbarContent {
    let task: FirstTask
    let intelligence: Intelligence

    var body: some ToolbarContent {
        if intelligence.offers && task.entries.count > 1 {
            ToolbarItem(placement: .automatic) {
                Button {
                    intelligence.summarize(task.entries.map(\.title))
                } label: {
                    Label("Summarize", systemImage: "list.bullet.rectangle")
                }
            }
        }
    }
}

private struct SuggestionPresenter: ViewModifier {
    let intelligence: Intelligence
    let task: FirstTask
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .sheet(
                isPresented: Binding(
                    get: { intelligence.phase != .idle },
                    set: { if !$0 { intelligence.leave() } })
            ) {
                SuggestionSheet(intelligence: intelligence)
            }
            // The person may have turned Apple Intelligence on in Settings, or the model may have finished downloading.
            .onChange(of: scenePhase, initial: true) { _, phase in
                if phase == .active { intelligence.refresh() }
            }
            // Erase Everything while a suggestion is open: nothing it was written from is left to change.
            .onChange(of: task.entries.isEmpty) { _, empty in
                if empty { intelligence.leave() }
            }
    }
}

/// A title or a summary, as the device writes it, and what the person can do with it.
struct SuggestionSheet: View {
    let intelligence: Intelligence

    var body: some View {
        @Bindable var intelligence = intelligence
        NavigationStack {
            content($intelligence.draft)
                .navigationTitle(intelligence.kind == .summary ? "Summary" : "Suggested Title")
                #if !os(macOS)
            .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar { actions }
        }
        #if !os(macOS)
        .presentationDetents([.medium, .large])
        #else
        .frame(minWidth: 380, minHeight: 280)
        #endif
        .onChange(of: intelligence.phase) { _, phase in
            // The words arrive silently. VoiceOver is told once, when they are all there.
            if phase == .written { AccessibilityNotification.Announcement(String(localized: "Suggestion ready")).post() }
        }
    }

    /// Every phase is named, so a new one in the chart stops the build until it has an answer here.
    @ViewBuilder
    private func content(_ draft: Binding<String>) -> some View {
        switch intelligence.phase {
        case .idle:
            // The sheet is closing.
            Color.clear
        case .writing, .written:
            if intelligence.kind == .summary {
                SummaryText(intelligence: intelligence)
            } else {
                TitleField(intelligence: intelligence, draft: draft)
            }
        case .blocked:
            if let reason = intelligence.reason {
                ReasonView(reason: reason, intelligence: intelligence)
            }
        }
    }

    @ToolbarContentBuilder
    private var actions: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) { closeButton }
        ToolbarItem(placement: .confirmationAction) { confirmation }
    }

    /// Stop while the device writes, then Use Title for a title, or Share for a summary. A message has none.
    @ViewBuilder
    private var confirmation: some View {
        switch intelligence.phase {
        case .idle, .blocked:
            EmptyView()
        case .writing:
            Button("Stop", action: intelligence.stop)
        case .written:
            if intelligence.kind == .summary {
                ShareLink(item: intelligence.written)
            } else {
                Button("Use Title", action: intelligence.take)
                    .disabled(intelligence.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    /// A suggestion that changes something is closed with Cancel. One that only shows words is closed with Close.
    @ViewBuilder
    private var closeButton: some View {
        if intelligence.kind == .title {
            Button("Cancel", role: .cancel, action: intelligence.leave)
        } else {
            Button(role: .close, action: intelligence.leave)
        }
    }
}

/// The title as it is written, then as a field the person can change.
private struct TitleField: View {
    let intelligence: Intelligence
    @Binding var draft: String

    var body: some View {
        Form {
            Section {
                if intelligence.phase == .writing {
                    // A message that says what is happening, not "Working": the device is writing a title for this result.
                    if intelligence.written.isEmpty {
                        Label {
                            Text("Writing a title for this result")
                        } icon: {
                            ProgressView()
                        }
                        .foregroundStyle(.secondary)
                    } else {
                        Text(intelligence.written)
                    }
                } else {
                    TextField("Title", text: $draft)
                        .onSubmit(intelligence.take)
                }
            } footer: {
                DeviceNote(text: "Written by your device. It can be wrong. Nothing changes until you tap Use Title.")
            }
        }
        .formStyle(.grouped)
    }
}

/// A summary, as it is written. The person can read it, select it, and share it. It changes no result.
private struct SummaryText: View {
    let intelligence: Intelligence

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.gap(16)) {
                if intelligence.written.isEmpty {
                    Label {
                        Text("Summarizing your results")
                    } icon: {
                        ProgressView()
                    }
                    .foregroundStyle(.secondary)
                } else {
                    Text(intelligence.written)
                        .textSelection(.enabled)
                }
                if intelligence.omitted > 0 {
                    Text("This reads your newest results. Older ones were left out to fit.")
                        .themeFont(.subheadline)
                        .foregroundStyle(.secondary)
                }
                DeviceNote(text: "Written by your device. It can be wrong. Your results have not changed.")
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Says that the device wrote the words. Apple's Generative AI page asks apps to "clearly identify when and where you
/// use AI".
private struct DeviceNote: View {
    let text: LocalizedStringKey

    var body: some View {
        Text(text)
            .themeFont(.footnote)
            .foregroundStyle(.secondary)
    }
}

/// Why there is no suggestion, in the system's own message view, with the one action that helps.
private struct ReasonView: View {
    let reason: IntelligenceReason
    let intelligence: Intelligence
    @Environment(\.openURL) private var openURL

    var body: some View {
        ContentUnavailableView {
            Label {
                Text(reason.title)
            } icon: {
                Image(systemName: reason.symbol)
            }
        } description: {
            Text(reason.explanation)
        } actions: {
            if let title = reason.help.title {
                Button(action: help) { Text(title) }
            }
        }
    }

    private func help() {
        switch reason.help {
        case .openSettings:
            SystemSettings.open(using: openURL)
        case .askAgain:
            askAgain()
        case .nothing:
            break
        }
    }

    /// Asks again for the same thing. The model may be ready now.
    private func askAgain() {
        intelligence.askAgain()
    }
}

/// Opens the system's Settings, where Apple Intelligence is turned on.
enum SystemSettings {
    /// Apple's documented way to open Settings from an app: on iPhone and iPad the app's own page in Settings, on Mac
    /// the System Settings app. Neither opens the Apple Intelligence page itself, which has no documented address, so
    /// the explanation names where to look.
    static func open(using openURL: OpenURLAction) {
        #if os(macOS)
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.systempreferences") {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
        #else
        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
        #endif
    }
}
#endif
