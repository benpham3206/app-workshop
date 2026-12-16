# Notification service extension module

Use when a remote notification needs work on the device before the person sees it: a picture downloaded from an address in the payload, a sound, or text the server sent encrypted. A local notification does not need it, because the app builds those itself. Select the `notifications` module with the `apns` option too: the app registers with Apple there.

## What the starter gives you

Selecting this module adds a target, `NotificationService`, copied from the widgets target's shape: its own folder, its own Info.plist, and the same platforms as the app. `NotificationService/NotificationService.swift` downloads the picture named under `media-url` in the payload and attaches it. It fetches only an https address, adds no words of its own, and delivers the notification as the server sent it when the download is late or fails.

The system calls the extension only for a payload whose `aps` holds `"mutable-content": 1`.

## What you decide

- What the extension changes. Edit `NotificationService.swift`.
- Which addresses it may fetch.
- What it does at the time limit. The starter delivers what it has.

## Limits

The system gives the extension a short time and then asks for what it has. The length of that time is not confirmed here, and no code depends on it.

Not run: the extension compiled and has not been tried on a device or a simulator, and no push was sent to it.

Source checked 2026-12-15: the UserNotifications interface in the iOS 27.3 SDK; [Modifying content in newly delivered notifications](https://developer.apple.com/documentation/usernotifications/modifying-content-in-newly-delivered-notifications).
