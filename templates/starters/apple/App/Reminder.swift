#if MODULE_NOTIFICATIONS
import SwiftUI
import UserNotifications

/// A daily reminder at a time the person picks.
///
/// The app asks for permission when the person turns the reminder on, never at launch, so the
/// prompt arrives with its reason. When permission is denied or later turned off, the section
/// says so and links to Settings. Every schedule uses one request id, so a new time replaces
/// the reminder and never adds a second one.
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
        return content
    }

    static func request(minute: Int) -> UNNotificationRequest {
        let time = DateComponents(hour: minute / 60, minute: minute % 60)
        return UNNotificationRequest(
            identifier: id, content: content(),
            trigger: UNCalendarNotificationTrigger(dateMatching: time, repeats: true))
    }

    /// Schedules the reminder, and asks first when the person has not decided.
    /// Returns false when notifications are not allowed, so the section can say so.
    static func schedule(minute: Int) async -> Bool {
        let center = UNUserNotificationCenter.current()
        if await center.notificationSettings().authorizationStatus == .notDetermined {
            _ = try? await center.requestAuthorization(options: [.alert, .sound])
        }
        let status = await center.notificationSettings().authorizationStatus
        guard status == .authorized || status == .provisional else { return false }
        try? await center.add(request(minute: minute))
        return true
    }

    static func cancel() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [id])
    }

    /// Removes the schedule and a reminder already on screen.
    static func erase() {
        cancel()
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

/// The reminder's switch and time, in About on iPhone and iPad and in Settings on Mac.
struct ReminderSection: View {
    @AppStorage(Reminder.switchKey) private var isOn = false
    @AppStorage(Reminder.minuteKey) private var minute = Reminder.defaultMinute
    @State private var denied = false
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Section {
            Toggle("Daily Reminder", isOn: $isOn)
            if isOn {
                DatePicker("Time", selection: time, displayedComponents: .hourAndMinute)
            }
            if denied, let url = Reminder.settingsURL {
                Button("Allow Notifications in Settings") { openURL(url) }
            }
        } footer: {
            if denied {
                Text("Notifications are off for \(Product.name). The reminder starts once you allow them.")
            }
        }
        // Runs when the section appears and whenever the switch or the time changes.
        .task(id: isOn ? minute : -1) { await apply() }
        // The person may have changed the permission in Settings while the app was away.
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await apply() } }
        }
    }

    private var time: Binding<Date> {
        Binding {
            Calendar.current.date(from: DateComponents(hour: minute / 60, minute: minute % 60)) ?? .now
        } set: { date in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
            minute = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        }
    }

    private func apply() async {
        if isOn {
            denied = await !Reminder.schedule(minute: minute)
        } else {
            Reminder.cancel()
            denied = false
        }
    }
}
#endif
