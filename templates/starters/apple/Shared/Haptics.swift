#if MODULE_HAPTICS
import SwiftUI

/// The moments an app marks with a haptic, named for what happened and not for the motor that plays it.
///
/// A moment lands on the frame the screen changes: `.haptic(.snapped, trigger: position)`. Each one is a SwiftUI
/// `SensoryFeedback`, so the system decides whether to play it: the device needs a haptic motor, the app must be in
/// front, and System Haptics must be on. Apple (Playing haptic feedback in your app, read 2026-12-15): "Don't check
/// the device type or app state to conditionally trigger feedback", because "The system ignores any requests that it
/// can't fulfill." So nothing here asks whether the device can play, and the app works the same when it cannot.
///
/// Every `SensoryFeedback` the iOS 27.3 SDK has is here once, and none of them is new in 27 (checked 2026-12-15 in the
/// SwiftUI interfaces of the iOS, macOS, and watchOS SDKs). `selection(_:)`, `press(_:)`, and `release(_:)` came in 26,
/// `pathComplete` in 17.5, and the rest in 17.
///
/// Use a moment the way Apple's page for it says, and no other way. A haptic that means one thing here and another
/// there teaches nobody anything. `use` says when, and `plays` says on which platforms, both from Apple's pages.
enum Haptic: CaseIterable, Identifiable, Sendable {
    // The outcome of a task.
    case succeeded, warned, failed
    // A value moving through its steps, and a control reaching the end of them.
    case picked, switchedOn, switchedOff, reachedMinimum, reachedMaximum
    // A value crossing a threshold that matters.
    case rose, fell
    // An activity a person starts and stops.
    case started, stopped
    // Something dragged or drawn.
    case snapped, levelChanged, pathCompleted
    // Two things meeting, by how heavy and how hard they are.
    case bumped, bumpedLight, bumpedMedium, bumpedHeavy, bumpedRigid, bumpedSolid, bumpedSoft
    // A control pressed and let go.
    case pressedButton, pressedIconButton, pressedSlider, pressedToggle, pressedTab, releasedSlider

    var id: Self { self }

    /// The platforms Apple's page for a feedback says play it, in Apple's words for them. "iOS" includes iPadOS, but an
    /// iPad has no haptic motor, so on one only what an Apple Pencil Pro or a trackpad can play is felt (not confirmed
    /// which of these it is).
    enum Platform: Sendable {
        case iOS, macOS, watchOS, visionOS

        /// The platform this build runs on.
        static var current: Platform {
            #if os(iOS)
            .iOS
            #elseif os(macOS)
            .macOS
            #elseif os(watchOS)
            .watchOS
            #else
            .visionOS
            #endif
        }
    }

    /// Where it plays: the sentence "Only plays feedback on ..." on the feedback's own page in Apple's documentation,
    /// read 2026-12-15. A page for a press, a release, and a selection that turns on or off, or reaches an end, says
    /// visionOS only, and visionOS is not a platform of this starter, so those play nothing here.
    var plays: Set<Platform> {
        switch self {
        case .succeeded, .warned, .failed, .picked, .bumped, .bumpedLight, .bumpedMedium, .bumpedHeavy, .bumpedRigid,
            .bumpedSolid, .bumpedSoft:
            [.iOS, .watchOS]
        case .rose, .fell: [.watchOS, .visionOS]
        case .started, .stopped: [.watchOS]
        case .snapped: [.iOS, .macOS]
        case .levelChanged: [.macOS]
        case .pathCompleted: [.iOS]
        case .switchedOn, .switchedOff, .reachedMinimum, .reachedMaximum, .pressedButton, .pressedIconButton, .pressedSlider,
            .pressedToggle, .pressedTab, .releasedSlider:
            [.visionOS]
        }
    }

    /// Whether this platform plays it.
    var playsHere: Bool { plays.contains(Platform.current) }

    /// The feedback to hand SwiftUI. `strength` is the person's own setting, from 0 to 1, and scales only an impact:
    /// SwiftUI gives no other feedback a strength.
    func feedback(strength: Double = 1) -> SensoryFeedback {
        let intensity = min(max(strength, 0), 1)
        return switch self {
        case .succeeded: .success
        case .warned: .warning
        case .failed: .error
        case .picked: .selection
        case .switchedOn: .selection(.on)
        case .switchedOff: .selection(.off)
        case .reachedMinimum: .selection(.minimum)
        case .reachedMaximum: .selection(.maximum)
        case .rose: .increase
        case .fell: .decrease
        case .started: .start
        case .stopped: .stop
        case .snapped: .alignment
        case .levelChanged: .levelChange
        case .pathCompleted: .pathComplete
        // The same as `SensoryFeedback.impact`, which is a medium weight at full intensity.
        case .bumped: .impact(weight: .medium, intensity: intensity)
        case .bumpedLight: .impact(weight: .light, intensity: intensity)
        case .bumpedMedium: .impact(weight: .medium, intensity: intensity)
        case .bumpedHeavy: .impact(weight: .heavy, intensity: intensity)
        case .bumpedRigid: .impact(flexibility: .rigid, intensity: intensity)
        case .bumpedSolid: .impact(flexibility: .solid, intensity: intensity)
        case .bumpedSoft: .impact(flexibility: .soft, intensity: intensity)
        case .pressedButton: .press(.button)
        case .pressedIconButton: .press(.buttonIconOnly)
        case .pressedSlider: .press(.slider)
        case .pressedToggle: .press(.toggle)
        case .pressedTab: .press(.tab)
        case .releasedSlider: .release(.slider)
        }
    }

    /// What a builder reads in the gallery. It is for a builder, so it is not translated.
    var title: String {
        switch self {
        case .succeeded: "Succeeded"
        case .warned: "Warned"
        case .failed: "Failed"
        case .picked: "Picked"
        case .switchedOn: "Switched on"
        case .switchedOff: "Switched off"
        case .reachedMinimum: "Reached the minimum"
        case .reachedMaximum: "Reached the maximum"
        case .rose: "Rose"
        case .fell: "Fell"
        case .started: "Started"
        case .stopped: "Stopped"
        case .snapped: "Snapped"
        case .levelChanged: "Level changed"
        case .pathCompleted: "Path completed"
        case .bumped: "Bumped"
        case .bumpedLight: "Bumped, light"
        case .bumpedMedium: "Bumped, medium"
        case .bumpedHeavy: "Bumped, heavy"
        case .bumpedRigid: "Bumped, rigid"
        case .bumpedSolid: "Bumped, solid"
        case .bumpedSoft: "Bumped, soft"
        case .pressedButton: "Pressed a button"
        case .pressedIconButton: "Pressed an icon button"
        case .pressedSlider: "Pressed a slider"
        case .pressedToggle: "Pressed a toggle"
        case .pressedTab: "Pressed a tab"
        case .releasedSlider: "Released a slider"
        }
    }

    /// When to use it, in a line, after Apple's page for the feedback (SwiftUI's `SensoryFeedback` and the Human
    /// Interface Guidelines' Playing haptics, read 2026-12-15). The page for the icon-only button could not be read, so
    /// that line is the member's name and nothing more.
    var use: String {
        switch self {
        case .succeeded: "A task or action completed."
        case .warned: "A task or action produced a warning."
        case .failed: "An error occurred."
        case .picked: "A control's values are changing, as a picker's do. Not for the first value shown."
        case .switchedOn: "A control's value changed to on, as when a toggle is tapped on."
        case .switchedOff: "A control's value changed to off."
        case .reachedMinimum: "A control reached its minimum, as when a slider's thumb is dragged all the way down."
        case .reachedMaximum: "A control reached its maximum."
        case .rose: "An important value rose above a significant threshold."
        case .fell: "An important value fell below a significant threshold."
        case .started: "An activity started that a person can start and stop, such as a timer. Stopped follows it."
        case .stopped: "An activity the person started has stopped."
        case .snapped: "A dragged item lined up with something, as a shape does with a guide."
        case .levelChanged: "A press moved between discrete levels of pressure, as fast-forward does at each speed."
        case .pathCompleted: "A drawn path was finished or a shape was recognized."
        case .bumped: "Two things on screen collide. It makes a visual change felt, and it never stands alone."
        case .bumpedLight: "A collision between small or lightweight objects."
        case .bumpedMedium: "A collision between medium-sized or medium-weight objects."
        case .bumpedHeavy: "A collision between large or heavyweight objects."
        case .bumpedRigid: "A collision between hard or inflexible objects."
        case .bumpedSolid: "A collision between solid objects of medium flexibility."
        case .bumpedSoft: "A collision between soft or flexible objects."
        case .pressedButton: "A button was pressed, on touch down."
        case .pressedIconButton: "A button with an icon and no title was pressed, on touch down."
        case .pressedSlider: "A slider's thumb was pressed. Play the release when it lets go."
        case .pressedToggle: "A toggle was pressed. Play whether it is on or off when it settles."
        case .pressedTab: "A control that opens a tab was pressed, on touch down."
        case .releasedSlider: "A slider's thumb was released. It follows the press."
        }
    }
}

extension EnvironmentValues {
    /// How strongly this app plays haptics, from 0 (none) to 1 (what the system plays). The person sets it in Settings.
    /// A window outside the app's scene, such as a watch app, has no setting and plays at 1.
    @Entry var hapticStrength: Double = 1
}

extension View {
    /// Plays `haptic` when `trigger` changes, on the frame the screen changes, unless the person turned haptics off.
    func haptic<Trigger: Equatable>(_ haptic: Haptic, trigger: Trigger) -> some View {
        modifier(PlaysHaptic(haptic: haptic, trigger: trigger) { _, _ in true })
    }

    /// Plays `haptic` when `trigger` changes and `condition` agrees, as for a phase that has to be a particular one.
    func haptic<Trigger: Equatable>(
        _ haptic: Haptic, trigger: Trigger, condition: @escaping (_ old: Trigger, _ new: Trigger) -> Bool
    ) -> some View {
        modifier(PlaysHaptic(haptic: haptic, trigger: trigger, condition: condition))
    }
}

private struct PlaysHaptic<Trigger: Equatable>: ViewModifier {
    let haptic: Haptic
    let trigger: Trigger
    let condition: (Trigger, Trigger) -> Bool
    @Environment(\.hapticStrength) private var strength

    func body(content: Content) -> some View {
        content.sensoryFeedback(trigger: trigger) { old, new in
            strength > 0 && condition(old, new) ? haptic.feedback(strength: strength) : nil
        }
    }
}
#endif
