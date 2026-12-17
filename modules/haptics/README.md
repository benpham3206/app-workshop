# Haptics module

Use a haptic to mark a change the person can already see. The starter marks success and failure when work ends. The optional module keeps those moments and adds feedback a builder can put on a control, gesture, or other visible change.

## Play a moment

Use `.haptic(.snapped, trigger: position)` when a position changes. The overload with a condition lets you choose which changes count. `Shared/Haptics.swift` lists the 30 moments and when to use them. The builder can change `HapticStyle.preferred` to `.apple`. It starts at `.ours`. On iPhone the module tries Core Haptics first in Ours and uses Apple feedback if the engine cannot play. Apple mode, iPad, Mac, and Apple Watch use SwiftUI feedback for these moments.

The Haptics setting turns all module feedback off at zero. Other values scale every motor event and any tone in a custom pattern. With Apple feedback the setting scales impacts and enables the other moments. The setting belongs to the `haptics` store, which Export Your Data and Erase Everything cover.

The motor warms when a view with `.haptic` appears, when its scene becomes active, and when the Debug gallery opens. It uses automatic idle shutdown. Named patterns are cached by strength with a limit on retained patterns. The module recovers from an engine stop on the next request.

## Build a feel

The idea of composing a haptic from steps came from [web-haptics](https://github.com/lochie/web-haptics).

`App/HapticFeel.swift` defines the pieces. A builder can write `Feel.tap(0.5).then(.rest(60)).then(.tap(1))`. Times are in milliseconds. Use `then` to follow a feel, `over` to layer it, and `scaled`, `stretched`, `reversed`, or `repeated` to change it. Reversing exchanges the opening and closing fades as well as the order. Grain uses a fixed seed. Core Haptics applies intensity curves to the whole motor pattern, so a fade weakens the taps inside it too, and the strongest body sets the fade where bodies overlap. Put a tap at the start of a body, where the fade has not begun. [Parameter curves](https://developer.apple.com/documentation/corehaptics/chhapticparametercurve), read 2026-12-16.

| Part | What it changes |
| --- | --- |
| Strength | It sets how much weight a moment has. |
| Length | It sets whether a moment is brief or sustained. |
| Count | It sets how many pulses form the message. |
| Gap | It sets how long the next pulse waits. |
| Direction | It lets a sequence rise or fall. |
| Sharpness | It sets whether the motor plays a click or a thump. |
| Fade | It sets how a body arrives and dies away. |
| Grain | It separates a texture into small taps. |

The table in `App/HapticPatterns.swift` follows these rules.

- Gains rise. Losses fall. Off, fell, and stopped reverse their matching moments. Letting go reverses the slider press at a lower strength.
- No tap starts below half strength. On an iPhone 17 Pro a tap at 0.17 could not be felt, and success at 0.45 was weaker than Apple's (2026-12-16).
- Success is two crisp taps. A warning is a long, dull push and a tap after a wait.
- A touch has one pulse and an outcome has two. A failure has three uneven taps. The longer celebration starts with a climb, then a burst and thinning sparks.
- The weight scale gets stronger, longer, and duller. Rigid, solid, and soft go from a short, sharp hit to a long, dull push. Soft is the one bump with no tap in it.
- An end has a sharp tap with a short, dull body under it. The minimum has less strength. Picked uses the smallest tap because it repeats under a finger.
- A moment stays within 400 milliseconds. A pattern takes as long as the thing it stands for. Ramp and Texture loop as the gesture supplies values through `updateLive`.

Heartbeat is one beat: two dull taps, each over a body that dies away, and the second is weaker. Use `repeated` for a pulse. Thud layers a low tap over one long fall. Roll repeats one turn, each later and softer than the last. Texture uses grain. Ramp puts grain over a body and raises the grain faster as the finger raises the intensity. Only Thud and Celebration use tones. Turn them off with `HapticEngine.shared.playsSound = false`. The motor uses its own session. Tones use the ambient audio category, which follows the Silent switch and mixes with other audio. A recording or media playback keeps its session category and the motor can play on its own. [Ambient audio category](https://developer.apple.com/documentation/avfaudio/avaudiosession/category-swift.struct/ambient), read 2026-12-16.

The Debug gallery compares Ours and Apple for each moment. Its six Core Haptics patterns use iPhone hardware in either mode. The Mixer starts from any of the 30 moments, draws its shape, and copies the Swift expression for the eight controls. The slider and dial show detents and stops. The slider and the live strips also show grain during a drag.

When updating an older app, `make update` lists the six retired AHAP resources. Move any edits to those files into Swift recipes before retiring your copies.

## Where Apple feedback plays

This table follows the documented SwiftUI feedback families. On iPad a supported accessory can also provide feedback. A compatible iPad with Apple Pencil Pro can play canvas alignment feedback. A Mac can play feedback on a Force Touch trackpad. [SensoryFeedback](https://developer.apple.com/documentation/swiftui/sensoryfeedback), [Playing haptics](https://developer.apple.com/design/human-interface-guidelines/playing-haptics), and [Playing haptic feedback in your app](https://developer.apple.com/documentation/applepencil/playing-haptic-feedback-in-your-app), read 2026-12-16.

| Moment | Apple feedback | Documented platforms |
| --- | --- | --- |
| Succeeded, warned, failed | Success, warning, error | iOS and watchOS |
| Picked, nudged | Selection | iOS and watchOS |
| Bumped in every weight and flexibility, buzzed | Impact. Buzzed uses heavy impact. | iOS and watchOS |
| Snapped | Alignment | iOS and macOS |
| Path completed | Path complete | iOS |
| Level changed | Level change | macOS |
| Rose, fell | Increase and decrease | watchOS and visionOS |
| Started, stopped | Start and stop | watchOS |
| Switched on or off, reached an end, pressed or released | Selection variants, press, and release | visionOS |

## Check on a device

Apple describes System Haptics as a switch for system controls and interactions. Whether Core Haptics follows it is **not confirmed**. On iPhone turn System Haptics off in Settings under Sounds & Haptics, choose Ours in the gallery, and tap Picked once. The app's own Haptic Strength setting can silence its custom feedback. [iPhone User Guide](https://support.apple.com/guide/iphone/change-sounds-and-vibrations-iph07c867f28/27/ios/27) and [Preparing your app to play haptics](https://developer.apple.com/documentation/corehaptics/preparing-your-app-to-play-haptics), read 2026-12-16.

Compare the old and new patterns on an iPhone before tuning. Try to tell success from failure with your eyes closed. Try the lowest and highest strength, a haptic during VoiceOver speech, a haptic while recording, and a return to the gallery after the app was in the background. The feel of these recipes, accessory behavior, and playback timing need device checks. Whether Apple's slider also plays feedback on a continuous range is not confirmed. If your slider plays two ticks at the same detent, set `ticks` to zero.
