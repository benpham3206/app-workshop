import SwiftUI

@main
struct {{TARGET_NAME}}App: App {
    #if MEASURE
    @State private var firstTask = FirstTask(store: .measuring() ?? .standard)
    #else
    @State private var firstTask = FirstTask(store: .standard)
    #endif
    #if SENSORS
    @State private var sensorSwitches = SensorSwitches()
    #endif
    #if MODULE_BADGES
    @State private var badges = BadgeShelf()
    #endif

    init() {
        CrashReports.shared.start()
    }

    var body: some Scene {
        WindowGroup {
            RootView(task: firstTask)
                .appTypography()
                #if SENSORS
            .environment(sensorSwitches)
                #endif
                #if MODULE_BADGES
            .environment(badges)
            .onChange(of: firstTask.finished) { _, finished in
                badges.follow(finished: finished)
            }
            #endif
            #if MODULE_ACTIVE_ACTIVITY && os(iOS)
            .onChange(of: firstTask.phase) { _, phase in
                TaskActivity.follow(phase, latest: firstTask.entries.first)
            }
            #endif
        }
        .commands {
            // The same action as the toolbar button, for the menu bar and a hardware keyboard.
            CommandGroup(replacing: .newItem) {
                Button("Start") { firstTask.start() }
                    .keyboardShortcut("n")
                    .disabled(firstTask.phase == .working)
            }
            #if os(macOS)
            // On Mac the product's pages live in the Help menu. Other platforms show them in About.
            CommandGroup(replacing: .help) {
                ForEach(Product.links) { link in
                    if let url = link.url { Link(link.title, destination: url) }
                }
            }
            #endif
        }
        #if os(macOS)
        // On Mac the app's settings are its Settings window. Other platforms show them in About.
        Settings {
            Form { AppSettings() }
                .formStyle(.grouped)
                .appTypography()
                #if SENSORS
            .environment(sensorSwitches)
                #endif
        }
        #endif
    }
}

/// Every setting the app has, as sections of one form.
struct AppSettings: View {
    var body: some View {
        #if SENSORS
        SensorsSection()
        #endif
        #if MODULE_NOTIFICATIONS
        ReminderSection()
        #endif
        #if MODULE_MASCOT
        MascotSection()
        #endif
        CrashReportsSection()
    }
}
