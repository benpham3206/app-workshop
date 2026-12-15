# Reference: a generated app in another language and at every ability

Property: what the first screen does with a long title at the largest text size.
Match: Apple's Settings on the iOS 27.2 Simulator at the largest accessibility text size, for the title "Privacy & Security". Source: captured 2026-12-14 on the iOS 27.2 Simulator with Xcode 27.2, saved by the maker in the scratchpad as `privacy-security-ax5.png` (not kept in this repository; Apple's screen).
Measured: the title wraps onto two lines inside the content and is not cut off; the navigation bar holds only the back button; the root list's row labels wrap and hyphenate ("Ac-count"). The large title "Settings" fits on one line.
Take: wrap the title in the content when the text size is an accessibility size. Leave: Apple's icons and layout.
Default to avoid: `navigationTitle(Product.name)` alone, which cuts "Neutral Preview" to "Neutral Prev..." at the largest size (measured in `app-results-large.png` from `make see` on 2026-12-14).

Property: the pseudolanguages Apple names for testing an interface.
Match: Apple's "Preparing your interface for localization", read 2026-12-14: the Double-Length Pseudolanguage "doubles the length of localizable strings to test whether views adjust their size and position", and the Right-to-Left Pseudolanguage "simulates a right-to-left writing direction to test whether views flip accordingly". Xcode 27.2 passes `-NSDoubleLocalizedStrings YES` for the first, and `-AppleTextDirection YES -NSForceRightToLeftWritingDirection YES` for the second (read from the strings in `IDEFoundation.framework`, 2026-12-14).
Measured: Foundation reads `NSDoubleLocalizedStrings` once per process, on the first lookup. Set before that lookup, as an argument, an environment variable, or a default, it doubles a found string. Set after, it does nothing (a macOS command line test on 2026-12-14, `tests` not kept). On the iOS 27.2 simulator that day, a `TEST_RUNNER_` environment variable did not reach the app, and a default written with `xcrun simctl spawn <id> defaults write <bundle id> NSDoubleLocalizedStrings -bool YES` doubled every string the app looked up ("Start Start" on the first screen).
Take: the same flags Xcode sets. Leave: a home-made doubling of the text, which would not reach the strings SwiftUI looks up.
Default to avoid: pictures drawn with a longer English sentence typed in by hand.

Property: what an accessibility audit reports.
Match: `XCUIApplication.performAccessibilityAudit(for:_:)`, in the Xcode 27.2 SDK header `XCUIApplication.h`, read 2026-12-14: it "runs an accessibility audit on the current view" and fails the test for each issue, and the handler "can be used to determine whether or not an issue should be recorded. To prevent an issue from recorded, return YES". Each issue carries its element, `compactDescription`, `detailedDescription`, and `auditType`.
Measured: audit types in `XCUIAccessibilityAuditTypes.h`: contrast, element detection, hit region, sufficient element description, and on iOS Dynamic Type, text clipped, and trait.
Take: the audit as Apple ships it, all types. Leave: our own list of rules.
Default to avoid: a filter that returns true for a whole audit type.

Property: right-to-left interface behavior.
Match: Apple's Human Interface Guidelines "Right to left", read 2026-12-14: "System-provided UI frameworks support right-to-left (RTL) by default", "a back button must point to the right", flip controls that show progress, do not reverse the digits of a number, do not flip logos.
Take: check each picture against those sentences. Leave: any layout rule the page does not state.
Default to avoid: reading the left-to-right picture and assuming the flipped one is right.
