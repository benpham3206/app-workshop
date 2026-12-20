#if MODULE_NOTIFICATIONS
import Foundation
import UserNotifications

/// The rules the one owner follows, written as plain functions of their inputs so a test runs them without the system's
/// notification center. Each one is a decision that can lose a person a notification or show their words to a stranger.
nonisolated enum NoticePlan {
    /// The most pending local notifications an app keeps. Apple's developer forums, read 2026-12-15, quote an engineer:
    /// "a limit of 64 for how many simultaneous notification requests can be active/pending at one time per app".
    /// Which ones the system drops past it is not confirmed: the forums disagree. So the owner never asks for more
    /// than this, and `trim` says which ones it keeps.
    static let limit = 64

    /// One notification the owner may ask the system to hold.
    struct Pending: Equatable {
        let id: String
        /// The kind that asked for it, so the screen can name the kinds that lost a place.
        let kind: String
        /// When it fires, or nil when it repeats.
        let fires: Date?
        /// A standing one is a switch the person turned on by name. There are few, so they keep their places first.
        let isStanding: Bool
    }

    /// Which notifications stay when more than `limit` are asked for: the standing ones first, then the soonest to fire.
    /// Ties keep the order given.
    static func trim(_ asked: [Pending], limit: Int = NoticePlan.limit) -> (kept: [Pending], dropped: [Pending]) {
        let ranked = asked.enumerated().sorted { first, second in
            if first.element.isStanding != second.element.isStanding { return first.element.isStanding }
            let (a, b) = (first.element.fires ?? .distantFuture, second.element.fires ?? .distantFuture)
            return a == b ? first.offset < second.offset : a < b
        }.map(\.element)
        return (Array(ranked.prefix(limit)), Array(ranked.dropFirst(limit)))
    }

    /// The words a locked screen shows. The person's own words appear only when they allowed it.
    static func body(generic: String, named name: String?, allowsNames: Bool) -> String {
        guard allowsNames, let name = name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return generic }
        return name
    }

    // A time with no calendar and no time zone is read in the zone the device is in when it fires. So 9:00 stays 9:00 after a
    // flight or a clock change. Apple's UNCalendarNotificationTrigger page says the trigger matches the components.
    // Whether the system also moves a pending one when the zone changes is not confirmed, so the owner asks again
    // when the zone changes.

    /// Every day at this many minutes after midnight.
    static func daily(minute: Int) -> DateComponents {
        DateComponents(hour: minute / 60, minute: minute % 60)
    }

    /// Every week on this weekday (1 is Sunday in the Gregorian calendar) at this many minutes after midnight.
    static func weekly(weekday: Int, minute: Int) -> DateComponents {
        DateComponents(hour: minute / 60, minute: minute % 60, weekday: weekday)
    }

    /// Once, at this day and time on the wall clock.
    static func once(_ date: Date, calendar: Calendar = .current) -> DateComponents {
        calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
    }

    /// Where a tap goes.
    enum Route: Equatable {
        /// The notification names no result: the app opens and that is all.
        case nothing
        case open(UUID)
        /// It names a result that is not there any more, and the window says so.
        case gone
    }

    static func route(entry: String?, exists: (UUID) -> Bool) -> Route {
        guard let entry else { return .nothing }
        guard let id = UUID(uuidString: entry) else { return .nothing }
        return exists(id) ? .open(id) : .gone
    }

    /// Whether to show a notification that arrives while the app is on screen. A kind that repeats the result the person
    /// is looking at stays quiet. Anything else, a push from a server included, is shown without a sound.
    static func shownWhileOpen(quiet: Bool) -> UNNotificationPresentationOptions {
        quiet ? [] : [.banner, .list]
    }
}

extension NoticePlan.Pending {
    /// What the owner needs to know about a request the system holds. A request with no `kind` is named by its id, and one
    /// that repeats counts as standing, so the daily reminder of the first version keeps its place.
    init(_ request: UNNotificationRequest) {
        let info = request.content.userInfo
        var fires: Date?
        switch request.trigger {
        case let trigger as UNTimeIntervalNotificationTrigger: fires = trigger.nextTriggerDate()
        case let trigger as UNCalendarNotificationTrigger where !trigger.repeats: fires = trigger.nextTriggerDate()
        default: fires = nil
        }
        self.init(
            id: request.identifier, kind: info["kind"] as? String ?? request.identifier, fires: fires,
            isStanding: info["standing"] as? Bool ?? (request.trigger?.repeats ?? false))
    }
}
#endif
