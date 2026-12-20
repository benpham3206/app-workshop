#if MODULE_NOTIFICATIONS
import Foundation

/// What the person chose on the notifications screen, read from and written to UserDefaults.
///
/// The daily reminder keeps its two keys from the first version of this module, so a person who has it on keeps it on.
/// Everything else is in the keys `Store.notifications` lists.
nonisolated struct NoticeSettings: Equatable {
    /// The ids of the kinds and styles that are on.
    var on: Set<String> = []
    /// Minutes after midnight.
    var dailyMinute = 9 * 60
    /// 1 is Sunday, as `Calendar` counts.
    var weekday = 2
    var weeklyMinute = 18 * 60
    var onceAt: Date?
    var delayMinutes = 30
    /// Whether a locked screen may show the title of a result. Off until the person allows it.
    var showsNames = false
    /// Whether the first request is for quiet delivery, which needs no prompt.
    var startsQuietly = false
    /// Latitude, longitude, and radius in meters of the place the person set.
    var place: [Double]?

    init() {}

    init(_ defaults: UserDefaults) {
        on = Set(defaults.stringArray(forKey: Store.Key.noticesOn) ?? [])
        if defaults.bool(forKey: Store.Key.reminderOn) { on.insert("daily") }
        if defaults.object(forKey: Store.Key.reminderMinute) != nil {
            dailyMinute = defaults.integer(forKey: Store.Key.reminderMinute)
        }
        if defaults.object(forKey: Store.Key.noticesWeekday) != nil {
            weekday = min(max(defaults.integer(forKey: Store.Key.noticesWeekday), 1), 7)
        }
        if defaults.object(forKey: Store.Key.noticesWeeklyMinute) != nil {
            weeklyMinute = defaults.integer(forKey: Store.Key.noticesWeeklyMinute)
        }
        onceAt = defaults.object(forKey: Store.Key.noticesOnceAt) as? Date
        if defaults.object(forKey: Store.Key.noticesDelay) != nil {
            delayMinutes = max(defaults.integer(forKey: Store.Key.noticesDelay), 1)
        }
        showsNames = defaults.bool(forKey: Store.Key.noticesShowNames)
        startsQuietly = defaults.bool(forKey: Store.Key.noticesQuiet)
        let saved = defaults.array(forKey: Store.Key.noticesPlace) as? [Double]
        place = saved?.count == 3 ? saved : nil
    }

    func write(to defaults: UserDefaults) {
        defaults.set(on.subtracting(["daily"]).sorted(), forKey: Store.Key.noticesOn)
        defaults.set(on.contains("daily"), forKey: Store.Key.reminderOn)
        defaults.set(dailyMinute, forKey: Store.Key.reminderMinute)
        defaults.set(weekday, forKey: Store.Key.noticesWeekday)
        defaults.set(weeklyMinute, forKey: Store.Key.noticesWeeklyMinute)
        defaults.set(onceAt, forKey: Store.Key.noticesOnceAt)
        defaults.set(delayMinutes, forKey: Store.Key.noticesDelay)
        defaults.set(showsNames, forKey: Store.Key.noticesShowNames)
        defaults.set(startsQuietly, forKey: Store.Key.noticesQuiet)
        defaults.set(place, forKey: Store.Key.noticesPlace)
    }

    func isOn(_ id: String) -> Bool { on.contains(id) }

    mutating func turn(_ id: String, on isOn: Bool) {
        if isOn { on.insert(id) } else { on.remove(id) }
    }
}
#endif
