#if MODULE_NOTIFICATIONS
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import UserNotifications

/// What each notification says, and its buttons, picture, thread, and level.
///
/// The words a person wrote never go in `userInfo`, and go in the body only when the person allowed names on the
/// Lock Screen (`NoticePlan.body`). A locked screen shows the generic line otherwise.
enum NoticeContent {
    /// What a Focus filter matches. Every notification about a result carries it.
    static let resultsFilter = "results"
    /// What a Focus filter lets through when it hides results.
    nonisolated static let remindersFilter = "reminders"
    static let threadID = "results"
    static let snoozeSeconds: TimeInterval = 10 * 60

    /// A notification that stays scheduled while its switch is on, at a time on the wall clock.
    static func standing(
        _ id: String, kind: String, body: LocalizedStringResource, trigger: DateComponents, repeats: Bool
    ) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = Product.name
        content.body = String(localized: body)
        content.sound = .default
        content.userInfo = ["kind": kind, "standing": true]
        content.filterCriteria = remindersFilter
        return UNNotificationRequest(
            identifier: id, content: content, trigger: UNCalendarNotificationTrigger(dateMatching: trigger, repeats: repeats))
    }

    // MARK: A result finished while the person was away

    /// The notification for a result that finished while the person was away, with each style that is on.
    static func finished(_ entry: Entry, settings: NoticeSettings, away: Int) -> UNNotificationRequest {
        let styles = settings.on
        let content = UNMutableNotificationContent()
        content.title = Product.name
        content.body = NoticePlan.body(
            generic: String(localized: "A result is ready."), named: entry.title, allowsNames: settings.showsNames)
        content.userInfo = ["kind": "finished", "entry": entry.id.uuidString]
        content.filterCriteria = resultsFilter
        content.categoryIdentifier = category(buttons: styles.contains("buttons"), reply: styles.contains("reply"))
        if styles.contains("picture") {
            content.sound = .default
            if let picture = picture() { content.attachments = [picture] }
        }
        if styles.contains("thread") { content.threadIdentifier = threadID }
        if styles.contains("summary") {
            // Passive and low in relevance: it waits in the summary and does not light the screen or make a sound.
            content.interruptionLevel = .passive
            content.relevanceScore = 0.2
            content.sound = nil
        }
        if styles.contains("badge") { content.badge = NSNumber(value: away) }
        #if os(iOS)
        let shown = styles.contains("person") ? CommunicationStyle.apply(to: content) : content
        #else
        let shown = content
        #endif
        return UNNotificationRequest(identifier: "finished-\(entry.id.uuidString)", content: shown, trigger: soon())
    }

    /// A result failed while the person was away. The words that say why are the app's, so none go on the Lock Screen.
    /// Time sensitive reaches through a Focus, so it is used only when the app has the capability.
    static func failed(timeSensitive: Bool) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = Product.name
        content.body = String(localized: "No result was saved. Open the app to try again.")
        content.sound = .default
        content.userInfo = ["kind": "failed"]
        content.filterCriteria = resultsFilter
        content.interruptionLevel = timeSensitive ? .timeSensitive : .active
        return UNNotificationRequest(identifier: "failed", content: content, trigger: soon())
    }

    /// A nudge a while after a result finished. One id, so a newer result replaces the older nudge.
    static func later(minutes: Int, entry: Entry) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = Product.name
        content.body = String(localized: "A result is waiting for you.")
        content.userInfo = ["kind": "later", "entry": entry.id.uuidString]
        content.filterCriteria = resultsFilter
        content.interruptionLevel = .passive
        return UNNotificationRequest(
            identifier: "later", content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: TimeInterval(minutes * 60), repeats: false))
    }

    /// What the Remind Me button schedules: the same line, for the same result, ten minutes on.
    static func snoozed(entry: String?) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = Product.name
        content.body = String(localized: "A result is waiting for you.")
        content.userInfo = entry.map { ["kind": "later", "entry": $0] } ?? ["kind": "later"]
        content.filterCriteria = resultsFilter
        return UNNotificationRequest(
            identifier: "later", content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: snoozeSeconds, repeats: false))
    }

    private static func soon() -> UNNotificationTrigger {
        UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)
    }

    // MARK: Categories and their buttons

    static func category(buttons: Bool, reply: Bool) -> String {
        "result-ready" + (buttons ? ".buttons" : "") + (reply ? ".reply" : "")
    }

    /// Every combination of buttons and reply field, registered once at launch. The content extension lists the same ids.
    static var categories: Set<UNNotificationCategory> {
        var all = Set<UNNotificationCategory>()
        for buttons in [false, true] {
            for reply in [false, true] {
                var actions: [UNNotificationAction] = []
                if buttons {
                    // No `.foreground`: the button runs while the app stays closed.
                    actions.append(UNNotificationAction(identifier: "done", title: String(localized: "Done"), options: []))
                    actions.append(
                        UNNotificationAction(identifier: "later", title: String(localized: "Remind Me in 10 Minutes"), options: []))
                }
                if reply {
                    // A name changes a result, so the app opens to show the change.
                    actions.append(
                        UNTextInputNotificationAction(
                            identifier: "reply", title: String(localized: "Name It"), options: [.foreground],
                            textInputButtonTitle: String(localized: "Save"), textInputPlaceholder: String(localized: "Name")))
                }
                #if os(iOS)
                // The text the system shows when the person hides previews, and the line it puts on a stack's summary.
                all.insert(
                    UNNotificationCategory(
                        identifier: category(buttons: buttons, reply: reply), actions: actions, intentIdentifiers: [],
                        hiddenPreviewsBodyPlaceholder: String(localized: "A result is ready."),
                        categorySummaryFormat: String(localized: "%u more results"), options: []))
                #else
                all.insert(
                    UNNotificationCategory(
                        identifier: category(buttons: buttons, reply: reply), actions: actions, intentIdentifiers: [], options: []))
                #endif
            }
        }
        return all
    }

    // MARK: The picture

    /// The app's own symbol as PNG data. The notification's picture and a sender's picture are both this.
    static func pictureData() -> Data? {
        let artwork = Image(systemName: "tray.full.fill")
            .themeNoticeSymbol()
            .foregroundStyle(Color.accentColor)
            .padding(Theme.gap(60))
            .background(Color.gray.opacity(0.15))
        let renderer = ImageRenderer(content: artwork)
        renderer.scale = 2
        guard let image = renderer.cgImage else { return nil }
        let data = NSMutableData()
        guard let target = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(target, image, nil)
        guard CGImageDestinationFinalize(target) else { return nil }
        return data as Data
    }

    /// The picture as an attachment. The system moves the file into its own storage when it schedules the request.
    static func picture() -> UNNotificationAttachment? {
        guard let data = pictureData() else { return nil }
        let file = URL.temporaryDirectory.appending(path: "notice-\(UUID().uuidString).png")  // not stored: the system moves it when it schedules
        do {
            try data.write(to: file)
            return try UNNotificationAttachment(identifier: "picture", url: file, options: nil)
        } catch {
            try? FileManager.default.removeItem(at: file)
            return nil
        }
    }
}
#endif
