import SwiftUI

@main
struct {{TARGET_NAME}}WatchApp: App {
    #if MEASURE
    @State private var firstTask = FirstTask(store: .measuring() ?? .standard)
    #else
    @State private var firstTask = FirstTask(store: .standard)
    #endif
    #if SENSORS
    @State private var sensorSwitches = SensorSwitches()
    #endif

    var body: some Scene {
        WindowGroup {
            WatchRootView(task: firstTask)
                .appTypography()
                #if SENSORS
            .environment(sensorSwitches)
                #endif
        }
    }
}
