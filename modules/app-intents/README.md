# App Intents module

Use when a person should find a saved result, or start the app's task, without opening the app first. The module lets Spotlight and Siri find the results, behind one switch in Settings that starts off. It also lets Siri and Shortcuts start the task, which needs no switch, because the person asks for it each time.

Skip it when the app keeps nothing worth finding, or when its results are too private to copy into the system's search index even with a person's yes. Search inside the app works without this module: every generated app has the search field.

## Select it

```json
"modules": ["app-intents"]
```

It needs iPhone, iPad, or Mac. The code is in the app target. The watch app and the widgets do not compile it. An app without the module has no App Intents code and no Core Spotlight call.

## What a person gets

| Where | What happens |
| --- | --- |
| The search field above the results | Typing shows only the results that match. Case and accents do not matter. A search with no match says so. This part is in every app, with or without the module. |
| Spotlight | With the switch on, a saved result is meant to be found by title, and tapping it opens the app on that result. Only a device shows that it is. |
| Siri and Shortcuts | "Start in *App name*" runs the same task as the Start button and answers with the saved title. This works with the switch off. A person who adds Open Result to a shortcut picks from their results there. |

## What leaves the app

Nothing, until a person turns on Find Results in Spotlight and Siri in Settings. The switch starts off. Its footer says what the switch does before it is turned on.

| What | Where it goes | What removes it |
| --- | --- | --- |
| The title and date of each result | A Core Spotlight index on this device, named for the app's bundle id and created with the results file's protection class, `completeUnlessOpen` | Deleting the result, turning the switch off, or Erase Everything |

Nothing is sent off the device by this module. A device backup can carry the switch's setting, and the index is rebuilt from the results when the switch is on.

A new field of the result is a new thing that leaves the app. Add it to `EntryEntity` on purpose, then change the footer in `SearchIndexSettings.swift` and the plan's privacy list to say so. A test fails when the entity gains a field without being told.

## How the index follows the results

`ResultsIndex` in `App/SearchIndex.swift` keeps the index in step with the results, through `FirstTask`, so a result saved by Siri with no window open reaches it too.

- The index is the system's copy, not the app's. Deleting a result removes it from the index. A result that was deleted while the app was closed is gone after the next launch, because the first pass of a launch empties the index and adds the results again.
- The app asks the system to remove a result, and the system can fail to confirm. Erase Everything then says some data could not be erased. A record that a removal is owed stays in `Store.searchIndex`, and the app asks again, as it does for crash reports. It asks every 30 seconds while the app runs, and at the next launch.
- That record is written before the switch is saved off or forgotten, so a quit between the two writes still leaves it. It stays until the system confirms a removal, including when the system has no index to reach, and Erase Everything says it is not done until then. A switch that was never on owes nothing, so Erase Everything calls nothing.
- A request to the index that throws may have done part of its work. After one, the app does not know what the index holds, and its next pass empties the index and adds the results again, so a result deleted in between is not left listed.
- While the saved results cannot be read, because the device is locked or a newer version saved them, the app makes no call to the index. An empty list would otherwise wipe it.
- The chart is the `search-index` region of the statechart: `off`, `adding`, `current`, `behind`, `removing`, and `leftover`. `docs/ux/STATES.md` in the app draws it.

## Make it yours

1. Add the fields of your result that a person would search by to `Entry.matches`, and to `EntryEntity`.
2. Add one `AppShortcut` per task worth saying aloud, in `EntryShortcuts`. Apple allows ten per app, and each phrase includes the app's name (App Shortcuts, read 2026-12-14). App Shortcuts are not supported in macOS, so on a Mac the intent still runs from Shortcuts and Spotlight.
3. Say what Siri tells the person in the intent's dialog. Keep it to one short sentence and leave the app's name out, as Apple's Siri page asks (read 2026-12-14).
4. Change the footer when the entity changes.

Every string goes in the String Catalog with a comment. The phrases of an App Shortcut are English only in the starter. The compiler writes them to a table named AppShortcuts, not to the String Catalog (seen in the `ExtractedAppShortcutsMetadata.stringsdata` of a build, 2026-12-15), so the catalog check does not hold them. The Xcode test in `tests/generation/test_localization.py` compares them with what the compiler wrote.

## What it does not do

- It does not use `IndexedEntityQuery`. That needs iOS 27, and the starter's floor is 26.
- It does not answer the system's request to index again, and it does not translate the shortcut phrases.
- It does not search inside the watch app.

## Checks

The tests run on a Mac and an iPhone Simulator against a stand-in for the index that records every call, so each test asks what the index holds after each step. They cover the Start intent against the button on one store, the switch's first state, delete, turning off, Erase Everything, a removal the system does not confirm, a result saved during a removal, a quit between the switch and the removal, an erase while the system has no index, a request that half worked, and results the app cannot read.

Only a device shows what Spotlight lists. Apple says "Spotlight indexing depends on device behavior that doesn't always match Simulator" ([Verifying your App Intents implementation](https://developer.apple.com/documentation/appintents/verifying-your-app-intents-implementation), read 2026-12-14). The gates `app-intents-index-removal` and `app-intents-off-by-default` in the contract are for a device. `failures.md` lists each failure with the check that catches it, and says which were not run.

## Sources

Read on 2026-12-14: [App Intents](https://developer.apple.com/documentation/appintents), [Making app entities available in Spotlight](https://developer.apple.com/documentation/appintents/making-app-entities-available-in-spotlight), [Verifying your App Intents implementation](https://developer.apple.com/documentation/appintents/verifying-your-app-intents-implementation), [App Shortcuts](https://developer.apple.com/design/human-interface-guidelines/app-shortcuts), [Siri](https://developer.apple.com/design/human-interface-guidelines/siri), [Searching](https://developer.apple.com/design/human-interface-guidelines/searching), [Search fields](https://developer.apple.com/design/human-interface-guidelines/search-fields). `reference.md` names the sentence each one supports.
