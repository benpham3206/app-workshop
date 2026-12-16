#if MODULE_WIDGETS
import AppIntents

/// What the app does when a widget asks it to start the first task. `AppMain` registers the start once the app is up.
///
/// A widget's button runs in the widget's process, which cannot start the app's work. An intent that brings the app to the
/// front runs in the app's process (Adding interactivity to widgets and Live Activities, read 2026-12-15), and it
/// leaves its request here when the app was not running yet and the start is not registered.
@MainActor
enum GlanceActions {
    private static var start: (@MainActor () -> Void)?
    private static var waiting = false

    static func register(start: @escaping @MainActor () -> Void) {
        self.start = start
        if waiting {
            waiting = false
            start()
        }
    }

    static func requestStart() {
        if let start {
            start()
        } else {
            waiting = true
        }
    }
}

/// The button on a widget that starts the first task. It brings the app forward, so the person sees the result.
struct StartFromWidgetIntent: AppIntent {
    static let title: LocalizedStringResource = "Start"
    static let description = IntentDescription("Runs the first task and saves its result, as the Start button does.")
    static let isDiscoverable = false
    static let supportedModes: IntentModes = .foreground

    @MainActor
    func perform() async throws -> some IntentResult {
        GlanceActions.requestStart()
        return .result()
    }
}
#endif
