import SwiftUI

@main
struct {{TARGET_NAME}}App: App {
    #if MODULE_APP_INTENTS
    // Siri, Spotlight, and Shortcuts can start the app with no window. `init` makes the objects an intent acts on.
    @State private var firstTask: FirstTask
    #elseif MEASURE
    @State private var firstTask = FirstTask(store: AppResults.launching)
    #else
    @State private var firstTask = FirstTask(store: AppResults.standard)
    #endif
    #if SENSORS
    @State private var sensorSwitches = SensorSwitches()
    #endif
    #if MODULE_BADGES
    @State private var badges = BadgeShelf()
    #endif
    #if MODULE_PINS
    @State private var pins = PinShelf()
    #endif
    #if MODULE_HAPTICS
    @AppStorage(Store.Key.hapticsStrength) private var hapticStrength = 1.0
    #endif
    #if MODULE_FIRST_RUN
    #if MODULE_APP_INTENTS
    @State private var firstRun: FirstRun
    #elseif MEASURE
    @State private var firstRun = FirstRun.measuring()
    #else
    @State private var firstRun = FirstRun()
    #endif
    #endif
    #if MODULE_APP_INTENTS
    @State private var searchIndex: ResultsIndex
    @State private var opening: Opening
    #endif
    #if MODULE_ATTACHMENTS
    @State private var attachments = AttachmentShelf()
    #endif
    #if MODULE_COMMERCE_STOREKIT2
    @State private var purchases = Purchases()
    #endif
    #if MODULE_VOICE
    @State private var voice: VoiceSession
    #endif

    #if MODULE_NOTIFICATIONS_APNS
    #if os(iOS)
    @UIApplicationDelegateAdaptor(PushDelegate.self) private var pushDelegate
    #elseif os(macOS)
    @NSApplicationDelegateAdaptor(PushDelegate.self) private var pushDelegate
    #endif
    #endif

    @Environment(\.scenePhase) private var scenePhase

    init() {
        CrashReports.shared.start()
        #if MODULE_NOTIFICATIONS
        // Before any window, so a tap that launched the app finds its answer waiting.
        Notifier.shared.start()
        #endif
        #if MODULE_APP_INTENTS
        #if MEASURE
        let task = FirstTask(store: AppResults.launching)
        #else
        let task = FirstTask(store: AppResults.standard)
        #endif
        let index = ResultsIndex()
        let opening = Opening()
        #if MODULE_FIRST_RUN
        #if MEASURE
        let firstRun = FirstRun.measuring()
        #else
        let firstRun = FirstRun()
        #endif
        // A request from outside must not skip the first questions.
        let blocked: () -> IntentFailure? = { firstRun.standsInTheWay }
        _firstRun = State(initialValue: firstRun)
        #else
        let blocked: () -> IntentFailure? = { nil }
        #endif
        index.follow(task)
        IntentContext(task: task, opening: opening, blocked: blocked).register()
        _firstTask = State(initialValue: task)
        _searchIndex = State(initialValue: index)
        _opening = State(initialValue: opening)
        #endif
        #if MODULE_VOICE
        // A voice note saves through the shelf, so the two are made together.
        let shelf = AttachmentShelf()
        _attachments = State(initialValue: shelf)
        _voice = State(initialValue: .system(shelf: shelf))
        #endif
    }

    var body: some Scene {
        WindowGroup(id: AppWindow.results) {
            root
                #if DEBUG && os(iOS)
            .watchMotion()
                #endif
                .translucentWindow()
                .appTypography()
                .environment(firstTask)
                // What could not be read while the device was locked is read now.
                .onChange(of: scenePhase) { _, phase in
                    guard phase == .active else { return }
                    firstTask.reload()
                    #if MODULE_FIRST_RUN
                    firstRun.reload()
                    #endif
                    #if MODULE_COMMERCE_STOREKIT2
                    // A paid period ends as time passes, and a clock set back must gain nothing.
                    purchases.advance()
                    Task { await purchases.refresh() }
                    #endif
                }
                #if MODULE_COMMERCE_STOREKIT2
            .environment(purchases)
            // The listener for transactions that happen outside the app starts here, at launch.
            .task { purchases.start() }
            #endif
            #if MODULE_FIRST_RUN
            .environment(firstRun)
            #endif
            #if MODULE_APP_INTENTS
            .environment(searchIndex)
            .environment(opening)
            #endif
            #if SENSORS
            .environment(sensorSwitches)
            #endif
            #if MODULE_BADGES
            .environment(badges)
            .onChange(of: firstTask.finished) { _, finished in
                badges.follow(finished: finished)
            }
            #endif
            #if MODULE_HAPTICS
            .environment(\.hapticStrength, min(max(hapticStrength, 0), 1))
                #if os(iOS)
            .environment(
                \.customHapticPlayback,
                .init(
                    prepare: { HapticEngine.shared.prepare() },
                    play: { HapticEngine.shared.play($0, strength: $1) }
                ))
                #endif
            #endif
            #if MODULE_ATTACHMENTS
            .environment(attachments)
            .onAppear { attachments.follow(firstTask) }
            #endif
            #if MODULE_PINS
            .environment(pins)
            .onAppear { firstTask.tell(pins) }
            #endif
            #if MODULE_VOICE
            .environment(voice)
            .voiceBar(voice)
            #endif
            #if MODULE_WIDGETS
            .onAppear {
                #if MODULE_PINS
                GlanceFeed.shared.follow(firstTask, pins: pins)
                #else
                GlanceFeed.shared.follow(firstTask)
                #endif
                GlanceActions.register { firstTask.start() }
            }
            #endif
            #if MODULE_ACTIVE_ACTIVITY && os(iOS)
            .onChange(of: firstTask.phase) { _, phase in
                TaskActivity.follow(phase, latest: firstTask.entries.first, stop: { firstTask.cancel() })
            }
            #endif
        }
        #if os(macOS)
        // A first window big enough for the list beside a result. Apple's Windows page (read 2026-12-20): "Choose
        // a default window size that's appropriate for the content."
        .defaultSize(width: 960, height: 640)
        #endif
        .commands {
            #if MODULE_FIRST_RUN
            StartCommands(task: firstTask, firstRunIsDone: firstRun.phase == .done)
            #else
            StartCommands(task: firstTask, firstRunIsDone: true)
            #endif
            #if os(macOS)
            // View > Show Sidebar, with the key every Mac app uses for it. A layout the theme draws as one page has no sidebar.
            if !Theme.drawsPage {
                SidebarCommands()
            }
            // On Mac the product's pages live in the Help menu. Other platforms show them in About.
            CommandGroup(replacing: .help) {
                #if MODULE_ARTICLES
                ArticlesCommand()
                #endif
                ForEach(Product.links) { link in
                    if let url = link.url { Link(link.title, destination: url) }
                }
            }
            #endif
        }
        #if os(macOS)
        #if MODULE_ARTICLES
        // Articles are reading, so on Mac they have a window of their own, opened from the Help menu.
        Window("Articles", id: AppWindow.articles) {
            NavigationStack { ArticlesList() }
                .appTypography()
                .frame(minWidth: 440, minHeight: 480)
        }
        #endif
        // On Mac the app's settings are its Settings window, in panes. Other platforms show them in About.
        Settings {
            MacSettings()
                .appTypography()
                .environment(firstTask)
                #if MODULE_BADGES
            .environment(badges)
                #endif
                #if MODULE_PINS
            .environment(pins)
            #endif
            #if MODULE_FIRST_RUN
            .environment(firstRun)
            #endif
            #if MODULE_APP_INTENTS
            .environment(searchIndex)
            #endif
            #if SENSORS
            .environment(sensorSwitches)
            #endif
            #if MODULE_ATTACHMENTS
            .environment(attachments)
            #endif
            #if MODULE_COMMERCE_STOREKIT2
            .environment(purchases)
            #endif
            #if MODULE_VOICE
            .environment(voice)
            #endif
            #if MODULE_HAPTICS
            .environment(\.hapticStrength, min(max(hapticStrength, 0), 1))
            #endif
        }
        #endif
    }

    /// The app's first screen. With the first-run module, the questions come first.
    @ViewBuilder
    private var root: some View {
        #if MODULE_FIRST_RUN
        FirstRunGate(firstRun: firstRun) { RootView(task: firstTask) }
        #else
        RootView(task: firstTask)
        #endif
    }
}

/// The ids of the app's windows, for `openWindow`.
enum AppWindow {
    static let results = "results"
    static let articles = "articles"
}

/// Start in the menu bar, the same action as the toolbar button, and on Mac a second window of results.
struct StartCommands: Commands {
    let task: FirstTask
    let firstRunIsDone: Bool
    #if os(macOS)
    @Environment(\.openWindow) private var openWindow
    @FocusedValue(\.findResults) private var findResults
    #endif

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Start") { task.start() }
                .keyboardShortcut("n")
                .disabled(!task.canStart || !firstRunIsDone)
            #if os(macOS)
            // A Mac app keeps New Window when ⌘N makes the app's own thing, as Mail and Notes do.
            Button("New Window") { openWindow(id: AppWindow.results) }
                .keyboardShortcut("n", modifiers: [.command, .option])
            #endif
        }
        #if os(macOS)
        CommandGroup(after: .textEditing) {
            Button("Find…") { findResults?() }
                .keyboardShortcut("f")
                .disabled(findResults == nil)
        }
        #endif
    }
}

#if os(macOS)
extension FocusedValues {
    /// Puts the focus in the window's search field, for Edit > Find.
    @Entry var findResults: (() -> Void)?
}

#if MODULE_ARTICLES
private struct ArticlesCommand: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Articles") { openWindow(id: AppWindow.articles) }
        Divider()
    }
}
#endif
#endif

/// Every setting the app has, as sections of one form.
struct AppSettings: View {
    var body: some View {
        #if MODULE_FIRST_RUN
        FirstRunSettings()
        #endif
        #if SENSORS
        SensorsSection()
        #endif
        #if MODULE_NOTIFICATIONS
        NoticesSection()
        #endif
        #if MODULE_ALARMS && os(iOS)
        AlarmsSection()
        #endif
        #if (MODULE_ACTIVE_ACTIVITY || MODULE_ALARMS) && os(iOS)
        LiveActivitySection()
        #endif
        #if MODULE_MASCOT
        MascotSection()
        #endif
        #if MODULE_HAPTICS
        HapticsSection()
        #endif
        #if MODULE_REVIEW
        ReviewSection()
        #endif
        #if MODULE_APP_INTENTS
        SearchIndexSection()
        #endif
        #if MODULE_COMMERCE_STOREKIT2
        PurchasesSection()
        #endif
        #if MODULE_WIDGETS
        GlanceSection()
        #endif
        #if MODULE_ARTICLES && !os(macOS)
        Section { ArticlesEntry() }
        #endif
        CrashReportsSection()
        YourDataSection()
        AcknowledgementsEntry()
    }
}
