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

## Guidance

| Rule | `make check` reports code that | Apple's sentence |
| --- | --- | --- |
| `text-style` | sets a font size that ignores the text size people chose | "Using text styles with the system fonts also ensures support for Dynamic Type and larger accessibility type sizes (where available), which let people choose the text size that works for them." [Human Interface Guidelines: Typography](https://developer.apple.com/design/human-interface-guidelines/typography), read 2026-12-13 |
| `adaptive-color` | writes a color as numbers, so it stays the same in light, dark, and increased contrast | "When you need a custom color, add a Color Set asset to your app’s asset catalog in Xcode, and specify the bright and dim variants of the color. Avoid using hard-coded color values or colors that don’t adapt." [Human Interface Guidelines: Dark Mode](https://developer.apple.com/design/human-interface-guidelines/dark-mode), read 2026-12-13 |
| `both-appearances` | locks the app to one appearance, whatever the person chose for the system | "Ensure that your app looks good in both appearance modes." [Human Interface Guidelines: Dark Mode](https://developer.apple.com/design/human-interface-guidelines/dark-mode), read 2026-12-13 |
| `status-bar-visible` | hides the status bar for good, so people must leave the app to see the time or their connection | "Avoid permanently hiding the status bar." [Human Interface Guidelines: Status bars](https://developer.apple.com/design/human-interface-guidelines/status-bars), read 2026-12-13 |
| `permission-in-context` | asks for a permission in the file that starts the app, before people have reached the feature that needs it | "Avoid requesting permission at launch unless the data or resource is required for your app to function." [Human Interface Guidelines: Privacy](https://developer.apple.com/design/human-interface-guidelines/privacy), read 2026-12-13 |
| `reduce-motion` | repeats an animation without reading the Reduce Motion setting | "People who are prone to these effects can turn on the Reduce Motion accessibility setting. When this setting is active, ensure your app or game responds by reducing automatic and repetitive animations, including zooming, scaling, and peripheral motion." [Human Interface Guidelines: Accessibility](https://developer.apple.com/design/human-interface-guidelines/accessibility), read 2026-12-13 |
| `unchecked-sendable` | turns off the compiler's data-race check for this type | "You are responsible for the correctness of unchecked sendable types, for example, by protecting all access to its state with a lock or a queue." [Sendable](https://developer.apple.com/documentation/swift/sendable), read 2026-12-13 |
| `detached-task` | starts a task that inherits no priority, no task-local values, and no cancellation | "Don’t use a detached unstructured task if it’s possible to model the operation using structured concurrency features like child tasks." [Task.detached(name:priority:operation:)](https://developer.apple.com/documentation/swift/task/detached(name:priority:operation:)-795w1), read 2026-12-13 |
| `fixed-date-format` | sets a date format string without a fixed locale, so the result changes with the person's region and calendar | "For most fixed formats, you should also set the locale property to a POSIX locale ("en_US_POSIX"), and set the timeZone property to UTC." [DateFormatter](https://developer.apple.com/documentation/foundation/dateformatter), read 2026-12-13 |
| `observation` | uses the older ObservableObject data flow, which redraws a view when any published property changes | "To adopt Observation in an existing app, begin by replacing ObservableObject in your data model type with the Observable() macro." [Migrating from the Observable Object protocol to the Observable macro](https://developer.apple.com/documentation/swiftui/migrating-from-the-observable-object-protocol-to-the-observable-macro), read 2026-12-13 |
| `watch-progress` | shows a spinner with no end on Apple Watch, where it keeps people looking at their wrist | "Avoid displaying an indeterminate progress indicator — such as a loading indicator — in a watchOS app." [Human Interface Guidelines: Feedback](https://developer.apple.com/design/human-interface-guidelines/feedback), read 2026-12-13 |
| `private-error-description` | makes a dynamic error description public in a log | "If you must include dynamically generated data in your messages, redact any values that contain sensitive user information." [Generating log messages from your code](https://developer.apple.com/documentation/os/generating-log-messages-from-your-code), read 2026-12-13 |
| `resizable` | opts the app out of resizing with a key Apple deprecated | "Starting in iPadOS 26, UIRequiresFullScreen and its associated compatibility mode are deprecated and will be ignored in a future release." [TN3192: Migrating your app from the deprecated UIRequiresFullScreen key](https://developer.apple.com/documentation/technotes/tn3192-migrating-your-app-from-the-deprecated-uirequiresfullscreen-key), read 2026-12-13 |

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
