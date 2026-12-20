#if MODULE_NOTIFICATION_CONTENT
import SwiftUI
import UserNotifications
import UserNotificationsUI

/// The picture in the view, or nothing until a notification arrives.
struct NotificationPicture: View {
    let image: Image?

    var body: some View {
        if let image {
            image.resizable().scaledToFit().accessibilityHidden(true)
        } else {
            Color.clear.frame(height: 1)
        }
    }
}

#if os(iOS)
import UIKit

/// The view that opens when the person presses and holds a finished-result notification, or pulls it down.
///
/// It shows the notification's picture large, and the system draws the title, the text, and the buttons below it,
/// because the Info.plist leaves the default content showing. It draws no words of its own, so a notification
/// that hides its words on the Lock Screen still hides them. `UNNotificationExtensionCategory` in the
/// Info.plist lists the categories it opens for. Change that list when you add a category.
///
/// Not run: this was compiled and has not been tried on a device.
final class NotificationViewController: UIViewController, UNNotificationContentExtension {
    private let host = UIHostingController(rootView: NotificationPicture(image: nil))

    override func viewDidLoad() {
        super.viewDidLoad()
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
    }

    func didReceive(_ notification: UNNotification) {
        host.rootView = NotificationPicture(image: Self.picture(notification))
    }

    private static func picture(_ notification: UNNotification) -> Image? {
        guard let attachment = notification.request.content.attachments.first else { return nil }
        // Apple's sample asks for access to the file and reads it whether or not the system says it was needed.
        let opened = attachment.url.startAccessingSecurityScopedResource()
        defer { if opened { attachment.url.stopAccessingSecurityScopedResource() } }
        return UIImage(contentsOfFile: attachment.url.path).map(Image.init(uiImage:))
    }
}
#elseif os(macOS)
import AppKit

/// The Mac's view for a notification. It shows the same picture as the iPhone's.
final class NotificationViewController: NSViewController, UNNotificationContentExtension {
    private let host = NSHostingController(rootView: NotificationPicture(image: nil))

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 240))
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.width, .height]
        view.addSubview(host.view)
    }

    func didReceive(_ notification: UNNotification) {
        host.rootView = NotificationPicture(image: Self.picture(notification))
    }

    private static func picture(_ notification: UNNotification) -> Image? {
        guard let attachment = notification.request.content.attachments.first else { return nil }
        // Apple's sample asks for access to the file and reads it whether or not the system says it was needed.
        let opened = attachment.url.startAccessingSecurityScopedResource()
        defer { if opened { attachment.url.stopAccessingSecurityScopedResource() } }
        return NSImage(contentsOf: attachment.url).map(Image.init(nsImage:))
    }
}
#endif
#endif
