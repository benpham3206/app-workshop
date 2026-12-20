#if MODULE_FIRST_RUN
// The SDK's age request action is not marked Sendable yet, so the compiler needs this to let a view call it.
@preconcurrency import DeclaredAgeRange
import SwiftUI
import os

/// Asks Apple for the person's age range. The system shows its own sheet; the person, or a parent in
/// their family group, decides what to share. No date of birth reaches the app.
///
/// Requesting people share their age range with your app, read 2026-12-14:
/// https://developer.apple.com/documentation/declaredagerange/requesting-people-share-their-age-range-with-your-app
struct FirstRunAgeButton: View {
    private let title: LocalizedStringKey
    private let gates: [Int]
    private let requested: () -> Void
    private let received: (FirstRunAnswer) -> Void
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.requestAgeRange) private var requestAgeRange
    @State private var isAsking = false
    /// Which press is waiting, so an answer that comes after the person went on without one changes nothing.
    @State private var asking = 0
    @State private var waitedLong = false

    /// How long a request may wait before the person is offered a way on. The system's sheet waits for the person, or a
    /// parent, as long as they take, so the request itself is never cut off. But a request the system turns away can also
    /// never answer: on 2026-12-20 a Mac build without the entitlement waited with no error and no sheet (macOS 27.4), and
    /// the question has no Skip.
    private static let patience: Duration = .seconds(5)

    private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "app", category: "first-run")

    init(_ title: LocalizedStringKey, gates: [Int], requested: @escaping () -> Void, received: @escaping (FirstRunAnswer) -> Void) {
        self.title = title
        self.gates = gates
        self.requested = requested
        self.received = received
    }

    var body: some View {
        // On Mac the buttons stand in a row, the way out to the left of the main one. Elsewhere they stack.
        #if os(macOS)
        HStack(spacing: Theme.gap(8)) {
            if waitedLong { continueButton }
            shareButton
        }
        .phaseMotion(value: waitedLong)
        #else
        VStack(spacing: Theme.gap(8)) {
            shareButton
            if waitedLong {
                continueButton.frame(minHeight: Theme.target)
            }
        }
        .phaseMotion(value: waitedLong)
        #endif
    }

    private var continueButton: some View {
        Button("Continue Without Sharing") { finish(with: .ageNotShared) }
            .themeRowButton()
    }

    private var shareButton: some View {
        Button {
            isAsking = true
            waitedLong = false
            asking += 1
            let this = asking
            // The wait counts from the press. The request can hold the main thread for seconds before it waits (8 s on a
            // Mac without the entitlement, 2026-12-20), so a timer that started after it showed the way on at 13 s.
            let pressed = ContinuousClock.now
            Task {
                try? await Task.sleep(until: pressed + Self.patience, clock: .continuous)
                if asking == this, isAsking { waitedLong = true }
            }
            requested()
            Task {
                let shared = await answer()
                guard asking == this, isAsking else { return }
                finish(with: shared)
            }
        } label: {
            Group {
                if contrast == .increased {
                    Text(title).foregroundStyle(.background)
                } else {
                    Text(title).readableOnAccent()
                }
            }
            .fillsActionBar()
        }
        .keyboardShortcut(.defaultAction)
        .disabled(isAsking)
    }

    private func finish(with shared: FirstRunAnswer) {
        isAsking = false
        waitedLong = false
        received(shared)
    }

    /// A refusal or an error is recorded as not shared, so the question never traps anyone.
    private func answer() async -> FirstRunAnswer {
        do {
            let response = try await requestAgeRange(
                ageGates: gates[0], gates.count > 1 ? gates[1] : nil, gates.count > 2 ? gates[2] : nil)
            return switch response {
            case .sharing(let range): .ageRange(from: range.lowerBound, through: range.upperBound)
            case .declinedSharing: .ageNotShared
            @unknown default: .ageNotShared
            }
        } catch {
            Self.log.error("Age range request failed. \(error.localizedDescription, privacy: .private)")
            return .ageNotShared
        }
    }
}

/// What was shared, on the age question's screen. After an answer, Share Again asks once more.
struct FirstRunAgeStatus: View {
    let question: FirstRunQuestion
    let answer: FirstRunAnswer?
    let requested: () -> Void
    let received: (FirstRunAnswer) -> Void

    var body: some View {
        LabeledContent("Age Range") {
            question.summary(of: answer)
        }
        if case .age(let gates) = question.kind, answer != nil {
            FirstRunAgeButton("Share Again", gates: gates, requested: requested, received: received)
        }
    }
}
#endif
