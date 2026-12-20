import SwiftUI

/// How an action ended, which `ActionButton` shows where the person pressed.
enum ActionEnd: Equatable {
    case done
    /// The person stopped it, as by closing a sign-in. The button goes back to rest with no checkmark and no haptic.
    case cancelled
    /// The sentence that says why, in the person's language, and what to do next when there is something to do.
    case failed(String)
}

/// A button for work that takes a moment, such as asking the system for something.
///
/// Every action shows three things in the button's own row, so a list below the fold is never the only sign: that it
/// started (the press), that it is running (a spinner, after a short grace so instant work does not flash one), and how it
/// ended (a checkmark and a word, or the reason it failed under the title). The end plays the success or failure haptic and
/// is read out to VoiceOver. `make check` reports a plain `Button` whose action starts a `Task` (rule action-unseen).
struct ActionButton: View {
    private enum Phase: Equatable {
        case idle, starting, running, done
        case failed(String)
    }

    private static let grace = Duration.milliseconds(150)
    private static let endShows = Duration.seconds(3)

    private let title: LocalizedStringKey
    private let role: ButtonRole?
    private let ended: LocalizedStringResource
    private let action: () async -> ActionEnd
    @State private var phase = Phase.idle
    @State private var runs = 0

    /// `ended` is the word beside the checkmark, such as "Started" or "Saved". `action` does the work and says how it ended.
    init(
        _ title: LocalizedStringKey, role: ButtonRole? = nil, ended: LocalizedStringResource = "Done",
        action: @escaping () async -> ActionEnd
    ) {
        self.title = title
        self.role = role
        self.ended = ended
        self.action = action
    }

    var body: some View {
        Button(role: role, action: start) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: Theme.gap(2)) {
                    Text(title)
                    Group {
                        if case .failed(let reason) = phase {
                            Text(reason)
                                .themeFont(.footnote)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .phaseMotion(value: phase)
                }
                Spacer(minLength: 8)
                Group {
                    switch phase {
                    case .idle, .starting:
                        EmptyView()
                    case .running:
                        #if os(watchOS)
                        // A spinner keeps people looking at their wrist. The end comes with a haptic.
                        Image(systemName: "hourglass")
                            .accessibilityLabel("Working")
                        #else
                        ThemeLoading()
                        #endif
                    case .done:
                        Label {
                            Text(ended)
                        } icon: {
                            Image(systemName: "checkmark.circle.fill")
                        }
                        .themeFont(.subheadline, weight: .medium)
                        .foregroundStyle(.tint)
                    case .failed:
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                    }
                }
                .phaseMotion(value: phase)
            }
            .contentShape(.rect)
        }
        .disabled(phase == .starting || phase == .running)
        .modifier(ActionFeel(phase: phase))
    }

    private func start() {
        runs += 1
        let run = runs
        phase = .starting
        Task {
            let wait = Task {
                try? await Task.sleep(for: Self.grace)
                if !Task.isCancelled, phase == .starting { phase = .running }
            }
            let end = await action()
            wait.cancel()
            guard run == runs else { return }
            switch end {
            case .done:
                phase = .done
                AccessibilityNotification.Announcement(String(localized: ended)).post()
                try? await Task.sleep(for: Self.endShows)
                if run == runs, phase == .done { phase = .idle }
            case .cancelled:
                phase = .idle
            case .failed(let reason):
                phase = .failed(reason)
                AccessibilityNotification.Announcement(reason).post()
            }
        }
    }

    /// The end of the action, felt as well as seen.
    private struct ActionFeel: ViewModifier {
        let phase: Phase

        func body(content: Content) -> some View {
            #if MODULE_HAPTICS
            content
                .haptic(.succeeded, trigger: phase, condition: Self.succeeded)
                .haptic(.failed, trigger: phase, condition: Self.failed)
            #else
            content
                .sensoryFeedback(.success, trigger: phase, condition: Self.succeeded)
                .sensoryFeedback(.error, trigger: phase, condition: Self.failed)
            #endif
        }

        private static func succeeded(_ old: Phase, _ new: Phase) -> Bool { new == .done }
        private static func failed(_ old: Phase, _ new: Phase) -> Bool {
            if case .failed = new { return true }
            return false
        }
    }
}
