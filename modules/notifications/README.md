# Notifications module

Use when an event is valuable enough to interrupt the person. State the event, why now matters, and what tapping the notification opens. Keep the app useful when notification permission is denied or later revoked.

## What the starter gives you

Selecting this module adds a Notifications row to Settings. It opens one screen with a switch for each kind, in plain words, and nothing is on until the person turns it on.

- **At a time:** every day, every week, or once.
- **After a delay:** a reminder some minutes from now.
- **Arriving at or leaving a place:** only when the product uses the location sensor, and only on iPhone and iPad.
- **A finished result and a failed one:** the two examples tied to the app's own results. The finished one can carry a picture, buttons, a reply field, a thread, a summary level, the app icon badge, a quiet first delivery, and the sender's picture in the message style. The failed one is time sensitive.
- **Lock Screen words:** the notification says "A result is ready." The title of the result appears only after the person allows it.

The permission prompt appears when the first switch turns on, and never at launch. After a no, the screen says how to allow it in Settings, and the app goes on working.

A tap opens the result it names, including when the app was closed. A result that has since been deleted shows "That result is gone." The Done and Remind Me in 10 Minutes buttons work without opening the app. The reply field opens the app and renames the result.

While the app is open, the delay, finished, and failed notifications stay quiet, because the screen already shows what they say. The ones set for a time still appear.

Everything is owned by `App/Notifications/Notifier.swift`. A kind is a case in `NoticeKind`, with its words in `NoticeContent.swift` and its time in `NoticePlan.swift`. Add a case, a builder, and a switch row, and the rest follows. A person who turned on the old daily reminder keeps it, at the same time.

Erase Everything removes every pending and every delivered notification.

### Limits

The system keeps 64 pending local notifications for an app. When more are asked for, the app keeps the repeating ones first, then the soonest of the rest, and drops the later ones. The test `NoticesTests` checks that order.

A daily 9:00 stays 9:00 when the time zone or daylight saving changes. The schedule stores hour and minute, not a moment, and the app sets it again when the system tells it the time zone changed.

### Focus filter

`FocusFilter.swift` adds a Focus filter. In Settings, then Focus, the person can choose to hear only finished results in a Focus.

### Server notifications

Choose the `apns` option to register with Apple, keep the token fresh, and answer a silent push. No server is built here. A server needs:

1. A paid Apple Developer Program account, and the Push Notifications capability on the app. App Store delivery needs both.
2. An APNs authentication key from your account, kept on the server and never in the repository.
3. The key's id and your team id.
4. The device token. `Push.shared.send` is where the app gives it to your server. Write it to call yours.
5. An HTTP/2 request to Apple's host with a signed token as `authorization`, the app's bundle id as `apns-topic`, and a JSON body.
6. `apns-push-type: alert` for a visible notification, or `background` with `content-available: 1` for a silent one.
7. The sandbox host for a debug build and the production host for a release build.
8. A silent push needs Background Modes, Remote notifications, and the system may delay or skip one.
9. A token that Apple reports as no longer valid should be dropped from the server.
10. To try the app without a server, run `scripts/push.sh simulator` to send one to a booted simulator, or `scripts/push.sh apple` with your key. Run it with no arguments for the options.

### Rich notifications

Two further modules add a target each, only when chosen: `notification-service` changes a notification before it shows, such as downloading a picture named in the payload, and `notification-content` draws a custom view when the notification is opened.

### Critical alerts

A critical alert rings through Silent and every Focus. Apple gives that only to apps that ask in writing and are approved, such as medical or safety apps. The starter has no code for it, and nothing in it claims the permission. If Apple approves your app, the entitlement and the request option come after that.

## What you decide

- The event, why now matters, and what a tap opens.
- Which kinds your app needs. Delete the cases it does not.
- The words on the Lock Screen. The starter shows none of the person's words unless they allow it.
- What a button does, and what a reply is for.
- Whether anything is time sensitive. That setting needs the Time Sensitive Notifications capability.
- Whether the app needs the message style. That one needs the Communication Notifications capability and an `INSendMessageIntent` entry under `NSUserActivityTypes` in the Info.plist.
- Which notifications to keep past the limit of 64.

## Not confirmed

These are from forum posts or the interface alone. No code depends on them.

- The 64-notification limit comes from an Apple engineer's forum answer. Which ones the system drops past it is disputed, so the app trims first.
- The Time Sensitive entitlement name, `com.apple.developer.usernotifications.time-sensitive`, from a forum post. The capability can be added in Xcode.
- The Communication Notifications entitlement name.
- The sandbox host `api.sandbox.push.apple.com`. Older Apple pages say `api.development.push.apple.com`. `APNS_HOST` overrides it in `push.sh`.
- Whether the system moves a pending daily notification itself when the time zone changes. The app sets it again either way.
- Whether a Focus filter predicate matches on a device.

Not run: none of this has run on a device or a simulator. Delivery, a tap from a closed app, the Focus filter, the message style, a place trigger, and a push to Apple need one. The code was compiled for iOS and macOS, and the tests run on the Mac.

Source checked 2026-09-25: [User Notifications](https://developer.apple.com/documentation/usernotifications), [asking permission](https://developer.apple.com/documentation/usernotifications/asking-permission-to-use-notifications). Checked 2026-12-15: the UserNotifications, UserNotificationsUI, Intents, and AppIntents interfaces in the iOS 27.3 and macOS 27.3 SDKs.

## Build vs. buy

| Option | Choose when | Tradeoff |
| --- | --- | --- |
| UserNotifications and direct APNs (default) | A local notification or focused remote event serves the job. | No campaign vendor; a remote push still needs an APNs provider. |
| OneSignal | A named need for campaign segmentation or multiple messaging channels. | Shares tokens and event data with a vendor; price, binary license, privacy manifest, and exit path are unverified here—verify before adopting. |

Apple source: [User Notifications](https://developer.apple.com/documentation/usernotifications) (checked 2026-09-27).
