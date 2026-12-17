# Pins module

Use when a person comes back to the same few results and the list is long enough that they scroll for them. A pinned result stays at the top until the person lets it go. A person who never pins anything sees the list exactly as it is without this module.

## What the starter gives you

Selecting this module adds `App/Pins.swift` and `App/PinViews.swift` to the iPhone, iPad, and Mac app:

- Swipe a row toward the leading side to reveal Delete and Pin or Unpin. A full swipe deletes the result. The system mirrors these actions in right-to-left languages. On iPhone, the three-line menu opens with a swipe in the opposite direction. When the menu can open, the row waits for it to check the swipe direction.
- Pinned results come first, the one pinned last on top. The rest stay newest first. Each pinned row shows a small pin that VoiceOver reads as "Pinned".
- The same action is in the row's context menu and as a button in the result's detail. The swipe is never the only way. Apple's Gestures page, read 2026-12-15, says a custom gesture should be "Not the only way to perform an important action in your app or game", and lists the swipe as the way to "Reveal actions and controls".
- Delete uses the same call and Undo as before. Apple's page for `swipeActions`, read 2026-12-15, says that once a row has swipe actions of its own, SwiftUI "no longer synthesizes the Delete actions" that `onDelete` gives, and that the builder becomes responsible for a Delete. So the module adds the Delete itself. `onDelete` stays for the Delete key and for edit mode.
- A search keeps the order. It filters the pinned and the unpinned results alike.
- A row moves to its new place from where it is. With Reduce Motion on, it changes place without moving.

The list keeps its one `Section`. Pinned rows are the first rows of the same list, with no second section and no header. A section that becomes empty loses its last row in one frame, which `RootView.swift` explains at its footer.

The pin is not part of `Entry`. `Store.pins` keeps it in UserDefaults under `pins.pinned`, as each result's id and the time it was pinned in seconds since 1970. The results file has the same form with this module on or off, and the sync records do not change. Pins stay on this device. A backup restores them with the results, and no other device sees them.

A removed result takes its pin with it. Undo brings the result back under a new id, and `FirstTask.restoration` names the old id and the new one, so the pin moves to the new id with its old time. The pin of a result that is gone is forgotten at the next launch, but never while `FirstTask.stored` is not `.readable`. A locked device and a newer version's file both show an empty list, and the results are then unknown, not gone.

Export Your Data lists the pins under `settings`. Erase Everything removes them.

The swipe has the system's own feel, and the starter adds no haptic. `resultFeedback` in `EntryViews.swift` keeps its two.

## Tint

The pin and the swipe button use the app's accent. Apple's Notes and Messages draw their pin button in yellow. That comes from using those apps, and no Apple page was read for it, so it is not confirmed. The system yellow on a white row reads about 1.5 to 1 (#FFCC00 on white, from the sRGB contrast formula). A symbol that carries meaning needs 3 to 1, so the starter does not draw the mark in yellow. A product that has design tokens gets an accent that `tooling/design.py` holds to 3 to 1 or more against its page and its surface in each appearance. A product with none has the system accent, whose blue reads about 4 to 1 on white. A builder who wants yellow should check the number in light first.

## Decide

- Whether pins follow the person to another device. The starter says no, and the sync option does not carry them.
- The mark and its color. The mark is `pin.fill` in the accent. Replace it in `PinMark` in `App/PinViews.swift`.
- A limit on pins, if the product needs one. The starter has none.
- Whether a key pins the selected result. The starter has none. No Apple page read for this module names a key for it.

## Facts and where they come from

- `swipeActions(edge:allowsFullSwipe:content:)` is in the iOS 27.3 SDK's `SwiftUI.swiftmodule/arm64e-apple-ios.swiftinterface`, read 2026-12-15, and Apple's page for it says the full swipe performs the first action by default and applies the fill symbol variant to labels.
- `pin`, `pin.fill`, `pin.slash`, and `pin.slash.fill` are in `CoreGlyphs.bundle`'s `name_availability.plist` of macOS 27 as symbols from 2019, so iOS 13, macOS 10.15, read 2026-12-15.

## Test

Test the order with search typed and not, a delete at a row of the shown order, a removal and its Undo, a relaunch with a locked device, Erase Everything, and the export. A swipe in the middle of a row's move, VoiceOver, Reduce Motion, the largest text size, a right to left language, and the pin in light and dark each need a device.

Sources checked 2026-12-15: [`swipeActions(edge:allowsFullSwipe:content:)`](https://developer.apple.com/documentation/swiftui/view/swipeactions(edge:allowsfullswipe:content:)), [Gestures](https://developer.apple.com/design/human-interface-guidelines/gestures).
