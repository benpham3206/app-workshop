#if MODULE_ACTIVE_ACTIVITY
#if os(iOS)
import ActivityKit
import SwiftUI
import WidgetKit

/// The first task on the Lock Screen and in the Dynamic Island: working, then the result.
struct TaskLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: TaskActivityAttributes.self) { context in
            HStack {
                Label(context.attributes.title, systemImage: "tray")
                    .font(.headline)
                Spacer()
                TaskStatus(state: context.state)
            }
            .padding()
            .appTypography()
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label(context.attributes.title, systemImage: "tray")
                }
                DynamicIslandExpandedRegion(.trailing) {
                    TaskStatus(state: context.state)
                }
            } compactLeading: {
                Image(systemName: "tray")
            } compactTrailing: {
                TaskStatus(state: context.state)
            } minimal: {
                Image(systemName: "tray")
            }
        }
    }
}

/// A spinner while the task runs, then its result.
private struct TaskStatus: View {
    let state: TaskActivityAttributes.ContentState

    var body: some View {
        if let result = state.result {
            Text(result)
        } else {
            ProgressView()
        }
    }
}
#endif
#endif
