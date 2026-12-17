#if MODULE_ALARMS
import Foundation

/// What a person's alarm label may show on the Lock Screen: nothing, unless they allowed it.
nonisolated enum AlarmLabel {
    static func shown(_ label: String, allowed: Bool) -> String? {
        let words = label.trimmingCharacters(in: .whitespacesAndNewlines)
        return allowed && !words.isEmpty ? words : nil
    }
}

#if os(iOS)
import AlarmKit

/// What each alarm carries to the widget that draws it. The app and the widget compile this file.
///
/// Only the label, and only when the person allowed their words on the Lock Screen: the presentation's own titles are
/// the generic "Timer" and "Alarm".
nonisolated struct AlarmData: AlarmMetadata {
    var label: String?
}
#endif
#endif
