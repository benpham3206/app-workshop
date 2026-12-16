# Notification content extension module

Use when a notification deserves a view of its own: the picture large when the person presses and holds the notification. Select the `notifications` module too: it sets the categories this view opens for.

## What the starter gives you

Selecting this module adds a target, `NotificationContent`, copied from the widgets target's shape. `NotificationContent/NotificationViewController.swift` shows the notification's first attachment. The system draws the title, the text, and the buttons below it, because the Info.plist leaves the default content showing. The view draws no words of its own, so a notification that hides its words on the Lock Screen still hides them.

The Info.plist lists the four categories the notifications module sets for a finished result. Add a category there when you add one.

## What you decide

- What the view shows that the system's own does not.
- Whether the default words stay. Set `UNNotificationExtensionDefaultContentHidden` to true to draw all of it yourself.
- The shape of the view. `UNNotificationExtensionInitialContentSizeRatio` sets its height as a share of its width.

## Limits

The extension names its principal class in the Info.plist. Apple's own template uses a storyboard instead. Both are named in the extension's documentation, and the principal class has not been tried here.

Not run: the extension compiled and has not been tried on a device or a simulator.

Source checked 2026-12-15: the UserNotificationsUI interface in the iOS 27.3 and macOS 27.3 SDKs; [Customizing the appearance of notifications](https://developer.apple.com/documentation/usernotificationsui/customizing-the-appearance-of-notifications).
