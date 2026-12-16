#if MODULE_NOTIFICATIONS
import Foundation
import UserNotifications

/// One reason the app may reach a person, with its own switch on the notifications screen.
///
/// A kind is data. To add one, add a row to `NoticeKind.all` and keep its `id` once it ships: the id is saved.
/// A kind with a `standing` closure stays scheduled while its switch is on. A kind without one is posted by
/// `Notifier.happened(_:)` when something in the app happens, such as a result finishing.
///
/// Each kind here is one example tied to the results. Replace the words and the triggers with what your app is about.
struct NoticeKind: Identifiable {
    /// What the screen shows under the switch when it is on.
    enum Control { case none, time, weekdayAndTime, dateAndTime, minutes, place }

    let id: String
    let title: LocalizedStringResource
    let detail: LocalizedStringResource
    let symbol: String
    let control: Control
    /// The ids of the requests it keeps scheduled, when it keeps any.
    var requestIDs: [String] = []
    /// An event schedules it, not its switch, so scheduling again leaves one that is waiting alone.
    var waitsForAnEvent = false
    /// Stays quiet while the app is on screen, because the person is looking at what it would say.
    var quietWhileOpen = false
    var standing: (NoticeSettings) -> [UNNotificationRequest] = { _ in [] }

    static let all: [NoticeKind] = {
        var kinds = [
            NoticeKind(
                id: "daily", title: "Every Day", detail: "A reminder at the time you pick.", symbol: "sun.max", control: .time,
                requestIDs: [Reminder.id], standing: { [Reminder.request(minute: $0.dailyMinute)] }),
            NoticeKind(
                id: "weekly", title: "Every Week", detail: "A look back on the day and time you pick.", symbol: "calendar",
                control: .weekdayAndTime, requestIDs: ["weekly-look-back"],
                standing: {
                    [
                        NoticeContent.standing(
                            "weekly-look-back", kind: "weekly", body: "Look back at this week's results.",
                            trigger: NoticePlan.weekly(weekday: $0.weekday, minute: $0.weeklyMinute), repeats: true)
                    ]
                }),
            NoticeKind(
                id: "once", title: "At a Time", detail: "One reminder, on the day and time you pick.", symbol: "clock",
                control: .dateAndTime, requestIDs: ["once-reminder"],
                standing: { settings in
                    // A time that has passed schedules nothing. The screen says so, and a new time starts it again.
                    guard let date = settings.onceAt, date > .now else { return [] }
                    return [
                        NoticeContent.standing(
                            "once-reminder", kind: "once", body: "The time you picked has come.",
                            trigger: NoticePlan.once(date), repeats: false)
                    ]
                }),
            NoticeKind(
                id: "later", title: "A While After a Result", detail: "A nudge some minutes after a result finishes, if you have not come back.",
                symbol: "hourglass", control: .minutes, requestIDs: ["later"], waitsForAnEvent: true, quietWhileOpen: true),
        ]
        #if SENSORS && os(iOS)
        // Needs the location sensor in product.json, which brings the purpose string the permission prompt shows.
        if Sensor.all.contains(where: { $0.id == "location" }) {
            kinds.append(
                NoticeKind(
                    id: "place", title: "At a Place", detail: "When you arrive at or leave the place you set.",
                    symbol: "mappin.and.ellipse", control: .place, requestIDs: PlaceTrigger.ids,
                    standing: { settings in settings.place.map { PlaceTrigger.requests(for: $0) } ?? [] }))
        }
        #endif
        kinds += [
            NoticeKind(
                id: "finished", title: "When a Result Is Ready", detail: "Only while you are away from the app.", symbol: "tray.full",
                control: .none, quietWhileOpen: true),
            NoticeKind(
                id: "failed", title: "When Something Goes Wrong",
                detail: "Only while you are away. It can come through a Focus when you allow that in Settings.",
                symbol: "exclamationmark.triangle", control: .none, quietWhileOpen: true),
        ]
        return kinds
    }()

    static func find(_ id: String?) -> NoticeKind? { all.first { $0.id == id } }
}

/// How the notification for a finished result looks and acts. Each style is its own switch, and several can be on at once:
/// they change the one notification `When a Result Is Ready` posts, and a style alone posts nothing.
struct NoticeStyle: Identifiable {
    let id: String
    let title: LocalizedStringResource
    let detail: LocalizedStringResource
    let symbol: String

    static let all: [NoticeStyle] = {
        var styles = [
            NoticeStyle(id: "picture", title: "A Picture and a Sound", detail: "The app's picture comes with it, and the system's sound.", symbol: "photo"),
            NoticeStyle(
                id: "buttons", title: "Buttons", detail: "Done, and Remind Me in 10 Minutes. They work without opening the app.",
                symbol: "rectangle.and.hand.point.up.left"),
            NoticeStyle(
                id: "reply", title: "A Reply Field", detail: "Give the result a name from the notification. This opens the app.", symbol: "text.bubble"),
            NoticeStyle(id: "thread", title: "Stacked Together", detail: "Results that finish while you are away share one stack.", symbol: "square.stack"),
            NoticeStyle(
                id: "summary", title: "Quiet, for the Summary", detail: "They wait for your scheduled summary and never make a sound.",
                symbol: "tray.and.arrow.down"),
            NoticeStyle(id: "badge", title: "A Count on the App Icon", detail: "How many results finished while you were away.", symbol: "app.badge"),
        ]
        #if os(iOS)
        styles.append(
            NoticeStyle(
                id: "person", title: "In the Style of a Message",
                detail: "Shows a sender's name and picture. Use it only for messages from a person, and only when the app has Apple's capability.",
                symbol: "person.crop.circle"))
        #endif
        return styles
    }()
}
#endif
