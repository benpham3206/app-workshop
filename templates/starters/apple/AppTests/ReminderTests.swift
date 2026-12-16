#if MODULE_NOTIFICATIONS
import Foundation
import Testing
import UserNotifications

@testable import {{TEST_HOST_NAME}}

/// The reminder's request: one id, the chosen time, every day, and nothing private on a locked screen.
struct ReminderTests {
    @Test func theRequestRepeatsDailyAtTheChosenMinute() throws {
        let request = Reminder.request(minute: 7 * 60 + 45)
        let trigger = try #require(request.trigger as? UNCalendarNotificationTrigger)
        #expect(trigger.dateComponents.hour == 7)
        #expect(trigger.dateComponents.minute == 45)
        #expect(trigger.repeats)
    }

    @Test func everyScheduleUsesOneIdSoANewTimeReplacesTheOld() {
        #expect(Reminder.request(minute: 60).identifier == Reminder.request(minute: 600).identifier)
    }

    @Test func theTextIsTheProductNameAndAFixedLine() {
        let content = Reminder.content()
        #expect(content.title == Product.name)
        #expect(!content.body.isEmpty)
    }
}
#endif
