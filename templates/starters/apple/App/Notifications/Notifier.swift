#if MODULE_NOTIFICATIONS
import SwiftUI
import UserNotifications
import os

/// Where the app stands with notifications.
enum NoticeStatus: Equatable {
    /// Not read yet.
    case unknown
    /// The person was never asked. The first switch they turn on asks.
    case notAsked
    case allowed
    /// Delivered quietly, to Notification Center only, until the person keeps or turns them off.
    case quiet
    case denied

    var delivers: Bool { self == .allowed || self == .quiet }
}

/// The notification center as the owner uses it. The system's center is one, and a test makes another.
protocol NoticeCenter {
    func status() async -> NoticeStatus
    /// Asks. A quiet request (`provisional`) shows no prompt.
    func ask(quietly: Bool) async -> Bool
    func add(_ request: UNNotificationRequest) async throws
    func pending() async -> [UNNotificationRequest]
    func removePending(_ ids: [String])
    func removeAllPending()
    func removeDelivered(_ ids: [String])
    func removeAllDelivered()
    func delivered() async -> [UNNotification]
    func setBadge(_ count: Int) async
    /// Whether the app has Apple's time sensitive capability. Nil until the system says.
    func timeSensitive() async -> Bool
}

struct SystemNoticeCenter: NoticeCenter {
    private var center: UNUserNotificationCenter { .current() }

    func status() async -> NoticeStatus {
        switch await center.notificationSettings().authorizationStatus {
        case .notDetermined: .notAsked
        case .denied: .denied
        case .provisional: .quiet
        default: .allowed
        }
    }

    func ask(quietly: Bool) async -> Bool {
        (try? await center.requestAuthorization(options: quietly ? [.alert, .sound, .badge, .provisional] : [.alert, .sound, .badge])) ?? false
    }

    func add(_ request: UNNotificationRequest) async throws { try await center.add(request) }
    func pending() async -> [UNNotificationRequest] { await center.pendingNotificationRequests() }
    func removePending(_ ids: [String]) { center.removePendingNotificationRequests(withIdentifiers: ids) }
    func removeAllPending() { center.removeAllPendingNotificationRequests() }
    func removeDelivered(_ ids: [String]) { center.removeDeliveredNotifications(withIdentifiers: ids) }
    func removeAllDelivered() { center.removeAllDeliveredNotifications() }
    func delivered() async -> [UNNotification] { await center.deliveredNotifications() }
    func setBadge(_ count: Int) async { try? await center.setBadgeCount(count) }

    func timeSensitive() async -> Bool {
        await center.notificationSettings().timeSensitiveSetting != .notSupported
    }
}

/// Something that happened in the app that a person may want to hear about.
enum NoticeEvent {
    case finished(Entry)
    case failed
}

/// The one owner of scheduling. Every notification the app asks for goes through here, so the 64-notification limit,
/// the Lock Screen words, Erase Everything, and a tap each have one place.
///
/// The app asks for permission when the person turns the first switch on, and never at launch. When the answer is no,
/// the screen says how to allow it and everything else in the app goes on working.
@Observable
final class Notifier {
    static let shared = Notifier()

    private(set) var status = NoticeStatus.unknown
    private(set) var settings: NoticeSettings
    /// Kinds that lost a place because the system holds 64, by kind id.
    private(set) var lostPlace: [String] = []
    /// What the last tap named and the window shows once.
    var opening: UUID?
    /// A tap named a result that is gone, and the window says so.
    var goneNotice = false
    /// A reply waiting for the window, because the app was closed when it came.
    private var waitingReply: (entry: String, text: String)?
    private var waitingTap: String?
    /// False until a window comes to the front, so a result that finishes in an app the system woke is told.
    private var isActive = false
    /// Results that finished while the app was away.
    private var away: Int

    @ObservationIgnored private var lookup: ((UUID) -> Bool)?
    @ObservationIgnored private var rename: ((UUID, String) -> Void)?
    @ObservationIgnored private let center: any NoticeCenter
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let responder = NoticeResponder()
    private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "app", category: "notifications")

    init(center: any NoticeCenter = SystemNoticeCenter(), defaults: UserDefaults = .standard) {
        self.center = center
        self.defaults = defaults
        settings = NoticeSettings(defaults)
        away = defaults.integer(forKey: Store.Key.noticesAway)
    }

    // MARK: Starting

    /// Takes the center's delegate and registers the buttons. Call it as the app starts, so a tap that launched the app
    /// finds its answer waiting.
    func start() {
        UNUserNotificationCenter.current().delegate = responder
        UNUserNotificationCenter.current().setNotificationCategories(NoticeContent.categories)
    }

    /// Gives the owner what it needs to answer a tap and a reply. Each window may call it; they share one task.
    func attach(exists: @escaping (UUID) -> Bool, rename: @escaping (UUID, String) -> Void) {
        lookup = exists
        self.rename = rename
        if let tap = waitingTap {
            waitingTap = nil
            route(entry: tap)
        }
        if let reply = waitingReply {
            waitingReply = nil
            applyReply(entry: reply.entry, text: reply.text)
        }
    }

    // MARK: What the person chose

    func refresh() async {
        status = await center.status()
        await apply()
    }

    /// Changes a setting, saves it, and schedules again. The first switch the person turns on asks for permission.
    func update(_ change: (inout NoticeSettings) -> Void) async {
        let before = settings
        change(&settings)
        guard settings != before else { return }
        settings.write(to: defaults)
        if status == .notAsked, settings.on.count > before.on.count {
            let granted = await center.ask(quietly: settings.startsQuietly)
            status = await center.status()
            if !granted, status == .notAsked { status = .denied }
        }
        await apply()
    }

    /// Schedules what each kind that is on keeps scheduled, and takes away what a kind that is off held. Safe to call
    /// again: each request keeps one id, so it replaces its old self.
    func apply() async {
        status = await center.status()
        var asked: [UNNotificationRequest] = []
        var ids: [String] = []
        for kind in NoticeKind.all {
            let isWanted = settings.isOn(kind.id) && status.delivers
            if !isWanted || !kind.waitsForAnEvent { ids += kind.requestIDs }
            if isWanted { asked += kind.standing(settings) }
        }
        center.removePending(ids.filter { id in !asked.contains { $0.identifier == id } })
        await schedule(asked)
    }

    /// Asks the system to hold these, and keeps the number it holds within its limit. `NoticePlan.trim` says which stay.
    func schedule(_ requests: [UNNotificationRequest]) async {
        guard await delivers() else { return }
        let new = Set(requests.map(\.identifier))
        let existing = await center.pending().filter { !new.contains($0.identifier) }
        let asked = (existing + requests).map(NoticePlan.Pending.init)
        let (kept, dropped) = NoticePlan.trim(asked)
        let keptIDs = Set(kept.map(\.id))
        center.removePending(dropped.map(\.id))
        for request in requests where keptIDs.contains(request.identifier) {
            do { try await center.add(request) } catch { Self.log.error("Schedule failed. \(error.localizedDescription, privacy: .private)") }
        }
        lostPlace = Array(Set(dropped.map(\.kind))).sorted()
    }

    /// Whether a notification would reach the person. A button can wake the app with no window, before anything has read the
    /// status, and what it schedules must not be lost.
    private func delivers() async -> Bool {
        if status == .unknown { status = await center.status() }
        return status.delivers
    }

    // MARK: What happens in the app

    func happened(_ event: NoticeEvent) async {
        guard await delivers() else { return }
        switch event {
        case .finished(let entry):
            if settings.isOn("later") {
                await schedule([NoticeContent.later(minutes: settings.delayMinutes, entry: entry)])
            }
            guard !isActive, settings.isOn("finished") else { return }
            away += 1
            defaults.set(away, forKey: Store.Key.noticesAway)
            await schedule([NoticeContent.finished(entry, settings: settings, away: away)])
        case .failed:
            guard !isActive, settings.isOn("failed") else { return }
            await schedule([NoticeContent.failed(timeSensitive: await center.timeSensitive())])
        }
    }

    /// The window came to the front: what was waiting for the person is on screen now, so it goes.
    func becameActive() async {
        isActive = true
        away = 0
        defaults.removeObject(forKey: Store.Key.noticesAway)
        await center.setBadge(0)
        #if MODULE_NOTIFICATIONS_APNS
        // The token can change, so it is asked for each time the window comes forward.
        Push.shared.register()
        #endif
        center.removePending(["later"])
        let stale = await center.delivered().filter {
            ["finished", "later", "failed"].contains($0.request.content.userInfo["kind"] as? String ?? "")
        }
        center.removeDelivered(stale.map(\.request.identifier))
        await refresh()
    }

    func wentAway() { isActive = false }

    /// The zone or the clock changed, so each time is asked for again.
    func clockChanged() async { await apply() }

    // MARK: What a tap does

    func answer(_ answer: NoticeAnswer) async {
        switch answer.action {
        case "done":
            center.removeDelivered([answer.request])
        case "later":
            await schedule([NoticeContent.snoozed(entry: answer.entry)])
        case "reply":
            if let entry = answer.entry, let text = answer.text { applyReply(entry: entry, text: text) }
        case UNNotificationDismissActionIdentifier:
            break
        default:
            if let entry = answer.entry { route(entry: entry) }
        }
    }

    private func route(entry: String) {
        guard let lookup else {
            // The app was closed, and no window has asked for its results yet. The window answers once it does.
            waitingTap = entry
            return
        }
        switch NoticePlan.route(entry: entry, exists: lookup) {
        case .open(let id): opening = id
        case .gone: goneNotice = true
        case .nothing: break
        }
    }

    private func applyReply(entry: String, text: String) {
        let name = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))
        guard !name.isEmpty else { return }
        guard let rename, let id = UUID(uuidString: entry) else {
            waitingReply = (entry, name)
            return
        }
        if lookup?(id) == true { rename(id, name) } else { goneNotice = true }
    }

    // MARK: Erase Everything

    /// Every schedule, every notification on screen, and the number on the icon. The person's choices go with the keys.
    func erase() async {
        center.removeAllPending()
        center.removeAllDelivered()
        await center.setBadge(0)
        settings = NoticeSettings()
        away = 0
        waitingTap = nil
        waitingReply = nil
        lostPlace = []
    }

    /// This app's page in the system's notification settings.
    static var settingsURL: URL? { Reminder.settingsURL }
}
#endif
