#if MODULE_NOTIFICATIONS
import UserNotifications

/// What a tap or a button said, as plain values that can cross to the main actor.
nonisolated struct NoticeAnswer: Sendable, Equatable {
    /// The action's id: the default tap, a button, the reply field, or a dismissal.
    let action: String
    /// The id of the notification the person answered.
    let request: String
    /// The result it names, as a UUID string.
    let entry: String?
    /// What the person typed in a reply field.
    let text: String?
}

nonisolated extension NoticeAnswer {
    init(_ response: UNNotificationResponse) {
        self.init(
            action: response.actionIdentifier, request: response.notification.request.identifier,
            entry: response.notification.request.content.userInfo["entry"] as? String,
            text: (response as? UNTextInputNotificationResponse)?.userText)
    }
}

/// The center's delegate. It is set as the app starts, so a tap that launched the app finds it.
///
/// While the app is on screen, a notification about what the person is looking at stays quiet and every other one shows
/// as a banner without a sound. A tap or a button goes to `Notifier.answer`, which does the work.
nonisolated final class NoticeResponder: NSObject, UNUserNotificationCenterDelegate {
    func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        let kind = notification.request.content.userInfo["kind"] as? String
        return await MainActor.run { NoticePlan.shownWhileOpen(quiet: NoticeKind.find(kind)?.quietWhileOpen ?? false) }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let answer = NoticeAnswer(response)
        await Notifier.shared.answer(answer)
    }
}
#endif
