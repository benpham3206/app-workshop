#if MODULE_NOTIFICATIONS
import Foundation
import Testing
import UserNotifications

@testable import {{TEST_HOST_NAME}}

/// What a person would lose: their words on a locked screen, a reminder they asked for, and a clean slate after Erase Everything.
struct NoticesTests {
    /// A center that remembers what it was asked, so the owner runs without the system's.
    final class FakeCenter: NoticeCenter {
        var state = NoticeStatus.allowed
        var added: [UNNotificationRequest] = []
        var erasedPending = false
        var erasedDelivered = false
        var badge: Int?

        func status() async -> NoticeStatus { state }
        func ask(quietly: Bool) async -> Bool {
            state = .allowed
            return true
        }
        func add(_ request: UNNotificationRequest) async throws { added.append(request) }
        func pending() async -> [UNNotificationRequest] { added }
        func removePending(_ ids: [String]) { added.removeAll { ids.contains($0.identifier) } }
        func removeAllPending() {
            erasedPending = true
            added = []
        }
        func removeDelivered(_ ids: [String]) {}
        func removeAllDelivered() { erasedDelivered = true }
        func delivered() async -> [UNNotification] { [] }
        func setBadge(_ count: Int) async { badge = count }
        func timeSensitive() async -> Bool { false }
    }

    private func owner(_ center: FakeCenter) -> Notifier {
        let suite = "notices-tests-\(UUID().uuidString)"
        return Notifier(center: center, defaults: UserDefaults(suiteName: suite)!)
    }

    @Test func aLockedScreenShowsNoWordsOfTheirsUntilTheyAllowIt() {
        let entry = Entry(title: "Call the clinic about Mum")
        let hidden = NoticeContent.finished(entry, settings: NoticeSettings(), away: 1).content
        #expect(!hidden.body.contains("clinic"))
        #expect(hidden.userInfo.values.compactMap { $0 as? String }.allSatisfy { !$0.contains("clinic") })

        var allowed = NoticeSettings()
        allowed.showsNames = true
        #expect(NoticeContent.finished(entry, settings: allowed, away: 1).content.body == entry.title)
    }

    /// The system wakes a closed app for a button, and no window has read the permission yet.
    @Test func remindMeIsKeptWhenTheAppWasClosed() async {
        let center = FakeCenter()
        let notifier = owner(center)

        await notifier.answer(NoticeAnswer(action: "later", request: "finished-1", entry: UUID().uuidString, text: nil))
        #expect(center.added.map(\.identifier) == ["later"])

        await notifier.update { $0.turn("later", on: true) }
        await notifier.clockChanged()
        #expect(center.added.map(\.identifier) == ["later"], "a new time zone took away a reminder that was waiting")
    }

    @Test func eraseEmptiesTheScheduleTheScreenAndTheIcon() async {
        let center = FakeCenter()
        let notifier = owner(center)
        await notifier.update { $0.turn("weekly", on: true) }
        #expect(center.added.count == 1)

        await notifier.erase()

        #expect(center.erasedPending && center.erasedDelivered)
        #expect(center.badge == 0)
        #expect(notifier.settings == NoticeSettings())
    }
}
#endif
