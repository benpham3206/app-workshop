<!-- Rendered from core/principles/app-behaviors.json by `make design-guide`. Edit the JSON. -->

# What an app people like does

An app people like behaves the way they expect, never makes them wait or wonder, never loses their work, and gets out of the way. Most of that is a short list of rules you can check. For each rule, this page says what the starter already does, what checks it, and what is left for the product. Keep each one true as the app grows.

## Respond instantly

### Show the press when the finger lands.

A button that reacts only after release feels broken.

- **The starter:** Every control is a system button, which highlights on touch down. A second tap while the work runs returns the running work instead of starting another.
- **Open first:** `templates/starters/apple/Shared/EntryViews.swift`
- **Checked by:** `templates/starters/apple/AppTests/FirstTaskTests.swift`, gate `device-journey`

### Update the screen before the network answers.

When someone saves, show it saved, then put it right quietly if the server says no.

- **The starter:** The starter's work is local. A deleted result leaves the list at once, and Undo brings it back.
- **Open first:** `templates/starters/apple/Shared/FirstTask.swift`
- **Checked by:** `templates/starters/apple/AppTests/FirstTaskTests.swift`
- **Still yours:** No starter code talks to a server. When the product does, show the change first and reverse it with a message if the server refuses.

### Hide short waits and show long ones.

A spinner that flashes for a blink reads as a glitch. Past about 300 ms, show a placeholder shaped like what is coming, and a way to stop if it can take seconds.

- **The starter:** `FirstTask.isSlow` turns true after 300 ms. Only then does a row appear in the result's place, with Stop. Work that ends sooner shows no progress at all.
- **Open first:** `templates/starters/apple/Shared/FirstTask.swift`
- **Checked by:** `templates/starters/apple/AppTests/FirstTaskTests.swift`
- **Apple:** [Loading](https://developer.apple.com/design/human-interface-guidelines/loading), read 2026-12-13

## Never lose their work

### Save as they go.

Nobody should have to press Save to keep what they made.

- **The starter:** `FirstTask` saves the results after every change. There is no Save button.
- **Open first:** `templates/starters/apple/Shared/EntryStore.swift`
- **Checked by:** `templates/starters/apple/AppTests/EntryStoreTests.swift`, gate `data-safety`

### Offer Undo instead of "Are you sure?"

Do the action right away and let the person take it back. Keep a confirmation for an action that cannot be reversed.

- **The starter:** Delete removes the result with no dialog and registers Undo and Redo. `make check` notes a string that asks "Are you sure" as advice, because an uncommon action that cannot be undone still needs a confirmation.
- **Open first:** `templates/starters/apple/Shared/FirstTask.swift`
- **Checked by:** `templates/starters/apple/AppTests/FirstTaskTests.swift`, `make check`
- **Still yours:** On iPhone, Undo is a shake or a three-finger tap. Show an Undo button for a few seconds when the product deletes something that matters.
- **Apple:** [Alerts](https://developer.apple.com/design/human-interface-guidelines/alerts), read 2026-12-13

### Survive interruptions.

A call, a crash, a dead battery, or a closed app should bring the person back to where they were.

- **The starter:** Results are read back at launch. Each save is atomic, so one that is cut short leaves the last complete file. A file this build cannot read is set aside, never overwritten, and a second one is kept beside the first.
- **Open first:** `templates/starters/apple/Shared/EntryStore.swift`
- **Checked by:** `templates/starters/apple/AppTests/EntryStoreTests.swift`, gate `data-safety`
- **Still yours:** The selected result and work that was running are not restored after the system ends the app.
- **Apple:** [Launching](https://developer.apple.com/design/human-interface-guidelines/launching), read 2026-12-13

### Keep it through an update.

An update, or a newer copy on another device, should never empty the list.

- **The starter:** Saved files carry a version. An older one is upgraded beside the file, read back, and then renamed over it. A newer version's file is kept byte for byte, and the person is told to update.
- **Open first:** `templates/starters/apple/Shared/VersionedFile.swift`
- **Checked by:** `templates/starters/apple/AppTests/StoresTests.swift`, gate `data-safety`
- **Still yours:** When a saved field changes, raise the store's version and add the step from the old form.

### Let them take it with them.

What they made is theirs, so give it to them in a file another app can read.

- **The starter:** Settings has Export Your Data: one JSON file through the share sheet, with every result, answer, and saved crash report.
- **Open first:** `templates/starters/apple/App/DataExport.swift`
- **Checked by:** `templates/starters/apple/AppTests/YourDataTests.swift`
- **Still yours:** There is no import. Add one when the product should move data between devices without sync.

### Erase everything when they ask.

A change of mind should leave nothing behind on the device.

- **The starter:** Erase Everything in Settings says what goes and confirms once. It ends crash report consent, then clears every store in `Stores.swift`. `make check` reports code that keeps something outside that list.
- **Open first:** `templates/starters/apple/App/YourData.swift`
- **Checked by:** `templates/starters/apple/AppTests/YourDataTests.swift`, `make check`
- **Still yours:** An iPhone's erase does not reach the watch app's results. Data on your server or in iCloud needs its own deletion, and an app with accounts must offer account deletion.
- **Apple:** [App Review Guidelines, 5.1.1](https://developer.apple.com/app-store/review/guidelines/), read 2026-12-14

## Always show where they are

### Every screen answers four questions.

Where am I, what can I do here, what just happened, and how do I get back.

- **The starter:** A navigation title, one prominent action, the result arriving in the list, and the system's own back and close.
- **Open first:** `templates/starters/apple/App/RootView.swift`
- **Checked by:** gate `native-review`

### Design every state, not just the full one.

Empty, loading, error, offline, permission denied, and signed out each need a screen.

- **The starter:** Each phase in the statechart says what the person sees and the action that moves them on. The workshop refuses a chart with a phase nobody can reach or leave, and code that switches over the phases has no `default`.
- **Open first:** `core/statechart/app.json`
- **Checked by:** `make verify`, gate `native-review`
- **Still yours:** The starter has idle, working, and failed. Offline and signed out are the product's to add as phases.

### Make errors say what to do.

"Couldn't save. You're offline. It will save when you reconnect." beats "Error 500".

- **The starter:** A failure shows what went wrong and Try Again. `make check` reports a string that shows an error code.
- **Open first:** `templates/starters/apple/Shared/EntryViews.swift`
- **Checked by:** `templates/starters/apple/AppTests/FirstTaskTests.swift`, `make check`
- **Still yours:** The message is the error's own description. Write one for each failure the product can have.
- **Apple:** [Feedback](https://developer.apple.com/design/human-interface-guidelines/feedback), read 2026-12-13

### Let a person search the list where it is.

A list that grows is found by typing, not by scrolling. One field that filters in place is the place people look.

- **The starter:** The results list has the system's search field, with a placeholder that says what it searches. Case and accents do not matter. A search with no match shows the system's no-results view with what was typed. Nothing logs the query, saves it, or shows it again after a relaunch.
- **Open first:** `templates/starters/apple/App/RootView.swift`
- **Checked by:** `templates/starters/apple/AppTests/EntrySearchTests.swift`, `templates/starters/apple/AppTests/SearchShots.swift`
- **Still yours:** Add each field of your result that a person would search by. A search over a large store may need an index of its own.
- **Apple:** [Searching](https://developer.apple.com/design/human-interface-guidelines/searching), read 2026-12-14

## Ask at the right moment

### Ask for permission when the person tries to use the feature.

Someone asked at the moment of use says yes. Someone asked at launch says no.

- **The starter:** The reminder asks when its switch is turned on, and a sensor asks when its switch is turned on. Nothing asks at launch. A denied permission shows a link to Settings.
- **Open first:** `templates/starters/apple/App/Reminder.swift`
- **Checked by:** gate `privacy`
- **Apple:** [Privacy](https://developer.apple.com/design/human-interface-guidelines/privacy), read 2026-12-13

### Don't show a tutorial wall.

Put the first useful result one tap away, and teach inside the screen.

- **The starter:** The app opens on its content, with no sign-in and no tour. The empty state says what is missing and holds the one action that fixes it.
- **Open first:** `templates/starters/apple/Shared/EntryViews.swift`
- **Checked by:** gate `first-flow`
- **Apple:** [Onboarding](https://developer.apple.com/design/human-interface-guidelines/onboarding), read 2026-12-13

### Send few notifications, and only ones they asked for.

Each one should lead to something the person wants.

- **The starter:** Each kind of notification has a switch on the Notifications screen and is off until the person turns it on. Each schedule keeps one id, so a new time replaces the old one, and a locked screen shows none of the person's words until they allow it.
- **Open first:** `templates/starters/apple/App/Reminder.swift`
- **Checked by:** gate `native-review`
- **Still yours:** No test reads the reminder's request. A person checks that it repeats every day at the chosen minute, that a new time replaces the old one, and that the lock screen shows the product name and a fixed line, never a result.
- **Apple:** [Managing notifications](https://developer.apple.com/design/human-interface-guidelines/managing-notifications), read 2026-12-13

### Offer nothing to Spotlight or Siri until the person says yes, and take it back when they say so.

The system's index is outside the app. A result that stays there after its owner deleted it is a leak.

- **The starter:** With the app-intents module, one switch in Settings starts off and its footer names what leaves the app. Until it is on, no call reaches the index. Deleting a result, turning the switch off, and Erase Everything each remove from the index. A removal the system does not confirm is recorded, reported by Erase Everything, and asked again.
- **Open first:** `templates/starters/apple/App/SearchIndex.swift`
- **Checked by:** `templates/starters/apple/AppTests/SearchIndexTests.swift`, `templates/starters/apple/AppTests/EntryIntentsTests.swift`, gate `privacy`
- **Still yours:** Only a device shows what Spotlight lists and when it stops listing a removed result, and the module's contract has a gate for each. Each field you add to the entity is one more thing that leaves the app, so change the switch's words and the privacy plan with it.

## Act like the platform

### Use the system's own controls.

People already know navigation stacks, toolbars, sheets, and swipe actions, and they come with accessibility, Dynamic Type, and Dark Mode.

- **The starter:** System navigation, lists, forms, toolbars, sheets, alerts, and SF Symbols only.
- **Open first:** `templates/starters/apple/App/RootView.swift`
- **Checked by:** gate `native-review`

### Keep the same thing in the same place.

If two things look alike, they must behave alike.

- **The starter:** Start in the toolbar, in the menu bar, and in the empty state runs one function. Every platform shows a result with the same row and the same detail.
- **Open first:** `templates/starters/apple/Shared/EntryViews.swift`
- **Checked by:** gate `native-review`

### Respect the system settings.

Reduce Motion, larger text, and Low Power Mode are real people asking for something.

- **The starter:** Text styles and system controls follow the text size, contrast, and transparency settings. The optional mascot and badge notice change in place when Reduce Motion is on.
- **Open first:** `templates/starters/apple/Shared/EntryViews.swift`
- **Checked by:** gate `device-journey`
- **Still yours:** Nothing in the starter reads Low Power Mode, because it does no background or repeated work. Check it before adding any.
- **Apple:** [Accessibility](https://developer.apple.com/design/human-interface-guidelines/accessibility), read 2026-12-13

### Put the settings where people look for them.

A setting nobody can find is a setting nobody has. One button with one job says what it opens; a catch-all menu does not.

- **The starter:** On iPhone and iPad one toolbar button opens every setting in one tap, and it never moves into an overflow menu. The identity chooses its picture: a gear named Settings for a technical app, three lines named Menu for an app led by its look. On Mac the settings are the Settings window in the app menu, with Command-Comma.
- **Open first:** `templates/starters/apple/App/RootView.swift`
- **Checked by:** `tests/generation/test_scaffold.py`, gate `native-review`
- **Still yours:** Apple Watch has no settings screen, because the watch app has no setting of its own. A task's own option belongs beside the task, not here.
- **Apple:** [Settings](https://developer.apple.com/design/human-interface-guidelines/settings), read 2026-12-13

## Make it feel good, with a reason each time

### Let motion start from where things are.

It stops where the finger left it. Never animate something that is appearing for the first time.

- **The starter:** A change to the list moves rows from their places. Nothing animates on first appearance, and nothing loops.
- **Open first:** `design/motion/README.md`
- **Checked by:** gate `native-review`
- **Apple:** [Motion](https://developer.apple.com/design/human-interface-guidelines/motion), read 2026-12-13

### Fire a haptic only on a result someone cares about.

It lands on the same frame as the change on screen.

- **The starter:** `resultFeedback` plays one haptic when a result lands and another when the work fails. Nothing else in the starter plays one.
- **Open first:** `templates/starters/apple/Shared/EntryViews.swift`
- **Checked by:** `templates/starters/apple/AppTests/FirstTaskTests.swift`, gate `device-journey`
- **Apple:** [Playing haptics](https://developer.apple.com/design/human-interface-guidelines/playing-haptics), read 2026-12-13

### Cut every decoration that does nothing.

A flourish has to show a state change or lead to an action.

- **The starter:** `make check` notes emoji and selling words in a string as advice, and still passes. The Decoration row of the native review covers the rest.
- **Open first:** `config/capabilities/copy-rules.json`
- **Checked by:** `make check`, gate `native-review`

## Then watch real people

### Watch five people use it without your help.

The rules above get to "nothing annoys me". Liking it comes from fixing the spot where each person hesitates.

- **The starter:** The first flow is written before it is built, and the device-journey gate asks for a run on a real device.
- **Open first:** `templates/generated-app/docs/ux/FLOWS.md`
- **Checked by:** gate `device-journey`
- **Still yours:** No check can do this. Record each hesitation in `docs/ux/FLOWS.md` and fix it.
