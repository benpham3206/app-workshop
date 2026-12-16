#if MODULE_NOTIFICATIONS
#if os(iOS)
import Intents
import UserNotifications

/// A notification in the style of a message: a sender's name and picture beside the text.
///
/// Apple's "Implementing communication notifications" page (read 2026-12-15) builds an `INSendMessageIntent` with an
/// `INPerson` for the sender, and gives it to `UNNotificationContent.updating(from:)`. The app needs Apple's Communication
/// Notifications capability, and Apple says to add `INSendMessageIntent` to `NSUserActivityTypes`. Use it only for
/// messages from a person. Here the sender is the app, which stands in for the person in your product.
///
/// Without the capability `updating(from:)` throws, and the notification goes out in its usual style: nothing is lost.
enum CommunicationStyle {
    static func apply(to content: UNMutableNotificationContent) -> UNMutableNotificationContent {
        let image = NoticeContent.pictureData().map { INImage(imageData: $0) }
        let sender = INPerson(
            personHandle: INPersonHandle(value: "results", type: .unknown), nameComponents: nil, displayName: Product.name,
            image: image, contactIdentifier: nil, customIdentifier: "results")
        let intent = INSendMessageIntent(
            recipients: nil, outgoingMessageType: .outgoingMessageText, content: content.body, speakableGroupName: nil,
            conversationIdentifier: NoticeContent.threadID, serviceName: nil, sender: sender, attachments: nil)
        let interaction = INInteraction(intent: intent, response: nil)
        interaction.direction = .incoming
        interaction.donate(completion: nil)
        guard let updated = try? content.updating(from: intent), let copy = updated.mutableCopy() as? UNMutableNotificationContent
        else { return content }
        return copy
    }
}
#endif
#endif
