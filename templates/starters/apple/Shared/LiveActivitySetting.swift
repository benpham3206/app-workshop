import Foundation

/// The app's own switch for Live Activities, on until the person turns it off. It covers the task's activity and a
/// timer's countdown. The Settings app has a switch too, and either one off means neither shows.
enum LiveActivitySetting {
    static let key = Store.Key.liveActivityOn
    static var isOn: Bool { Storage.standard.defaults.object(forKey: key) as? Bool ?? true }
}
