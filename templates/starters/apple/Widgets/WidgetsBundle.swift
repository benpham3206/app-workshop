import SwiftUI
import WidgetKit

/// Everything this product shows outside its app: on the Home Screen, the Lock Screen, the
/// Mac desktop, and in the Dynamic Island. A module selected in `product.json` adds its entry.
@main
struct {{TARGET_NAME}}Widgets: WidgetBundle {
    var body: some Widget {
        #if MODULE_WIDGETS
        ProductWidget()
        #endif
        #if MODULE_ACTIVE_ACTIVITY && os(iOS)
        TaskLiveActivity()
        #endif
        #if MODULE_ALARMS && os(iOS)
        AlarmLiveActivity()
        #endif
    }
}
