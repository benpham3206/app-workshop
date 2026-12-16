#if MODULE_NOTIFICATIONS
import SwiftUI
import UserNotifications

/// A daily reminder at a time the person picks. It is the first kind on the notifications screen (`NoticeKinds.swift`),
/// which owns its switch, its permission, and its schedule. The keys and the request id are the first version's, so a
/// person who had the reminder on still has it on. Every schedule uses one request id, so a new time replaces the
/// reminder and never adds a second one.
enum Reminder {
    static let id = "daily-reminder"
    static let switchKey = Store.Key.reminderOn
    static let minuteKey = Store.Key.reminderMinute
    /// 9:00 in the morning, as minutes after midnight.
    static let defaultMinute = 9 * 60

    /// What a locked screen shows. It names nothing the person entered.
    static func content() -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = Product.name
        content.body = String(localized: "Time for today's session.")
        content.sound = .default
        content.userInfo = ["kind": "daily"]
        return content
    }

    static func request(minute: Int) -> UNNotificationRequest {
        UNNotificationRequest(
            identifier: id, content: content(),
            trigger: UNCalendarNotificationTrigger(dateMatching: NoticePlan.daily(minute: minute), repeats: true))
    }

    /// Removes the schedule and a reminder already on screen.
    static func erase() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [id])
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [id])
    }

    /// This app's page in the system's notification settings.
    static var settingsURL: URL? {
        #if os(macOS)
        URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")
        #else
        URL(string: UIApplication.openNotificationSettingsURLString)
        #endif
    }
}
#endif
