#if MODULE_NOTIFICATION_SERVICE
import UniformTypeIdentifiers
import UserNotifications

/// Changes a remote notification after it reaches the device and before the person sees it.
///
/// This one downloads the picture a payload names under `media-url` and attaches it. The system gives the
/// extension a short time. If the download is late or fails, the notification shows as sent, without the picture.
/// Only an https address is fetched, and the extension adds no words of its own, so what the Lock Screen shows is what the
/// server sent. The payload must say `"mutable-content": 1` in `aps`, or the system does not call the extension.
/// Change `changed(_:)` to do something else to the content, such as decrypt a body the server sent encrypted.
///
/// Not run: this was compiled and has not been tried on a device.
nonisolated final class NotificationService: UNNotificationServiceExtension, @unchecked Sendable {
    private let lock = NSLock()
    private var handler: ((UNNotificationContent) -> Void)?
    private var content: UNNotificationContent?

    override func didReceive(_ request: UNNotificationRequest, withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void) {
        let copy = (request.content.mutableCopy() as? UNMutableNotificationContent) ?? UNMutableNotificationContent()
        lock.withLock {
            handler = contentHandler
            content = copy
        }
        guard let text = request.content.userInfo["media-url"] as? String, let url = URL(string: text), url.scheme == "https" else {
            return deliver()
        }
        URLSession.shared.downloadTask(with: url) { [self] file, response, _ in
            if let file, let attachment = Self.attachment(file, response) { changed { $0.attachments = [attachment] } }
            deliver()
        }.resume()
    }

    /// The time ran out: the system wants whatever there is now.
    override func serviceExtensionTimeWillExpire() {
        deliver()
    }

    /// Changes the content while the extension still holds it.
    private func changed(_ change: (UNMutableNotificationContent) -> Void) {
        lock.withLock { if let mutable = content as? UNMutableNotificationContent { change(mutable) } }
    }

    /// Hands the content to the system once, whichever of the download and the clock comes first.
    private func deliver() {
        let due = lock.withLock { () -> (send: (UNNotificationContent) -> Void, content: UNNotificationContent)? in
            defer { handler = nil }
            guard let handler, let content else { return nil }
            return (handler, content)
        }
        if let due { due.send(due.content) }
    }

    /// The file the system downloaded, moved under a name with the right ending: the system reads the kind of a
    /// picture, a sound, or a clip from the ending, and its own temporary name has none.
    private static func attachment(_ file: URL, _ response: URLResponse?) -> UNNotificationAttachment? {
        guard let kind = response?.mimeType.flatMap({ UTType(mimeType: $0) }), let ending = kind.preferredFilenameExtension else { return nil }
        let moved = file.deletingLastPathComponent().appending(path: UUID().uuidString).appendingPathExtension(ending)
        do {
            try FileManager.default.moveItem(at: file, to: moved)
            return try UNNotificationAttachment(identifier: "media", url: moved)
        } catch {
            return nil
        }
    }
}
#endif
