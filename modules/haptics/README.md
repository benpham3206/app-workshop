# Haptics module

Use when a person's touch should be answered by a feel as well as a picture: a control that moves, a drag that snaps, a limit that is reached, a result that lands, a failure. A haptic here confirms a change the person can already see. It is never the only sign of that change, and the app works the same with System Haptics off or on a device with no haptic motor.

## What the starter gives you

Selecting this module adds these to the iPhone, iPad, Mac, and Apple Watch app:

- `Shared/Haptics.swift`. `Haptic` names every `SensoryFeedback` the SDK has, by the moment it marks, and `.haptic(.snapped, trigger: position)` plays one on the frame the trigger changes. `Haptic.use` says in a line when Apple's page uses it, and `Haptic.plays` says which platforms play it.
- `App/HapticPatterns.swift` and six files in `App/Haptics`. The patterns are heartbeat, ramp, texture, roll, thud, and celebration, written in Apple's AHAP format so you can edit them. Thud and celebration have a sound, made by `AudioContinuous` events, so no audio file ships. `HapticEngine` starts when a haptic is wanted, stops by itself when idle (`isAutoShutdownEnabled`), starts again after a stop or a reset, and plays nothing on a device with no haptic motor. Set `HapticEngine.playsSound` to false for no sound. The engine asks the shared audio session for the `ambient` category, so a sound follows the Silent switch and mixes with other audio. Change that line if your app plays audio of its own.
- `App/HapticControls.swift`. `.hapticSlider(value:in:ticks:)` gives a `Slider` a tick at each detent, a texture under the thumb that follows its speed, and a soft stop at each end. `HapticDial` is a dial that turns through 270 degrees and ticks at each detent. VoiceOver and Switch Control see a slider, and the arrow keys turn it.
- `App/HapticsSettings.swift`. A Haptics section in Settings with a strength slider from Off to Full, which uses `.hapticSlider`. Strength scales an impact and the app's own patterns, and for every other system haptic it is on or off. `resultFeedback` follows it too, so a person who sets it to Off silences the starter's two haptics. It is kept as the `haptics` store, so Export Your Data and Erase Everything cover it.
- `App/HapticsGallery.swift`, in Debug builds only, opened from the Haptics section of Settings. Each haptic plays on a tap with its name, when to use it, and where it plays. It also has the dial, the slider, a square that plays Snapped over gridlines, and a strip under Ramp and Texture that you drag.

The starter still plays a haptic for two results, the work landing and the work failing, and for nothing else. `resultFeedback` in `Shared/EntryViews.swift` says why. Keep that restraint.

## Where a haptic belongs and where it is noise

Apple's Playing haptics page (read 2026-12-15) asks for these:

- "Use system-provided haptic patterns according to their documented meanings." A pattern whose use case does not fit means something else to people, so use a generic one or make your own.
- "Use haptics consistently throughout your app or game." A haptic that does not reinforce a cause and its effect "can be confusing and seem gratuitous". Do not play one pattern for a failure and for a success.
- "Avoid overusing haptics." One that feels right now and then "can become tiresome when it plays frequently".
- "Often, the best haptic experience is one that people may not be conscious of, but miss when it's turned off."
- "In most apps, prefer playing short haptics that complement discrete events." Long ones "can dilute the meaning of the feedback".
- "Make haptics optional." Let people turn them off or mute them.
- Do not let a haptic disturb the camera, the gyroscope, or the microphone.

So a haptic belongs on a result a person cares about, a control that moves through steps, a drag that snaps to something, and a limit that is reached. It is noise on every tap, on scrolling, on opening a screen, on anything that repeats faster than a person can count, and on a change that nothing on screen shows.

## Which platform plays what

Apple's page for each feedback names the platforms that play it (SwiftUI `SensoryFeedback`, read 2026-12-15). `Haptic.plays` holds the same table.

| Moment | Plays on |
| --- | --- |
| succeeded, warned, failed, picked, bumped (every weight and flexibility) | iOS, watchOS |
| snapped | iOS, macOS |
| pathCompleted | iOS |
| levelChanged | macOS |
| rose, fell | watchOS, visionOS |
| started, stopped | watchOS |
| switchedOn, switchedOff, reachedMinimum, reachedMaximum, every press and release | visionOS only |

visionOS is not a platform of this starter, so the last row plays nothing here. The gallery says so on each of those rows. The Human Interface Guidelines say a Mac plays three patterns on a Force Touch trackpad (alignment, level change, and generic), and Apple Watch plays its own set.

### What is new in iOS 27

Nothing, in the haptic APIs of the iOS 27.3 SDK. No feedback in the SwiftUI interfaces of the iOS, macOS, and watchOS SDKs, and none in the UIKit, Core Haptics, or Game Controller headers, has an availability of 27 (checked 2026-12-15). `selection(_:)`, `press(_:)`, and `release(_:)` came in 26, `pathComplete` in 17.5, and the others in 17. The starter's floor is iOS 26, so none needs an availability check.

### iPad, Apple Pencil Pro, and trackpads

An iPad has no haptic motor. Apple's Core Haptics page (read 2026-12-15) lists iPad among the devices that do not support haptic feedback, so the custom patterns play nothing there. Apple's Playing haptics page says "Apple Pencil Pro and some trackpads can provide haptic feedback when connected to certain iPad models". Apple's Apple Pencil article says canvas feedback gives "a tactile response" on an Apple Pencil Pro with a compatible iPad, and that article is the only place that names `UICanvasFeedbackGenerator`. Which API a trackpad on an iPad answers to is not confirmed, and nothing in this module depends on it.

## What you decide

- Which moments of your app get a haptic and which stay quiet. Write each one down with the change on screen it lands on.
- The feel of any pattern of your own, and whether it plays a sound.
- Where a person turns haptics down or off.
- What a device with no haptic motor shows in place of a haptic. The change on screen has to be enough alone.

The dial has no place in the starter's own screens, because the starter has no value that goes round. Only the gallery shows it. Use it where a value does.

Test the strength setting at its lowest, a device with no haptic motor, Apple Watch, and a haptic that lands during VoiceOver speech. Whether a pattern feels right needs an iPhone in the hand, and no simulator plays one. Nothing in this module has been felt on a device yet, so tune every pattern by hand. Not confirmed: whether Core Haptics follows the System Haptics setting, the longest a continuous event may run (the live patterns are 20 seconds), and whether the system's own slider plays a haptic on a continuous range.

Sources checked 2026-12-15: [Playing haptics](https://developer.apple.com/design/human-interface-guidelines/playing-haptics), [SensoryFeedback](https://developer.apple.com/documentation/swiftui/sensoryfeedback), [Preparing your app to play haptics](https://developer.apple.com/documentation/corehaptics/preparing-your-app-to-play-haptics), [Playing haptic feedback in your app](https://developer.apple.com/documentation/applepencil/playing-haptic-feedback-in-your-app).
