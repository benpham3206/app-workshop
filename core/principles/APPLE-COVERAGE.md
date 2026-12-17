<!-- Rendered from config/capabilities/apple-rules.json, apple-deprecations.json, and core/principles/hig-coverage.json by `make design-guide`. Edit the data. -->

# How much of Apple's guidance a machine checks

This page is the ledger of Apple's design guidance against what the workshop checks. A pattern can read a small part of the guidance. The rest needs a person or a running app, and this page says which is which.

Apple's Human Interface Guidelines had 166 pages with 2,390 guidance sentences on 2026-12-13.

| Status | Pages | Meaning |
| --- | --- | --- |
| Checked by a rule | 16 | A pattern in `make check` quotes a sentence from the page. |
| Held by the starter or a review | 18 | The starter's code or a review row cites the page. No pattern reads it. |
| Not built here | 8 | The page covers a system or a kind of app the workshop does not build. |
| Open | 124 | Nothing reads the page yet. |

A page that is checked has one or two of its sentences checked, not all of them.

## What a machine checks

- 44 guidance rules in `config/capabilities/apple-rules.json`. Each carries code it must report and code it must pass, and the factory's tests run both.
- 80 deprecated APIs in `config/capabilities/apple-deprecations.json`, read from the SDK in Xcode 27.2 Build version 27B52 by `make apple-deprecations`. The compiler reports none of them.
- 5 copy rules, 5 layout rules, and the privacy rules for purpose strings and required-reason APIs.
- The Swift 6 compiler, which the starter's build settings hold to strict data-race checking.

A builder can turn a guidance rule off for one line with `// allow <id>: <why>` or for the whole app with `checks_off` in `product.json`. Both carry a reason, and `make check` prints every rule that is off for the app. The rules have no groups, so each entry names one rule.

## When Apple changes a page

`make hig-coverage-check` reads every page again and names each one whose guidance sentences changed since the ledger was written, with the rules that read it. `make verify-xcode` fails when the installed SDK deprecates something the committed rules do not list.

## Guidance rules

| Rule | `make check` reports code that | Apple's sentence |
| --- | --- | --- |
| `text-style` | sets a font size that ignores the text size people chose | "Using text styles with the system fonts also ensures support for Dynamic Type and larger accessibility type sizes (where available), which let people choose the text size that works for them." [Human Interface Guidelines: Typography](https://developer.apple.com/design/human-interface-guidelines/typography), read 2026-12-13 |
| `adaptive-color` | writes a color as numbers, so it stays the same in light, dark, and increased contrast | "When you need a custom color, add a Color Set asset to your app’s asset catalog in Xcode, and specify the bright and dim variants of the color. Avoid using hard-coded color values or colors that don’t adapt." [Human Interface Guidelines: Dark Mode](https://developer.apple.com/design/human-interface-guidelines/dark-mode), read 2026-12-13 |
| `both-appearances` | locks the app to one appearance, whatever the person chose for the system | "Ensure that your app looks good in both appearance modes." [Human Interface Guidelines: Dark Mode](https://developer.apple.com/design/human-interface-guidelines/dark-mode), read 2026-12-13 |
| `status-bar-visible` | hides the status bar for good, so people must leave the app to see the time or their connection | "Avoid permanently hiding the status bar." [Human Interface Guidelines: Status bars](https://developer.apple.com/design/human-interface-guidelines/status-bars), read 2026-12-13 |
| `permission-in-context` | asks for a permission in the file that starts the app, before people have reached the feature that needs it | "Avoid requesting permission at launch unless the data or resource is required for your app to function." [Human Interface Guidelines: Privacy](https://developer.apple.com/design/human-interface-guidelines/privacy), read 2026-12-13 |
| `reduce-motion` | repeats an animation without reading the Reduce Motion setting | "People who are prone to these effects can turn on the Reduce Motion accessibility setting. When this setting is active, ensure your app or game responds by reducing automatic and repetitive animations, including zooming, scaling, and peripheral motion." [Human Interface Guidelines: Accessibility](https://developer.apple.com/design/human-interface-guidelines/accessibility), read 2026-12-13 |
| `container-presentation` | attaches a presentation to a Section, Group, or ForEach, so several children can try to present it and dismiss it immediately | "After creating a group, any modifier you apply to the group affects all of that group’s members." [Group](https://developer.apple.com/documentation/swiftui/group), read 2026-12-16 |
| `unchecked-sendable` | turns off the compiler's data-race check for this type | "You are responsible for the correctness of unchecked sendable types, for example, by protecting all access to its state with a lock or a queue." [Sendable](https://developer.apple.com/documentation/swift/sendable), read 2026-12-13 |
| `detached-task` | starts a task that inherits no priority, no task-local values, and no cancellation | "Don’t use a detached unstructured task if it’s possible to model the operation using structured concurrency features like child tasks." [Task.detached(name:priority:operation:)](https://developer.apple.com/documentation/swift/task/detached(name:priority:operation:)-795w1), read 2026-12-13 |
| `fixed-date-format` | sets a date format string without a fixed locale, so the result changes with the person's region and calendar | "For most fixed formats, you should also set the locale property to a POSIX locale ("en_US_POSIX"), and set the timeZone property to UTC." [DateFormatter](https://developer.apple.com/documentation/foundation/dateformatter), read 2026-12-13 |
| `observation` | uses the older ObservableObject data flow, which redraws a view when any published property changes | "To adopt Observation in an existing app, begin by replacing ObservableObject in your data model type with the Observable() macro." [Migrating from the Observable Object protocol to the Observable macro](https://developer.apple.com/documentation/swiftui/migrating-from-the-observable-object-protocol-to-the-observable-macro), read 2026-12-13 |
| `watch-progress` | shows a spinner with no end on Apple Watch, where it keeps people looking at their wrist | "Avoid displaying an indeterminate progress indicator — such as a loading indicator — in a watchOS app." [Human Interface Guidelines: Feedback](https://developer.apple.com/design/human-interface-guidelines/feedback), read 2026-12-13 |
| `private-error-description` | makes a dynamic error description public in a log | "If you must include dynamically generated data in your messages, redact any values that contain sensitive user information." [Generating log messages from your code](https://developer.apple.com/documentation/os/generating-log-messages-from-your-code), read 2026-12-13 |
| `resizable` | opts the app out of resizing with a key Apple deprecated | "Starting in iPadOS 26, UIRequiresFullScreen and its associated compatibility mode are deprecated and will be ignored in a future release." [TN3192: Migrating your app from the deprecated UIRequiresFullScreen key](https://developer.apple.com/documentation/technotes/tn3192-migrating-your-app-from-the-deprecated-uirequiresfullscreen-key), read 2026-12-13 |
| `camera-purpose` | runs ARKit, which uses the camera, and no Info.plist purpose string in the app says why | "This key is required if your app uses APIs that access the device’s camera." [NSCameraUsageDescription](https://developer.apple.com/documentation/bundleresources/information-property-list/nscamerausagedescription), read 2026-12-14 |
| `ar-supported` | starts an AR session without checking that this device supports it | "Check the isSupported property before offering AR features in your app’s UI, so that users on unsupported devices aren’t disappointed by trying to access those features." [Verifying Device Support and User Permission](https://developer.apple.com/documentation/arkit/verifying-device-support-and-user-permission), read 2026-12-14 |
| `scene-depth-supported` | turns on LiDAR scene depth without checking that this device has it | "ARKit supports scene depth only on LiDAR-capable devices, so call supportsFrameSemantics(_:) to ensure device support before attempting to enable scene depth." [sceneDepth](https://developer.apple.com/documentation/arkit/arconfiguration/framesemantics-swift.struct/scenedepth), read 2026-12-14 |
| `scene-reconstruction-supported` | turns on scene reconstruction without checking that this device supports it | "Before setting this property, call supportsSceneReconstruction(_:) to ensure device support." [sceneReconstruction](https://developer.apple.com/documentation/arkit/arworldtrackingconfiguration/scenereconstruction), read 2026-12-14 |
| `object-capture-supported` | starts Object Capture without checking that this device can run it | "Before using any Object Capture APIs, check whether the device your code is running on meets those requirements, and only proceed if it does." [Creating 3D objects from photographs](https://developer.apple.com/documentation/realitykit/creating-3d-objects-from-photographs), read 2026-12-14 |
| `splat-gpu-family` | shows Gaussian splats without checking that the GPU is in the Apple7 family | "Gaussian splats require a device with Apple7 GPU family support." [GaussianSplatComponent](https://developer.apple.com/documentation/realitykit/gaussiansplatcomponent), read 2026-12-14 |
| `splat-thermal-state` | shows Gaussian splats and never reads the device's thermal state | "Apps should stay cool by observing the NotificationCenter thermalStateDidChangeNotification, and taking steps to reduce the load if the ProcessInfo.thermalState reaches serious or critical." [Gaussian Splat Rendering Guidelines](https://developer.apple.com/documentation/realitykit/gaussian-splat-rendering-guidelines), read 2026-12-14 |
| `splat-rendering-changed` | shows Gaussian splats and never listens for RealityKit throttling them | "Apps should listen for this event, in order to reduce the asset complexity as needed." [Gaussian Splat Rendering Guidelines](https://developer.apple.com/documentation/realitykit/gaussian-splat-rendering-guidelines), read 2026-12-14 |
| `pcc-entitlement` | uses Private Cloud Compute, and no entitlements file in the app holds its entitlement | "Without the PCC entitlement, your app crashes with a fatal error when you send the model a prompt for the first time." [Detecting available Apple Foundation Models](https://developer.apple.com/documentation/foundationmodels/detecting-available-apple-foundation-models), read 2026-12-14 |
| `model-availability` | uses the on-device language model without checking that it is available | "Before you use the model, you need to verify its availability." [SystemLanguageModel](https://developer.apple.com/documentation/foundationmodels/systemlanguagemodel), read 2026-12-14 |
| `hands-purpose` | tracks hands, and no Info.plist purpose string in the app says why | "Use this key to indicate that your app requires access to hand-tracking data." [NSHandsTrackingUsageDescription](https://developer.apple.com/documentation/bundleresources/information-property-list/nshandstrackingusagedescription), read 2026-12-14 |
| `world-sensing-purpose` | senses the room, and no Info.plist purpose string in the app says why | "Use this key to indicate that your app requires access to world-sensing data." [NSWorldSensingUsageDescription](https://developer.apple.com/documentation/bundleresources/information-property-list/nsworldsensingusagedescription), read 2026-12-14 |
| `arkit-full-space` | runs ARKit data providers in an app with no ImmersiveSpace, so they never receive data | "To help protect people’s privacy, ARKit data is available only when your app presents a Full Space and other apps are hidden." [Setting up access to ARKit data](https://developer.apple.com/documentation/visionos/setting-up-access-to-arkit-data), read 2026-12-14 |
| `main-camera-entitlement` | reads Apple Vision Pro's main camera, and no entitlements file in the app holds the entitlement it needs | "This provider requires an enterprise license or the Main camera access entitlement to receive camera frames; otherwise, it has no effect." [CameraFrameProvider](https://developer.apple.com/documentation/arkit/cameraframeprovider), read 2026-12-14 |
| `headphone-motion-purpose` | reads headphone motion, and no Info.plist purpose string in the app says why | "In iOS and macOS, include the NSMotionUsageDescription key in your app’s Info.plist file. If this key is absent, the system crashes your app when you start device-motion updates." [CMHeadphoneMotionManager](https://developer.apple.com/documentation/coremotion/cmheadphonemotionmanager), read 2026-12-14 |
| `scroll-in-scroll` | puts one scrolling view inside another that scrolls the same way, so a drag can move the wrong one | "Avoid putting a scroll view inside another scroll view with the same orientation." [Human Interface Guidelines: Scroll views](https://developer.apple.com/design/human-interface-guidelines/scroll-views), read 2026-12-16 |
| `light-weight` | sets a light font weight, which is hard to see, most of all in small text | "In general, avoid light font weights." [Human Interface Guidelines: Typography](https://developer.apple.com/design/human-interface-guidelines/typography), read 2026-12-16 |
| `tab-overflow` | puts more than five tabs in one tab view, so iPhone hides the rest behind a More tab | "Avoid overflow tabs." [Human Interface Guidelines: Tab bars](https://developer.apple.com/design/human-interface-guidelines/tab-bars), read 2026-12-16 |
| `tab-disabled` | turns off or hides a tab, so the tab bar changes under the person | "Don’t disable or hide tab bar buttons, even when their content is unavailable." [Human Interface Guidelines: Tab bars](https://developer.apple.com/design/human-interface-guidelines/tab-bars), read 2026-12-16 |
| `destructive-primary` | draws a button that destroys something as the main one, which people press without reading | "Don’t assign the primary role to a button that performs a destructive action, even if that action is the most likely choice." [Human Interface Guidelines: Buttons](https://developer.apple.com/design/human-interface-guidelines/buttons), read 2026-12-16 |
| `alert-ok` | names a button OK in an alert that asks the person to choose, so OK does not say what happens | "Avoid using OK as the default button title unless the alert is purely informational." [Human Interface Guidelines: Alerts](https://developer.apple.com/design/human-interface-guidelines/alerts), read 2026-12-16 |
| `review-on-appear` | asks for a rating as a screen appears, before the person has finished anything | "Avoid interrupting people while they’re performing a task or playing a game." [Human Interface Guidelines: Ratings and reviews](https://developer.apple.com/design/human-interface-guidelines/ratings-and-reviews), read 2026-12-16 |
| `appearance-setting` | offers its own light and dark setting beside the system's | "Avoid offering an app-specific appearance setting." [Human Interface Guidelines: Dark Mode](https://developer.apple.com/design/human-interface-guidelines/dark-mode), read 2026-12-16 |
| `biometric-setting` | offers its own switch for Face ID or Touch ID, which the system settings already hold | "In general, avoid offering an app-specific setting for opting in to biometric authentication." [Human Interface Guidelines: Managing accounts](https://developer.apple.com/design/human-interface-guidelines/managing-accounts), read 2026-12-16 |
| `system-setting` | offers its own copy of a system setting | "Respect people’s systemwide settings and avoid including redundant versions of them in your custom settings area." [Human Interface Guidelines: Settings](https://developer.apple.com/design/human-interface-guidelines/settings), read 2026-12-16 |
| `popover-compact` | keeps a popover on iPhone, where it covers a narrow screen | "Avoid displaying popovers in compact views." [Human Interface Guidelines: Popovers](https://developer.apple.com/design/human-interface-guidelines/popovers), read 2026-12-16 |
| `over-popover` | shows a sheet or a second popover over a popover | "Don’t show another view over a popover." [Human Interface Guidelines: Popovers](https://developer.apple.com/design/human-interface-guidelines/popovers), read 2026-12-16 |
| `volume-slider` | draws its own volume slider, which misses the volume buttons and the speaker a person chose | "Don’t use a slider to adjust audio volume." [Human Interface Guidelines: Sliders](https://developer.apple.com/design/human-interface-guidelines/sliders), read 2026-12-16 |
| `healthkit-term` | shows people the word HealthKit, which is a name for developers | "Don’t use the term HealthKit." [Human Interface Guidelines: HealthKit](https://developer.apple.com/design/human-interface-guidelines/healthkit), read 2026-12-16 |
| `plain-text-secret` | keeps a password or a key in a settings file, which is plain text | "Never store passwords or other secure content in plain-text files." [Human Interface Guidelines: Privacy](https://developer.apple.com/design/human-interface-guidelines/privacy), read 2026-12-16 |

## Getting started

| Page | Sentences | Status | Read by |
| --- | --- | --- | --- |
| [Design principles](https://developer.apple.com/design/human-interface-guidelines/design-principles) | 25 | Open |  |
| [Designing for iOS](https://developer.apple.com/design/human-interface-guidelines/designing-for-ios) | 5 | Open |  |
| [Designing for iPadOS](https://developer.apple.com/design/human-interface-guidelines/designing-for-ipados) | 5 | Open |  |
| [Designing for macOS](https://developer.apple.com/design/human-interface-guidelines/designing-for-macos) | 5 | Open |  |
| [Designing for tvOS](https://developer.apple.com/design/human-interface-guidelines/designing-for-tvos) | 5 | Not built here | The workshop has no Apple TV platform. |
| [Designing for visionOS](https://developer.apple.com/design/human-interface-guidelines/designing-for-visionos) | 12 | Open |  |
| [Designing for watchOS](https://developer.apple.com/design/human-interface-guidelines/designing-for-watchos) | 5 | Open |  |
| [Designing for games](https://developer.apple.com/design/human-interface-guidelines/designing-for-games) | 22 | Not built here | The workshop builds apps, not games. |
| [Designing for iPhone Duo](https://developer.apple.com/design/human-interface-guidelines/designing-for-iphone-duo) | 24 | Open |  |

## Foundations

| Page | Sentences | Status | Read by |
| --- | --- | --- | --- |
| [Accessibility](https://developer.apple.com/design/human-interface-guidelines/accessibility) | 34 | Checked by a rule | `reduce-motion`, `design: accessibility`, `respects-settings` |
| [App icons](https://developer.apple.com/design/human-interface-guidelines/app-icons) | 21 | Held by the starter or a review | `design: app-icons` |
| [Branding](https://developer.apple.com/design/human-interface-guidelines/branding) | 9 | Held by the starter or a review | `design: branding` |
| [Color](https://developer.apple.com/design/human-interface-guidelines/color) | 24 | Held by the starter or a review | `design: color` |
| [Dark Mode](https://developer.apple.com/design/human-interface-guidelines/dark-mode) | 14 | Checked by a rule | `adaptive-color`, `both-appearances`, `appearance-setting`, `design: dark-mode` |
| [Icons](https://developer.apple.com/design/human-interface-guidelines/icons) | 17 | Held by the starter or a review | `design: icons` |
| [Images](https://developer.apple.com/design/human-interface-guidelines/images) | 23 | Held by the starter or a review | `design: images` |
| [Immersive experiences](https://developer.apple.com/design/human-interface-guidelines/immersive-experiences) | 28 | Open |  |
| [Inclusion](https://developer.apple.com/design/human-interface-guidelines/inclusion) | 8 | Held by the starter or a review | `design: inclusion` |
| [Layout](https://developer.apple.com/design/human-interface-guidelines/layout) | 25 | Held by the starter or a review | `design: layout` |
| [Materials](https://developer.apple.com/design/human-interface-guidelines/materials) | 11 | Held by the starter or a review | `design: materials` |
| [Motion](https://developer.apple.com/design/human-interface-guidelines/motion) | 15 | Held by the starter or a review | `design: motion`, `motion-from-where-things-are` |
| [Privacy](https://developer.apple.com/design/human-interface-guidelines/privacy) | 19 | Checked by a rule | `permission-in-context`, `plain-text-secret`, `design: privacy`, `permission-at-use` |
| [Right to left](https://developer.apple.com/design/human-interface-guidelines/right-to-left) | 17 | Held by the starter or a review | `design: right-to-left` |
| [SF Symbols](https://developer.apple.com/design/human-interface-guidelines/sf-symbols) | 29 | Held by the starter or a review | `design: sf-symbols` |
| [Spatial layout](https://developer.apple.com/design/human-interface-guidelines/spatial-layout) | 13 | Open |  |
| [Typography](https://developer.apple.com/design/human-interface-guidelines/typography) | 24 | Checked by a rule | `text-style`, `light-weight`, `design: typography` |
| [Writing](https://developer.apple.com/design/human-interface-guidelines/writing) | 16 | Held by the starter or a review | `design: writing` |

## Patterns

| Page | Sentences | Status | Read by |
| --- | --- | --- | --- |
| [Charting data](https://developer.apple.com/design/human-interface-guidelines/charting-data) | 10 | Open |  |
| [Collaboration and sharing](https://developer.apple.com/design/human-interface-guidelines/collaboration-and-sharing) | 8 | Open |  |
| [Drag and drop](https://developer.apple.com/design/human-interface-guidelines/drag-and-drop) | 27 | Open |  |
| [Entering data](https://developer.apple.com/design/human-interface-guidelines/entering-data) | 9 | Open |  |
| [Feedback](https://developer.apple.com/design/human-interface-guidelines/feedback) | 7 | Checked by a rule | `watch-progress`, `errors-say-what-to-do` |
| [File management](https://developer.apple.com/design/human-interface-guidelines/file-management) | 18 | Open |  |
| [Going full screen](https://developer.apple.com/design/human-interface-guidelines/going-full-screen) | 11 | Open |  |
| [Launching](https://developer.apple.com/design/human-interface-guidelines/launching) | 11 | Held by the starter or a review | `survives-interruptions` |
| [Live-viewing apps](https://developer.apple.com/design/human-interface-guidelines/live-viewing-apps) | 17 | Not built here | Apple TV only. |
| [Loading](https://developer.apple.com/design/human-interface-guidelines/loading) | 7 | Held by the starter or a review | `short-waits-hidden` |
| [Managing accounts](https://developer.apple.com/design/human-interface-guidelines/managing-accounts) | 17 | Checked by a rule | `biometric-setting` |
| [Managing notifications](https://developer.apple.com/design/human-interface-guidelines/managing-notifications) | 5 | Held by the starter or a review | `few-notifications` |
| [Modality](https://developer.apple.com/design/human-interface-guidelines/modality) | 8 | Open |  |
| [Multitasking](https://developer.apple.com/design/human-interface-guidelines/multitasking) | 7 | Open |  |
| [Offering help](https://developer.apple.com/design/human-interface-guidelines/offering-help) | 16 | Open |  |
| [Onboarding](https://developer.apple.com/design/human-interface-guidelines/onboarding) | 11 | Held by the starter or a review | `no-tutorial-wall` |
| [Playing audio](https://developer.apple.com/design/human-interface-guidelines/playing-audio) | 22 | Open |  |
| [Playing haptics](https://developer.apple.com/design/human-interface-guidelines/playing-haptics) | 7 | Held by the starter or a review | `haptic-on-a-result` |
| [Playing video](https://developer.apple.com/design/human-interface-guidelines/playing-video) | 29 | Open |  |
| [Printing](https://developer.apple.com/design/human-interface-guidelines/printing) | 9 | Open |  |
| [Ratings and reviews](https://developer.apple.com/design/human-interface-guidelines/ratings-and-reviews) | 5 | Checked by a rule | `review-on-appear` |
| [Searching](https://developer.apple.com/design/human-interface-guidelines/searching) | 10 | Held by the starter or a review | `search-where-the-list-is` |
| [Settings](https://developer.apple.com/design/human-interface-guidelines/settings) | 13 | Checked by a rule | `system-setting`, `settings-where-expected` |
| [Undo and redo](https://developer.apple.com/design/human-interface-guidelines/undo-and-redo) | 8 | Open |  |
| [Workouts](https://developer.apple.com/design/human-interface-guidelines/workouts) | 9 | Open |  |

## Components

| Page | Sentences | Status | Read by |
| --- | --- | --- | --- |
| [Content](https://developer.apple.com/design/human-interface-guidelines/content) | 0 | Open |  |
| [Layout and organization](https://developer.apple.com/design/human-interface-guidelines/layout-and-organization) | 0 | Open |  |
| [Menus and actions](https://developer.apple.com/design/human-interface-guidelines/menus-and-actions) | 0 | Open |  |
| [Navigation and search](https://developer.apple.com/design/human-interface-guidelines/navigation-and-search) | 0 | Open |  |
| [Presentation](https://developer.apple.com/design/human-interface-guidelines/presentation) | 0 | Open |  |
| [Selection and input](https://developer.apple.com/design/human-interface-guidelines/selection-and-input) | 0 | Open |  |
| [Status](https://developer.apple.com/design/human-interface-guidelines/status) | 0 | Open |  |
| [System experiences](https://developer.apple.com/design/human-interface-guidelines/system-experiences) | 0 | Open |  |
| [Charts](https://developer.apple.com/design/human-interface-guidelines/charts) | 27 | Open |  |
| [Image views](https://developer.apple.com/design/human-interface-guidelines/image-views) | 7 | Open |  |
| [Text views](https://developer.apple.com/design/human-interface-guidelines/text-views) | 4 | Open |  |
| [Web views](https://developer.apple.com/design/human-interface-guidelines/web-views) | 2 | Open |  |
| [Boxes](https://developer.apple.com/design/human-interface-guidelines/boxes) | 4 | Open |  |
| [Collections](https://developer.apple.com/design/human-interface-guidelines/collections) | 6 | Open |  |
| [Column views](https://developer.apple.com/design/human-interface-guidelines/column-views) | 3 | Open |  |
| [Disclosure controls](https://developer.apple.com/design/human-interface-guidelines/disclosure-controls) | 4 | Open |  |
| [Labels](https://developer.apple.com/design/human-interface-guidelines/labels) | 4 | Open |  |
| [Lists and tables](https://developer.apple.com/design/human-interface-guidelines/lists-and-tables) | 17 | Open |  |
| [Lockups](https://developer.apple.com/design/human-interface-guidelines/lockups) | 3 | Not built here | Apple TV only. |
| [Outline views](https://developer.apple.com/design/human-interface-guidelines/outline-views) | 11 | Open |  |
| [Split views](https://developer.apple.com/design/human-interface-guidelines/split-views) | 14 | Open |  |
| [Tab views](https://developer.apple.com/design/human-interface-guidelines/tab-views) | 6 | Open |  |
| [Activity views](https://developer.apple.com/design/human-interface-guidelines/activity-views) | 10 | Open |  |
| [Buttons](https://developer.apple.com/design/human-interface-guidelines/buttons) | 43 | Checked by a rule | `destructive-primary` |
| [Context menus](https://developer.apple.com/design/human-interface-guidelines/context-menus) | 18 | Open |  |
| [Dock menus](https://developer.apple.com/design/human-interface-guidelines/dock-menus) | 2 | Open |  |
| [Edit menus](https://developer.apple.com/design/human-interface-guidelines/edit-menus) | 11 | Open |  |
| [Home Screen quick actions](https://developer.apple.com/design/human-interface-guidelines/home-screen-quick-actions) | 5 | Open |  |
| [Menus](https://developer.apple.com/design/human-interface-guidelines/menus) | 29 | Open |  |
| [Ornaments](https://developer.apple.com/design/human-interface-guidelines/ornaments) | 6 | Open |  |
| [Pop-up buttons](https://developer.apple.com/design/human-interface-guidelines/pop-up-buttons) | 6 | Open |  |
| [Pull-down buttons](https://developer.apple.com/design/human-interface-guidelines/pull-down-buttons) | 7 | Open |  |
| [The menu bar](https://developer.apple.com/design/human-interface-guidelines/the-menu-bar) | 26 | Open |  |
| [Toolbars](https://developer.apple.com/design/human-interface-guidelines/toolbars) | 33 | Open |  |
| [Path controls](https://developer.apple.com/design/human-interface-guidelines/path-controls) | 1 | Open |  |
| [Search fields](https://developer.apple.com/design/human-interface-guidelines/search-fields) | 23 | Open |  |
| [Sidebars](https://developer.apple.com/design/human-interface-guidelines/sidebars) | 13 | Open |  |
| [Tab bars](https://developer.apple.com/design/human-interface-guidelines/tab-bars) | 15 | Checked by a rule | `tab-overflow`, `tab-disabled` |
| [Token fields](https://developer.apple.com/design/human-interface-guidelines/token-fields) | 3 | Open |  |
| [Action sheets](https://developer.apple.com/design/human-interface-guidelines/action-sheets) | 9 | Open |  |
| [Alerts](https://developer.apple.com/design/human-interface-guidelines/alerts) | 18 | Checked by a rule | `alert-ok`, `copy rules`, `undo-not-confirm` |
| [Page controls](https://developer.apple.com/design/human-interface-guidelines/page-controls) | 12 | Open |  |
| [Panels](https://developer.apple.com/design/human-interface-guidelines/panels) | 12 | Open |  |
| [Popovers](https://developer.apple.com/design/human-interface-guidelines/popovers) | 15 | Checked by a rule | `popover-compact`, `over-popover` |
| [Scroll views](https://developer.apple.com/design/human-interface-guidelines/scroll-views) | 20 | Checked by a rule | `scroll-in-scroll` |
| [Sheets](https://developer.apple.com/design/human-interface-guidelines/sheets) | 16 | Open |  |
| [Windows](https://developer.apple.com/design/human-interface-guidelines/windows) | 26 | Open |  |
| [Color wells](https://developer.apple.com/design/human-interface-guidelines/color-wells) | 1 | Open |  |
| [Combo boxes](https://developer.apple.com/design/human-interface-guidelines/combo-boxes) | 4 | Open |  |
| [Digit entry views](https://developer.apple.com/design/human-interface-guidelines/digit-entry-views) | 2 | Not built here | Apple TV only. |
| [Image wells](https://developer.apple.com/design/human-interface-guidelines/image-wells) | 2 | Open |  |
| [Pickers](https://developer.apple.com/design/human-interface-guidelines/pickers) | 6 | Open |  |
| [Segmented controls](https://developer.apple.com/design/human-interface-guidelines/segmented-controls) | 14 | Open |  |
| [Sliders](https://developer.apple.com/design/human-interface-guidelines/sliders) | 11 | Checked by a rule | `volume-slider` |
| [Steppers](https://developer.apple.com/design/human-interface-guidelines/steppers) | 3 | Open |  |
| [Text fields](https://developer.apple.com/design/human-interface-guidelines/text-fields) | 16 | Open |  |
| [Toggles](https://developer.apple.com/design/human-interface-guidelines/toggles) | 19 | Open |  |
| [Virtual keyboards](https://developer.apple.com/design/human-interface-guidelines/virtual-keyboards) | 9 | Open |  |
| [Activity rings](https://developer.apple.com/design/human-interface-guidelines/activity-rings) | 10 | Open |  |
| [Gauges](https://developer.apple.com/design/human-interface-guidelines/gauges) | 4 | Open |  |
| [Progress indicators](https://developer.apple.com/design/human-interface-guidelines/progress-indicators) | 13 | Open |  |
| [Rating indicators](https://developer.apple.com/design/human-interface-guidelines/rating-indicators) | 2 | Open |  |
| [App Shortcuts](https://developer.apple.com/design/human-interface-guidelines/app-shortcuts) | 11 | Open |  |
| [Complications](https://developer.apple.com/design/human-interface-guidelines/complications) | 11 | Open |  |
| [Controls](https://developer.apple.com/design/human-interface-guidelines/controls) | 12 | Open |  |
| [Live Activities](https://developer.apple.com/design/human-interface-guidelines/live-activities) | 52 | Open |  |
| [Notifications](https://developer.apple.com/design/human-interface-guidelines/notifications) | 27 | Open |  |
| [Snippets](https://developer.apple.com/design/human-interface-guidelines/snippets) | 7 | Open |  |
| [Status bars](https://developer.apple.com/design/human-interface-guidelines/status-bars) | 3 | Checked by a rule | `status-bar-visible` |
| [Top Shelf](https://developer.apple.com/design/human-interface-guidelines/top-shelf) | 13 | Not built here | Apple TV only. |
| [Watch faces](https://developer.apple.com/design/human-interface-guidelines/watch-faces) | 4 | Open |  |
| [Widgets](https://developer.apple.com/design/human-interface-guidelines/widgets) | 50 | Open |  |

## Inputs

| Page | Sentences | Status | Read by |
| --- | --- | --- | --- |
| [Action button](https://developer.apple.com/design/human-interface-guidelines/action-button) | 7 | Open |  |
| [Apple Pencil and Scribble](https://developer.apple.com/design/human-interface-guidelines/apple-pencil-and-scribble) | 26 | Open |  |
| [Camera Control](https://developer.apple.com/design/human-interface-guidelines/camera-control) | 9 | Open |  |
| [Digital Crown](https://developer.apple.com/design/human-interface-guidelines/digital-crown) | 5 | Open |  |
| [Eyes](https://developer.apple.com/design/human-interface-guidelines/eyes) | 17 | Open |  |
| [Focus and selection](https://developer.apple.com/design/human-interface-guidelines/focus-and-selection) | 11 | Open |  |
| [Game controls](https://developer.apple.com/design/human-interface-guidelines/game-controls) | 20 | Not built here | The workshop builds apps, not games. |
| [Gestures](https://developer.apple.com/design/human-interface-guidelines/gestures) | 26 | Open |  |
| [Gyroscope and accelerometer](https://developer.apple.com/design/human-interface-guidelines/gyro-and-accelerometer) | 2 | Open |  |
| [Keyboards](https://developer.apple.com/design/human-interface-guidelines/keyboards) | 11 | Open |  |
| [Nearby interactions](https://developer.apple.com/design/human-interface-guidelines/nearby-interactions) | 9 | Open |  |
| [Pointing devices](https://developer.apple.com/design/human-interface-guidelines/pointing-devices) | 26 | Open |  |
| [Remotes](https://developer.apple.com/design/human-interface-guidelines/remotes) | 12 | Not built here | Apple TV only. |

## Technologies

| Page | Sentences | Status | Read by |
| --- | --- | --- | --- |
| [AirPlay](https://developer.apple.com/design/human-interface-guidelines/airplay) | 18 | Open |  |
| [Always On](https://developer.apple.com/design/human-interface-guidelines/always-on) | 5 | Open |  |
| [App Clips](https://developer.apple.com/design/human-interface-guidelines/app-clips) | 48 | Open |  |
| [Apple In-App Purchase](https://developer.apple.com/design/human-interface-guidelines/apple-in-app-purchase) | 39 | Open |  |
| [Apple Pay](https://developer.apple.com/design/human-interface-guidelines/apple-pay) | 55 | Open |  |
| [Augmented reality](https://developer.apple.com/design/human-interface-guidelines/augmented-reality) | 50 | Open |  |
| [CareKit](https://developer.apple.com/design/human-interface-guidelines/carekit) | 24 | Open |  |
| [CarPlay](https://developer.apple.com/design/human-interface-guidelines/carplay) | 20 | Open |  |
| [Game Center](https://developer.apple.com/design/human-interface-guidelines/game-center) | 23 | Open |  |
| [Generative AI](https://developer.apple.com/design/human-interface-guidelines/generative-ai) | 25 | Open |  |
| [HealthKit](https://developer.apple.com/design/human-interface-guidelines/healthkit) | 24 | Checked by a rule | `healthkit-term` |
| [HomeKit](https://developer.apple.com/design/human-interface-guidelines/homekit) | 35 | Open |  |
| [iCloud](https://developer.apple.com/design/human-interface-guidelines/icloud) | 10 | Open |  |
| [ID Verifier](https://developer.apple.com/design/human-interface-guidelines/id-verifier) | 6 | Open |  |
| [iMessage apps and stickers](https://developer.apple.com/design/human-interface-guidelines/imessage-apps-and-stickers) | 6 | Open |  |
| [Live Photos](https://developer.apple.com/design/human-interface-guidelines/live-photos) | 7 | Open |  |
| [Mac Catalyst](https://developer.apple.com/design/human-interface-guidelines/mac-catalyst) | 14 | Open |  |
| [Machine learning](https://developer.apple.com/design/human-interface-guidelines/machine-learning) | 59 | Open |  |
| [Maps](https://developer.apple.com/design/human-interface-guidelines/maps) | 24 | Open |  |
| [NFC](https://developer.apple.com/design/human-interface-guidelines/nfc) | 4 | Open |  |
| [Photo editing](https://developer.apple.com/design/human-interface-guidelines/photo-editing) | 4 | Open |  |
| [ResearchKit](https://developer.apple.com/design/human-interface-guidelines/researchkit) | 12 | Open |  |
| [SharePlay](https://developer.apple.com/design/human-interface-guidelines/shareplay) | 25 | Open |  |
| [ShazamKit](https://developer.apple.com/design/human-interface-guidelines/shazamkit) | 2 | Open |  |
| [Sign in with Apple](https://developer.apple.com/design/human-interface-guidelines/sign-in-with-apple) | 26 | Open |  |
| [Siri](https://developer.apple.com/design/human-interface-guidelines/siri) | 17 | Open |  |
| [Tap to Pay on iPhone](https://developer.apple.com/design/human-interface-guidelines/tap-to-pay-on-iphone) | 21 | Open |  |
| [VoiceOver](https://developer.apple.com/design/human-interface-guidelines/voiceover) | 9 | Open |  |
| [Wallet](https://developer.apple.com/design/human-interface-guidelines/wallet) | 44 | Open |  |
