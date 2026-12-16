#if MODULE_NOTIFICATIONS
import Foundation
import Testing
import UserNotifications

@testable import {{TEST_HOST_NAME}}

/// The notifications owner's decisions: what a locked screen says, what survives the system's limit, where a tap goes,
/// and that a person who says no keeps a working app and a clean slate.
struct NoticesTests {
    /// A center that remembers what it was asked, so the owner runs without the system's.
    final class FakeCenter: NoticeCenter {
        var state = NoticeStatus.allowed
        var added: [UNNotificationRequest] = []
        var erasedPending = false
        var erasedDelivered = false
        var badge: Int?

        func status() async -> NoticeStatus { state }
        func ask(quietly: Bool) async -> Bool { state = .allowed; return true }
        func add(_ request: UNNotificationRequest) async throws { added.append(request) }
        func pending() async -> [UNNotificationRequest] { added }
        func removePending(_ ids: [String]) { added.removeAll { ids.contains($0.identifier) } }
        func removeAllPending() { erasedPending = true; added = [] }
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

    @Test func pastTheLimitTheStandingOnesStayAndThenTheSoonest() {
        let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let standing = (0..<3).map { NoticePlan.Pending(id: "s\($0)", kind: "daily", fires: nil, isStanding: true) }
        let later = (0..<70).map {
            NoticePlan.Pending(id: "n\($0)", kind: "later", fires: now.addingTimeInterval(Double(70 - $0) * 60), isStanding: false)
        }

        let result = NoticePlan.trim(later + standing)

        #expect(result.kept.count == NoticePlan.limit)
        #expect(standing.allSatisfy { result.kept.contains($0) })
        // The soonest of the rest stay: n69 fires in a minute, n0 in seventy.
        #expect(result.kept.contains { $0.id == "n69" })
        #expect(result.dropped.contains { $0.id == "n0" })
    }

    @Test func aTimeIsAskedForOnTheWallClockSoNineStaysNine() {
        for components in [NoticePlan.daily(minute: 9 * 60), NoticePlan.weekly(weekday: 2, minute: 9 * 60)] {
            #expect(components.hour == 9 && components.minute == 0)
            #expect(components.timeZone == nil && components.calendar == nil)
        }
        #expect(NoticePlan.weekly(weekday: 2, minute: 0).weekday == 2)
    }

    @Test func aTapOnAResultThatIsGoneSaysSoAndOneThatIsThereOpensIt() {
        let there = UUID()
        let exists: (UUID) -> Bool = { $0 == there }

        #expect(NoticePlan.route(entry: there.uuidString, exists: exists) == .open(there))
        #expect(NoticePlan.route(entry: UUID().uuidString, exists: exists) == .gone)
        #expect(NoticePlan.route(entry: nil, exists: exists) == .nothing)
    }

    @Test func saysNoKeepsTheChoicesAndSchedulesNothing() async {
        let center = FakeCenter()
        center.state = .denied
        let notifier = owner(center)

        await notifier.update { $0.turn("weekly", on: true) }

        #expect(notifier.settings.isOn("weekly"))
        #expect(center.added.isEmpty)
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
