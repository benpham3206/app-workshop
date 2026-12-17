import SwiftUI

#if (MODULE_ACTIVE_ACTIVITY || MODULE_ALARMS) && os(iOS)
/// The switch, in the settings sheet. Turning it off takes away the task's activity that shows now. A timer that is
/// already running keeps its countdown until it rings; the next one rings without one.
struct LiveActivitySection: View {
    @AppStorage(LiveActivitySetting.key) private var isOn = true

    var body: some View {
        Section {
            Toggle(isOn: $isOn) {
                Text("Live Activities")
                Text("Dynamic Island and Lock Screen")
            }
            #if MODULE_ACTIVE_ACTIVITY
            .onChange(of: isOn) { _, on in
                if !on { Task { await TaskActivity.removeAll() } }
            }
            #endif
        }
    }
}
#endif
