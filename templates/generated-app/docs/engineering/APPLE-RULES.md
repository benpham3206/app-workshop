<!-- Rendered from config/capabilities/apple-rules.json, apple-deprecations.json, and core/principles/hig-coverage.json by `make design-guide`. Edit the data. -->

# Apple's rules that `make check` reads

This page lists the guidance from Apple that `make check` holds this app's code to. A finding names the file, the line, what to do, and the rule's id in brackets.

```sh
python3 tools/readiness.py --explain text-style
```

That prints Apple's sentence, the page it is on, code the rule reports, and code that passes.

If a line is right as it is, end it with the rule's id and the reason, at least 12 characters long:

```swift
let swatch = Color(red: 0.1, green: 0.2, blue: 0.3) // allow adaptive-color: a printed label's exact color
```

Some rules take an answer from anywhere in the app: a support check in another Swift file, a purpose string in the project's Info settings, or a key in an `.entitlements` file. `--explain` lists what counts for each.

## Turning a rule off

A line's `// allow` answers one rule on one line. To turn a guidance rule off for the whole app, name it in `product.json` with the reason, at least 12 characters long, then run the factory's update:

```json
"checks_off": [{"id": "text-style", "why": "The clock face draws digits that must fit the dial."}]
```

`make check` prints each rule that is off, with its reason, on every run, and counts it as off, not as passed. `make release-check` prints the same list last. A line's `// allow` keeps its reason in the code, next to the line.

Only the rules in the table below can be turned off. The tracked secret scan, the match between the code and its entitlements, and the privacy manifest have no switch, and `make check` says why when `checks_off` names one of them.

## Guidance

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

## Deprecated APIs the compiler does not report

Apple marks many deprecations in a way no build warns about. `make check` reports 80 of them, read from the SDK in Xcode 27.2 Build version 27B52. Each rule applies to a file that imports the framework, and is skipped in a file that imports another framework with a current API of the same name.

| Deprecated | Apple's advice |
| --- | --- |
| `accentColor()` | Use the asset catalog's accent color or View.tint(_:) instead. |
| `accessibility(activationPoint:)` | Use accessibilityActivationPoint(_:) instead. |
| `accessibility(addTraits:)` | Use accessibilityAddTraits(_:) instead. |
| `accessibility(hidden:)` | Use accessibilityHidden(_:) instead. |
| `accessibility(hint:)` | Use accessibilityHint(_:) instead. |
| `accessibility(identifier:)` | Use accessibilityIdentifier(_:) instead. |
| `accessibility(inputLabels:)` | Use accessibilityInputLabels(_:) instead. |
| `accessibility(label:)` | Use accessibilityLabel(_:) instead. |
| `accessibility(removeTraits:)` | Use accessibilityRemoveTraits(_:) instead. |
| `accessibility(sortPriority:)` | Use accessibilitySortPriority(_:) instead. |
| `accessibility(value:)` | Use accessibilityValue(_:) instead. |
| `actionSheet()` | use `confirmationDialog(title:isPresented:titleVisibility:presenting::actions:)`instead. |
| `alert(content:)` | use `alert(title:isPresented:presenting::actions:) instead. |
| `autocapitalization()` | use textInputAutocapitalization(_:) |
| `bordered()` | Use the `.bordered` style with the `.alternatingRowBackgrounds()` view modifier |
| `collapsible()` | Use a standard Section initializer which does not allow for collapsibility\nby default after macOS 14.0. |
| `colorScheme()` | Use preferredColorScheme(_:) instead. |
| `coordinateSpace(name:)` | use coordinateSpace(_:) instead |
| `cornerRadius()` | Use `clipShape` or `fill` instead. |
| `deleteAllData()` | Use erase instead. |
| `disableAutocorrection()` | Use autocorrectionDisabled(_:) instead. |
| `dropDestination(isTargeted:)` | Use `dropDestination(for:isEnabled:action:)` with an `action` that takes a `DropSession` parameter instead. |
| `edgesIgnoringSafeArea()` | Use ignoresSafeArea(_:edges:) instead. |
| `foregroundColor()` | Use foregroundStyle(_:) instead. |
| `inset(alternatesRowBackgrounds:)` | Use the `.inset` style with the `.alternatingRowBackgrounds()` view modifier |
| `listRowPlatterColor()` | Use listItemTint(_:) instead. |
| `menuButtonStyle()` | Use `menuStyle(_:)` instead. |
| `navigationBarHidden()` | Use toolbar(.hidden) |
| `navigationBarItems()` | Use toolbar(_:) with navigationBarLeading or navigationBarTrailing placement |
| `navigationBarTitle()` | Use navigationTitle(_:) instead. |
| `navigationViewStyle()` | replace styled NavigationView with NavigationStack or NavigationSplitView instead |
| `onLongPressGesture(pressing:)` | Use onLongPressGesture(minimumDuration:maximumDuration:perform:onPressingChanged:) instead. |
| `resetSectionOrder(for:)` | Use the `section` subscript and call `resetTabOrder` instead. |
| `searchable(suggestions:)` | Use the searchable modifier with the searchSuggestions modifier |
| `statusBar()` | Use statusBarHidden(_:) instead. |
| `statusBarHidden()` | Use .toolbarVisibility(_, for: .statusBar) instead |
| `tabItem()` | Use `Tab(title:image:value:content:)` and related initializers instead |
| `toolbar(for:)` | Use toolbarVisibility(_:for:) instead. |
| `ActionSheet` | use `View.confirmationDialog(title:isPresented:titleVisibility:presenting::actions:)`instead. |
| `Alert` | Use View.alert(_:isPresented:presenting:actions:) instead. |
| `AnimatableModifier` | use Animatable directly |
| `BorderedButtonMenuStyle` | Use .menuStyle(.button) and .buttonStyle(.bordered). |
| `BorderlessButtonMenuButtonStyle` | Use `BorderlessButtonMenuStyle` instead. |
| `BorderlessButtonMenuStyle` | Use .menuStyle(.button) and .buttonStyle(.borderless). |
| `BorderlessPullDownMenuButtonStyle` | Use `BorderlessButtonMenuStyle` instead. |
| `CarouselTabViewStyle` | Use VerticalTabViewStyle instead. |
| `ColumnNavigationViewStyle` | replace styled NavigationView with NavigationSplitView |
| `ContentSizeCategory` | Use DynamicTypeSize instead. |
| `ControlActiveState` | Use `EnvironmentValues.appearsActive` instead. |
| `DefaultMenuButtonStyle` | Use `menuStyle(.automatic)` instead. |
| `DefaultNavigationViewStyle` | replace styled NavigationView with NavigationStack or NavigationSplitView instead |
| `DoubleColumnNavigationViewStyle` | replace styled NavigationView with NavigationSplitView instead |
| `FileDocument` | Conform your type to Document instead. |
| `FileDocumentConfiguration` | Conform your type to Document and use URLDocumentConfiguration instead. |
| `FileDocumentReadConfiguration` | Use the Document protocol and URLDocumentConfiguration. |
| `FileDocumentWriteConfiguration` | Use the Document protocol and URLDocumentConfiguration. |
| `MagnificationGesture` | Use MagnifyGesture instead. |
| `MenuButton` | Use `Menu` instead. |
| `MenuButtonStyle` | Use `MenuStyle` instead. |
| `NavigationView` | use NavigationStack or NavigationSplitView instead |
| `NavigationViewStyle` | replace styled NavigationView with NavigationStack or NavigationSplitView instead |
| `PopUpButtonPickerStyle` | Use the `menu` style instead. |
| `PresentationMode` | Use EnvironmentValues.isPresented or EnvironmentValues.dismiss |
| `PullDownMenuButtonStyle` | Use `BorderedButtonMenuStyle` instead. |
| `ReferenceFileDocument` | Use Document protocol instead. |
| `ReferenceFileDocumentConfiguration` | Use Document protocol and URLDocumentConfiguration instead. |
| `RotationGesture` | Use RotateGesture instead. |
| `RoundedBorderTextFieldStyle` | Use BorderedTextFieldStyle with `textInputBorderShape(.roundedRectangle)` |
| `SquareBorderTextFieldStyle` | Use BorderedTextField instead. As of macOS 26, text fields no longer have a rectangular border. |
| `StackNavigationViewStyle` | replace stack-styled NavigationView with NavigationStack |
| `borderedButton` | Use .menuStyle(.button) and .buttonStyle(.bordered). |
| `borderlessButton` | Use .menuStyle(.button) and .buttonStyle(.borderless). |
| `controlActiveState` | Use `EnvironmentValues.appearsActive` instead. |
| `disableAutocorrection` | Use autocorrectionDisabled instead. |
| `navigationBarLeading` | use topBarLeading instead |
| `navigationBarTrailing` | use topBarTrailing instead |
| `presentationMode` | Use isPresented or dismiss |
| `roundedBorder` | Use `textFieldStyle(.bordered)` with `textInputBorderShape(.roundedRectangle)` |
| `sizeCategory` | Use dynamicTypeSize instead. |
| `squareBorder` | Use `textFieldStyle(.bordered)` instead. As of macOS 26, text fields no longer have a rectangular border. |

A deprecation with a real version number is the compiler's to report. It does so once the app's lowest system reaches that version.
