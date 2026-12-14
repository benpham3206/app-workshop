import SwiftUI

@main
struct {{TARGET_NAME}}WatchApp: App {
    @State private var firstTask = FirstTask(store: .standard)
    #if SENSORS
    @State private var sensorSwitches = SensorSwitches()
    #endif

    var body: some Scene {
        WindowGroup {
            WatchRootView(task: firstTask)
                .fontDesign(Typography.design)
                #if SENSORS
                .environment(sensorSwitches)
                #endif
        }
    }
}
