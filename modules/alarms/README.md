# Alarms module

Use when a person needs the phone to get their attention at a time, even when it is silent or a Focus is on: a kitchen timer, a wake-up, the end of a set. A notification cannot do that. An alarm can, and the person decides each one.

## What the starter gives you

Selecting this module adds a Timer and Alarm row to Settings on iPhone and iPad. It opens a screen with:

- A timer of a length the person picks. It remembers the last length.
- An alarm at a time, once or every day.
- The ones that are running, each with the controls its state allows: pause, resume, stop, and cancel.
- A label the person can add. The Lock Screen shows it only when they turn on the switch under it. Until then it says "Timer" or "Alarm".

`Widgets/AlarmLiveActivity.swift` draws the countdown on the Lock Screen and in the Dynamic Island. AlarmKit needs it: without a Live Activity the countdown is not shown. The system draws the pause, resume, stop, and repeat buttons from the names in `AlarmShelf.attributes`.

AlarmKit asks for permission the first time the person starts a timer or an alarm, and never at launch. The prompt shows the sentence in `NSAlarmKitUsageDescription`, which the module's contract puts in the Info.plist. Change that sentence to say what your product rings for. After a no, the screen says how to allow it, and the app works the same without alarms.

The system holds a limited number of alarms for an app. When the app is at it, the screen says so and asks the person to cancel one.

Erase Everything cancels every timer and alarm the app set. The app saves only two preferences: the last timer length and the label switch.

## What you decide

- What a timer or an alarm is for in your product, and where it starts. The starter puts it in Settings so it works at once. A result might start one directly.
- The sentence in the permission prompt.
- The words on the Lock Screen. The starter shows none of the person's words unless they allow it.
- What the buttons do. The starter lets the person pause and resume a timer, repeat it, and stop an alarm.

## Limits

AlarmKit is in the iOS and iPadOS SDK. The macOS, watchOS, and visionOS SDKs have none (checked in the Xcode 27.3 SDKs, 2026-12-15), so the module's files build to nothing there. The iOS 26.1 SDK changed the alert's initializer, so the starter branches on `#available(iOS 26.1, *)`.

Not confirmed: whether a provisioning profile needs an AlarmKit entitlement. Apple's page names only the Info.plist key. A forum thread asks about an entitlement and has no answer from Apple. Nothing here depends on one.

Not run: the alarms were compiled for iOS and not run on a device or a simulator. Ringing through Silent and a Focus, the Lock Screen countdown, and the Dynamic Island need a device.

Sources checked 2026-12-15: [Scheduling an alarm with AlarmKit](https://developer.apple.com/documentation/alarmkit/scheduling-an-alarm-with-alarmkit), [Wake up to the AlarmKit API](https://developer.apple.com/videos/play/wwdc2025/230/), the AlarmKit interface in the iOS 27.3 SDK.
