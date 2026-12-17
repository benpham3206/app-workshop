import SwiftUI

@main
struct {{TARGET_NAME}}WatchApp: App {
    #if MEASURE
    @State private var firstTask = FirstTask(store: AppResults.launching)
    #else
    @State private var firstTask = FirstTask(store: AppResults.standard)
    #endif
    #if SENSORS
    @State private var sensorSwitches = SensorSwitches()
    #endif

    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            WatchRootView(task: firstTask)
                .appTypography()
                // Results that could not be read while the watch was locked are read now.
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active { firstTask.reload() }
                }
                #if SENSORS
            .environment(sensorSwitches)
                #endif
        }
    }
}
