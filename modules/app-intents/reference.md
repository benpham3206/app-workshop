# App Intents reference

## The best real work

Every row names an Apple page read on 2026-12-14. A capture of Apple's own apps was not available to this work, so the numbers below are Apple's sentences and the SDK's declarations.

| Property | Reference | What it does |
| --- | --- | --- |
| A search field that filters in place | [Searching](https://developer.apple.com/design/human-interface-guidelines/searching) | "Aim to make your app's content searchable through a single location." "search acts as a filter on the current view when searching your songs and albums in the iOS Music app." |
| What the field searches | [Search fields](https://developer.apple.com/design/human-interface-guidelines/search-fields) | "Use placeholder text to help people know what they can search for." "If possible, start search immediately when a person types." |
| Typing leaves no history | [Searching](https://developer.apple.com/design/human-interface-guidelines/searching) | "Take privacy into consideration before displaying search history." The app keeps no search history. |
| The state with no match | [`ContentUnavailableView.search(text:)`](https://developer.apple.com/documentation/swiftui/contentunavailableview/search(text:)) | The system's own view for a search state, shown when the results are empty and the text is not. |
| Matching ignoring case and accents | [`localizedStandardContains(_:)`](https://developer.apple.com/documentation/foundation/nsstring/localizedstandardcontains(_:)) | "a case and diacritic insensitive, locale-aware search." |
| Entities in Spotlight | [Making app entities available in Spotlight](https://developer.apple.com/documentation/appintents/making-app-entities-available-in-spotlight) | Conform to `IndexedEntity`, index through a named `CSSearchableIndex`, and give each entity an `OpenIntent`. "use a named CSSearchableIndex type and not the default index." Indexing an id already in the index "updates the existing entry". |
| What to offer Siri | [Siri](https://developer.apple.com/design/human-interface-guidelines/siri) | "Instead of telling Spotlight about all of your app's content, consider things that are particularly relevant to someone's personal context." The app offers results only after a person turns the switch on. |
| A reply Siri can speak | [Siri](https://developer.apple.com/design/human-interface-guidelines/siri) | "Keep responses as succinct as possible." "Omit your app name from responses." "Help people understand errors and failures." |
| App Shortcuts | [App Shortcuts](https://developer.apple.com/design/human-interface-guidelines/app-shortcuts) | "Offer App Shortcuts for your app's most common and important tasks." "You have to include your app name" in a phrase. "Each app can include up to 10 App Shortcuts." "App Shortcuts aren't supported in macOS." |
| Removing an entity | [`deleteAppEntities(identifiedBy:ofType:)`](https://developer.apple.com/documentation/corespotlight/cssearchableindex/deleteappentities(identifiedby:oftype:)) and [`deleteAllSearchableItems(completionHandler:)`](https://developer.apple.com/documentation/corespotlight/cssearchableindex/deleteallsearchableitems(completionhandler:)) | The first removes the entities with the given ids. The second calls back when the request "has been journaled", and "the request may not have completed". |
| What a Simulator can show | [Verifying your App Intents implementation](https://developer.apple.com/documentation/appintents/verifying-your-app-intents-implementation) | "Spotlight indexing depends on device behavior that doesn't always match Simulator. Validate Spotlight integration and entity discoverability on a physical device." |

Symbols were confirmed in the installed SDK (Xcode 27.2, iPhoneOS 27.2) before use: `IndexedEntity`, `OpenIntent`, `AppEntity`, `EntityStringQuery`, `AppShortcutsProvider`, `AppDependencyManager`, `IntentDialog`, and `CSSearchableIndex.indexAppEntities(_:priority:)`, `deleteAppEntities(identifiedBy:ofType:)`, `deleteAppEntities(ofType:)`. `IndexedEntityQuery` needs iOS 27 and the starter's floor is 26, so the module does not use it.

## The default without these

A hand-built search bar, a search history list, a separate screen for results, a second copy of the matching rules for Spotlight, an intent that saves its own copy of the result, results offered to Spotlight at first launch, and a delete in the app that leaves the Spotlight entry behind. None of that is here.
