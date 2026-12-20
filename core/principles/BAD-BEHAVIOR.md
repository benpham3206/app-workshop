<!-- Rendered from core/principles/bad-behavior.json by `make design-guide`. Edit the JSON. -->

# Bad behavior, and what stops it

Each entry is something a person sees, and what stops it in an app and on a website. There are three ways.

- **Impossible:** the shared code leaves no way to do it.
- **Caught:** a check fails and names the place.
- **A person looks:** no check decides it. It is never a pass.

| Stopped by | App | Website |
| --- | --- | --- |
| Impossible | 0 | 0 |
| Caught | 8 | 6 |
| A person looks | 4 | 3 |

Nothing here is impossible yet. A builder can write around every shared view and style.

## What Ben has met

A side is missing where the fault cannot happen there. App files are in app-workshop, and website files are in web-workshop.

### Something appears, vanishes, or moves in one frame.

Met by 2026-12-16.

- **App: Caught.** By rule `motion-conditional`, rule `motion-disabled`, `tooling/readiness.py`, `templates/starters/apple/App/MotionWatch.swift`. `make check` reads the code. MotionWatch watches a running screen, and runs on GitHub's Mac.
- **Website: Caught.** By check `visible-jumps`, `tests/motion.mjs`, `tests/site.test.mjs`. The browser test compares each animation frame. Canvas and SVG drawings are not read.

### Text overlaps other text, is cut off, or leaves its border.

Met by 2026-12-16.

- **App: Caught.** By `templates/starters/apple/AppUITests/AccessibilityAuditTests.swift`, `templates/starters/apple/AppUITests/TextLayout.swift`. The UI test reads each screen at the largest text size. Apple's audit reports cut text, and TextLayout reports text on other text, off the screen, or outside its row. It runs on GitHub's Mac or with `make ci-local XCODE=1`, not in `make check`. It does not make words longer.
- **Website: Caught.** By check `text-fits`, `tests/motion.mjs`, `tests/site.test.mjs`. Read at three widths, at 200 percent text, and with each word 40 percent longer. A dialog that a script opens is not read, and neither is text drawn in a canvas or an image.

### A square blue outline appears around a text field a person clicked into.

Met by 2026-12-16.

- **App: A person looks.** iOS draws no such outline of its own. An outline the app draws by hand can be any shape, and no rule reads drawings.
- **Website: Caught.** By check `focus-shows`, `tests/motion.mjs`, `tests/site.test.mjs`. A field with no box of its own may not take the browser's outline. A field in a dialog that a script opens is not read.

### A person using the keyboard cannot see which control has it.

Met by 2026-12-16.

- **App: Caught.** By rule `focus-hidden`, `tooling/readiness.py`. Reports code that hides the system's focus effect. A focus the app draws by hand is for a person to judge.
- **Website: Caught.** By check `focus-shows`, `tests/motion.mjs`, `tests/site.test.mjs`. Fails when focus changes nothing about a control. A ring too faint to notice passes, so a person still looks at that.

### A text field shows no caret, so a person cannot see where typing goes.

Met by 2026-12-16.

- **App: Caught.** By rule `focus-hidden`, `tooling/readiness.py`. Reports a clear tint on a text field.
- **Website: Caught.** By check `focus-shows`, `tests/motion.mjs`, `tests/site.test.mjs`. Fails when a field's caret has no color.

### Something laid over a list stays behind when the list moves.

Met by 2026-12-16.

- **App: Caught.** By rule `motion-scroll-overlay`, `tooling/readiness.py`. Reads an overlay with words or a button on a List or a ScrollView.
- **Website: A person looks.** The motion check reads jumps. It cannot tell whether one thing should move with another.

### A spinner leaves while a finger still holds it.

Met by 2026-12-16.

- **App: A person looks.** Only a held finger shows it. ListPull.swift holds the spinner on the main list. The Articles list still uses a bare `refreshable`, which nobody has tried on a device.

### A spinner does not turn, as in the Dynamic Island.

Met by 2026-12-16.

- **App: Caught.** By rule `motion-still-spinner`, `tooling/readiness.py`. Reads widget and Live Activity code. A bar with no value is not read.

### A control has no name on screen, as a Slider on iPhone.

Met by 2026-12-16.

- **App: Caught.** By rule `control-unnamed`, `tooling/readiness.py`. Reports a Slider, and a control with hidden labels, when nothing around it says what it is.
- **Website: Caught.** By check `controls-named`, `tests/motion.mjs`, `tests/site.test.mjs`. Every field, slider, and switch needs a label or a placeholder a person can read.

### A sheet closes as it opens.

Met by 2026-12-16.

- **App: Caught.** By rule `container-presentation`, `config/capabilities/apple-rules.json`. Reports a sheet put on a group, where every member presents it.

### A builder cannot try a feature, because its moment never comes.

Met by 2026-12-16.

- **App: A person looks.** Whether a moment comes depends on how the app is used. A check cannot wait for it.
- **Website: A person looks.** Whether a moment comes depends on how the site is used. A check cannot wait for it.

### A screen says more than the moment needs, such as a note under a value that says it already.

Met by 2026-12-16.

- **App: A person looks.** The copy rules catch some phrases. Whether a sentence repeats what is on screen takes a reader.
- **Website: A person looks.** The banned-words check catches some words. Whether a line adds anything takes a reader.

## Apple's sentences

Apple's Human Interface Guidelines held 263 sentences that say what to avoid on 2026-12-16. The first 15 below were built that day, in order of how much a person would notice. The sentences that are not listed here turn on judgment or a running app, and nothing checks them.

### Built on 2026-12-16

| Rule | Apple says | Page | Read |
| --- | --- | --- | --- |
| `scroll-in-scroll` | "Avoid putting a scroll view inside another scroll view with the same orientation." | [Scroll views](https://developer.apple.com/design/human-interface-guidelines/scroll-views) | 2026-12-16 |
| `light-weight` | "In general, avoid light font weights." | [Typography](https://developer.apple.com/design/human-interface-guidelines/typography) | 2026-12-16 |
| `tab-overflow` | "Avoid overflow tabs." | [Tab bars](https://developer.apple.com/design/human-interface-guidelines/tab-bars) | 2026-12-16 |
| `tab-disabled` | "Don’t disable or hide tab bar buttons, even when their content is unavailable." | [Tab bars](https://developer.apple.com/design/human-interface-guidelines/tab-bars) | 2026-12-16 |
| `destructive-primary` | "Don’t assign the primary role to a button that performs a destructive action, even if that action is the most likely choice." | [Buttons](https://developer.apple.com/design/human-interface-guidelines/buttons) | 2026-12-16 |
| `alert-ok` | "Avoid using OK as the default button title unless the alert is purely informational." | [Alerts](https://developer.apple.com/design/human-interface-guidelines/alerts) | 2026-12-16 |
| `review-on-appear` | "Avoid interrupting people while they’re performing a task or playing a game." | [Ratings and reviews](https://developer.apple.com/design/human-interface-guidelines/ratings-and-reviews) | 2026-12-16 |
| `appearance-setting` | "Avoid offering an app-specific appearance setting." | [Dark Mode](https://developer.apple.com/design/human-interface-guidelines/dark-mode) | 2026-12-16 |
| `biometric-setting` | "In general, avoid offering an app-specific setting for opting in to biometric authentication." | [Managing accounts](https://developer.apple.com/design/human-interface-guidelines/managing-accounts) | 2026-12-16 |
| `system-setting` | "Respect people’s systemwide settings and avoid including redundant versions of them in your custom settings area." | [Settings](https://developer.apple.com/design/human-interface-guidelines/settings) | 2026-12-16 |
| `popover-compact` | "Avoid displaying popovers in compact views." | [Popovers](https://developer.apple.com/design/human-interface-guidelines/popovers) | 2026-12-16 |
| `over-popover` | "Don’t show another view over a popover." | [Popovers](https://developer.apple.com/design/human-interface-guidelines/popovers) | 2026-12-16 |
| `volume-slider` | "Don’t use a slider to adjust audio volume." | [Sliders](https://developer.apple.com/design/human-interface-guidelines/sliders) | 2026-12-16 |
| `healthkit-term` | "Don’t use the term HealthKit." | [HealthKit](https://developer.apple.com/design/human-interface-guidelines/healthkit) | 2026-12-16 |
| `plain-text-secret` | "Never store passwords or other secure content in plain-text files." | [Privacy](https://developer.apple.com/design/human-interface-guidelines/privacy) | 2026-12-16 |

### Checked before then

| Rule | Apple says | Page | Read |
| --- | --- | --- | --- |
| `adaptive-color` | "Avoid using hard-coded color values or colors that don’t adapt." | [Dark Mode](https://developer.apple.com/design/human-interface-guidelines/dark-mode) | 2026-12-13 |
| `watch-progress` | "Avoid displaying an indeterminate progress indicator — such as a loading indicator — in a watchOS app." | [Feedback](https://developer.apple.com/design/human-interface-guidelines/feedback) | 2026-12-13 |
| `status-bar-visible` | "Avoid permanently hiding the status bar." | [Status bars](https://developer.apple.com/design/human-interface-guidelines/status-bars) | 2026-12-13 |
| `permission-in-context` | "Avoid requesting permission at launch unless the data or resource is required for your app to function." | [Privacy](https://developer.apple.com/design/human-interface-guidelines/privacy) | 2026-12-13 |

### Not built, in order of how much a person would notice

| Apple says | Page | Read | What it needs |
| --- | --- | --- | --- |
| "Don’t title windows with your app name." | [Toolbars](https://developer.apple.com/design/human-interface-guidelines/toolbars) | 2026-12-16 | A decision first. The starter's first screen is titled with the app's name. |
| "Avoid including your app name or icon." | [Notifications](https://developer.apple.com/design/human-interface-guidelines/notifications) | 2026-12-16 | A decision first. The starter's notification titles are the app's name. |
| "Avoid showing an alert when your app starts." | [Alerts](https://developer.apple.com/design/human-interface-guidelines/alerts) | 2026-12-16 | A running app, to see what is on screen at the start. |
| "Avoid explaining alert buttons." | [Alerts](https://developer.apple.com/design/human-interface-guidelines/alerts) | 2026-12-16 | The words of each alert and its buttons read together, and a way to tell an explanation from a warning. |
| "Avoid very small font sizes." | [Widgets](https://developer.apple.com/design/human-interface-guidelines/widgets) | 2026-12-16 | A rule that reads point sizes in widget code. |
| "Try to avoid overlapping elements." | [Live Activities](https://developer.apple.com/design/human-interface-guidelines/live-activities) | 2026-12-16 | The drawn frames of a Live Activity, which no walk reads. |
| "Avoid using similar colors in control labels if your app has a colorful background." | [Color](https://developer.apple.com/design/human-interface-guidelines/color) | 2026-12-16 | The drawn screen, to compare a label with what is behind it. |
| "Avoid providing an action that merely opens your app." | [Notifications](https://developer.apple.com/design/human-interface-guidelines/notifications) | 2026-12-16 | Each action's name and what its code does. |
| "Avoid rasterizing text." | [Widgets](https://developer.apple.com/design/human-interface-guidelines/widgets) | 2026-12-16 | A way to tell a picture of words from any other picture. |
| "Avoid displaying more than four buttons in an action sheet, including the Cancel button." | [Action sheets](https://developer.apple.com/design/human-interface-guidelines/action-sheets) | 2026-12-16 | A count of each dialog's buttons in watch code. The sentence is about watchOS. |
| "Avoid placing more than two or three controls side by side in your interface." | [Layout](https://developer.apple.com/design/human-interface-guidelines/layout) | 2026-12-16 | The drawn watch screen. The sentence is about watchOS. |
| "Don’t flip logos or universal signs and marks." | [Right to left](https://developer.apple.com/design/human-interface-guidelines/right-to-left) | 2026-12-16 | A way to tell which picture is a logo, and a right-to-left screen. |
| "Never prepopulate a password field." | [Entering data](https://developer.apple.com/design/human-interface-guidelines/entering-data) | 2026-12-16 | The value a secure field starts with, followed through the code. |
| "Never use the Apple logo to represent the name Apple in text." | [Apple Pay](https://developer.apple.com/design/human-interface-guidelines/apple-pay) | 2026-12-16 | A rule that reads the string catalogs. |
| "Don’t translate Apple Pay or any other Apple trademark." | [Apple Pay](https://developer.apple.com/design/human-interface-guidelines/apple-pay) | 2026-12-16 | A rule that reads each language in the string catalogs against a list of Apple's names. |
| "Avoid using web views in your App Clip." | [App Clips](https://developer.apple.com/design/human-interface-guidelines/app-clips) | 2026-12-16 | An App Clip module, which the workshop does not have. |
| "Avoid using hover to initiate an action." | [Apple Pencil and Scribble](https://developer.apple.com/design/human-interface-guidelines/apple-pencil-and-scribble) | 2026-12-16 | What each hover handler goes on to do. |
| "In general, avoid repeating a control’s name in its tooltip." | [Offering help](https://developer.apple.com/design/human-interface-guidelines/offering-help) | 2026-12-16 | Each tooltip paired with its control's name. The sentence is about macOS and visionOS. |
| "Avoid providing more than six tabs in a tab view." | [Tab views](https://developer.apple.com/design/human-interface-guidelines/tab-views) | 2026-12-16 | A count of the tabs in a tab view on macOS. |
| "Avoid labeling a spinning progress indicator." | [Progress indicators](https://developer.apple.com/design/human-interface-guidelines/progress-indicators) | 2026-12-16 | A rule for macOS code only. The sentence is about macOS. |
