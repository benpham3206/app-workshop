# Every language and every ability failures

Write these checks before the first edit. They run against the starter's files and against a generated app on an iPhone Simulator.

A builder generates an app and adds a second language, a right-to-left language, or a person who uses larger text or VoiceOver, and the first screen, Settings, and the first-run questions still work.

- A string a person reads is in the Swift and not in the String Catalog, so a translator never sees it. Gate: every literal that SwiftUI or `String(localized:)` looks up appears as a key in `Shared/Localizable.xcstrings`, and a planted `Text("Planted")` in a starter file fails the test. Kind: offline.
- A catalog key that no file uses stays behind, so a translator is paid for words the app never shows. Gate: every key of the catalog is found in a file of the generated app, and an app without a module has none of that module's keys. Kind: offline.
- A catalog entry has no comment, so a translator cannot tell what the words are for. Gate: every entry has a non-empty comment. Kind: offline.
- A displayed word is a plain `String`, so SwiftUI never looks it up (the sensor names and purposes, "Not on this device", the pages' titles). Gate: in the doubled-string pictures, every word on the first screen is twice as long as in the plain picture, and the Settings audit run in the doubled language finds no unlocalized word. Kind: offline review of the pictures.
- Two plural or number forms are joined from pieces. Gate: no starter file builds a count with `+`, `joined`, or a literal "s"; a count in a phrase is one catalog key with its number as an argument. Kind: offline.
- A date, time, or number is formatted by hand. Gate: no starter file calls `DateFormatter`, `String(format:)`, or `NumberFormatter` for display. Kind: offline.
- The first screen does not flip right to left: the Settings button, the Start button, or the list's text stays on the wrong side. Gate: the right-to-left picture of each state has the toolbar buttons swapped and the row text right-aligned, read side by side with the left-to-right picture. Kind: review.
- Strings twice as long cut off a word or a title. Gate: the doubled picture of each state has no ellipsis in a title or a button. Kind: review, and the audit's text-clipped check.
- A title is cut off at the largest text size ("Neutral Prev..."). Gate: at accessibility size 5 the whole product name is on screen, wrapped, as Apple's Settings does for "Privacy & Security". Kind: review of the large picture, and the audit's text-clipped and Dynamic Type checks.
- Apple's accessibility audit finds a fault on the first screen, in Settings, or in a first-run question. Gate: `make audit` reports no issue on each of the three, and a planted unlabeled control makes it fail. Kind: offline on a Simulator.
- A filter on the audit hides a real fault. Gate: a filtered issue names its exact element and its audit type, and the test fails when the filter matches an issue it was not written for. Kind: offline.
- `make see` becomes slow enough that nobody runs it. Gate: the run with the two new looks takes no more than 25 percent longer than the run before, measured on the same Mac. Kind: offline.
- A starter file that this change touches no longer builds or passes on iPhone or Mac. Gate: `make test` on iPhone and on Mac pass. Kind: offline on a Simulator.
- Copy says more than the code does. Gate: the changelog line and every comment state only what is built. Kind: review.

Evidence: the pictures under `.build/see/shots/` of a generated app, the audit's output before and after, and the failing and passing test runs in the report. Not covered: a real translation (the catalog is ready for one and ships none), VoiceOver read aloud on a device, and any language whose strings the owner has not supplied.
