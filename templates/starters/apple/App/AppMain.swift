import SwiftUI

@main
struct {{TARGET_NAME}}App: App {
    @State private var firstTask = FirstTask()
    #if SENSORS
    @State private var sensorSwitches = SensorSwitches()
    #endif

    var body: some Scene {
        WindowGroup {
            RootView(task: firstTask)
                #if SENSORS
                .environment(sensorSwitches)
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
        #if SENSORS && os(macOS)
        // On Mac the sensor switches are the app's Settings window.
        Settings {
            Form { SensorsSection() }
                .formStyle(.grouped)
                .environment(sensorSwitches)
        }
        #endif
    }
}
