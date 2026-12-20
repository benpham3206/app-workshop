# App Intents failures

Write these checks before the module's code. They run against the generated app on a Mac and an iPhone Simulator, and against the files the factory writes.

A person who has saved results finds one without opening the app: in the search field above the list, in Spotlight, or by asking Siri to start the task. They can turn the Spotlight and Siri part off, and a result they delete or erase is gone from it.

"The index" below is Core Spotlight's index of the app's results. A test double for it records every call, so a test asks what the index holds after each step. Only a device shows what Spotlight itself lists, so those gates are marked live.

## The Start intent

- The Start intent and the Start button do different things, so a spoken request gives a different result than a tap. Gate: against one results file, the intent and the button each save a result with the same title, the file read back holds both, and a failing task gives the same failure words on both. Kind: offline.
- The intent runs before the first run is finished and saves a result the person has not set up for. Gate: with the first-run module and an open first run, the intent saves nothing and throws words that say to finish the questions in the app. Kind: offline.
- The intent runs twice at once and saves two results. Gate: two concurrent runs save one result and return the same id. Kind: offline.
- The saved results cannot be read, because the device is locked or a newer version saved them, and the intent says nothing useful or writes over them. Gate: with each, the intent saves nothing, the file is byte for byte the same, and the intent's words say that the results are safe and what to do next, as the list screen does for that state. Kind: offline.
- The app was started while the device was locked and kept running with no window, so after an unlock every request still says it is locked, or that a saved result is gone. Gate: with a file that opens after the first read, and no window, the next Start saves beside the kept result, and opening the kept result asks for it. While it is locked, opening and finding say locked and never gone. Kind: offline.
- The first-run answers cannot be read on a locked device, and the intent says to finish questions the person has answered. Gate: with locked answers the reason is the lock, and after they open there is none. Kind: offline.
- Siri does not know the phrase, or says something other than what happened. Gate: the phrase appears in Shortcuts and Spotlight on a device, and Siri's reply names the saved result. Kind: live.

## What leaves the app

- Something is offered to the index before the person says yes. Gate: on a first launch with results saved, the switch is off, the test double has recorded no call, and no preference key of the index exists. Kind: offline.
- The switch's words leave out what is offered or where it goes. Gate: the footer names the title and date of each result, the index on this device, and Spotlight and Siri; and says that turning it off, deleting a result, or erasing removes it. A reviewer who sees only the screen confirms each claim is true of the code. Kind: review.
- Spotlight indexing is not available and the switch looks usable. Gate: with the test double reporting it unavailable, the switch cannot be turned on, the settings say why, and the double records no call. Kind: offline.
- A query typed in the search field is logged or kept. Gate: no logging call in the search code names the query, and the query lives in view state only, which a relaunch loses. Kind: offline.

## What stays in the index

- A result the person deletes still shows in Spotlight. Gate: after the delete, with the switch on, the double holds no entity with that id, and a removal for it was recorded. Kind: offline for the call, live for Spotlight.
- Erase Everything leaves results in the index. Gate: after the erase the double holds nothing, the switch is off, and no preference key of the index is left. Kind: offline for the call, live for Spotlight.
- Turning the switch off leaves results in the index. Gate: after turning it off the double holds nothing, and a result added afterwards is not offered. Kind: offline for the call, live for Spotlight.
- The system cannot confirm a removal and the app says it is done. Gate: with a double whose removal throws, Erase Everything ends in its failed state, the record of the unconfirmed removal stays, and a later retry calls the removal again and clears the record. Kind: offline.
- A result is saved while the index is being cleared and lands in it. Gate: with a double that pauses inside the removal, a result saved during the pause is not in the double afterwards when the switch is off, and is in it when the person turned the switch back on. Kind: offline.
- A write to the index fails and the person believes search works. Gate: with a double whose write throws, the settings say the system has not confirmed the latest results, and a retry after the fault clears leaves the double holding every result. Kind: offline.
- Results the app cannot read yet empty or fill the index. Gate: while the file is locked or from a newer version, the app makes no index call; after the file reads, the index holds every result. Kind: offline.
- A result the person erased is back in the index after the next launch. Gate: a launch with the switch on and an unconfirmed removal recorded clears the index before it adds anything. Kind: offline.
- The app quits right after the person turns the switch off, or erases, and the results stay in the index for good. Gate: a run that stops after the switch is saved and before its worker runs leaves a record that a removal is owed; the next launch empties the double, and an erase in that state says it is not done. Kind: offline.
- Erase Everything says it is done when the system had no index to reach. Gate: with the double unavailable and the switch on, the erase ends in its failed state, the record stays, and the removal is made when the double is available again. A switch that was never on owes nothing, and an erase then records no call. Kind: offline.
- A result deleted after a request that half worked stays listed. Gate: with a double whose add takes its results and then throws, a result deleted afterwards is not in the double once the next pass ends. Kind: offline.
- A removal Spotlight journals is reported as done. Gate: not covered. Apple says the completion handler of `deleteAllSearchableItems` runs when the request "has been journaled", and the request "may not have completed" (page read 2026-12-14). Only a device shows when Spotlight stops listing the result. Kind: live.

## Opening from Spotlight

- Opening a result from Spotlight shows the list and not the result. Gate: the open intent leaves a request for that result's id, and the list takes the request, clears the search field, and selects the result. Kind: offline for the request only. The list taking it, and Spotlight launching the app, are for a device.
- A result that no longer exists opens nothing and says nothing. Gate: the open intent for a deleted id throws "That result is no longer saved." and leaves the selection as it was; the entity query returns nothing for that id. Kind: offline.
- An entity gets another id than the result, so a shortcut points at the wrong one after a relaunch. Gate: an entity built from a result has the result's id, and the query finds it by that id after the results are loaded again from the file. Kind: offline.

## The search field

- The field shows a result that does not match, or misses one that does because of case or an accent. Gate: "cafe" finds "Café", "CAFÉ" finds "cafe", and "東京" finds "東京湾"; a query of spaces shows every result; a query that matches nothing shows none. Kind: offline.
- A query that matches nothing leaves a blank screen. Gate: the list shows the system's no-results view with the query, and the screenshot shows it. Kind: offline and review.
- A delete while the list is filtered removes the wrong result. Gate: with a query typed, deleting the second row removes the second matching result and no other. Kind: offline.
- The field, the results, or the no-results view is cut off or unreadable in dark or at the largest text size. Gate: screenshots of nothing typed, results, and no results, each in light, in dark, and at the largest text size, read by a person. Kind: review.
- The search field works only in an app that has the module. Gate: an app generated with no module has the field in its list, and its test for matching passes. Kind: offline.

## The generated app

- An app without the module carries App Intents code or a Core Spotlight call. Gate: no generated file of such an app names `AppIntents`, `CoreSpotlight`, `IndexedEntity`, or `AppShortcutsProvider`, its `make check` passes, and its tests pass on an iPhone and a Mac. Kind: offline.
- The watch app or a widget compiles the module's code. Gate: the module's files are only in the folder the app target compiles. Kind: offline.
- A string the module shows is missing from the String Catalog, or has no comment for a translator. Gate: the localization check passes on an app with the module. Kind: offline.
- VoiceOver cannot name the switch, or a right-to-left layout breaks it. Gate: the switch is a system toggle with a text label, and the screenshots hold no custom control. Kind: live, on a device with VoiceOver.
- Siri's reply names the app, or says more than the person needs. Gate: the reply is one short sentence that holds the result's title and no app name, as Apple's Siri page asks (read 2026-12-14). Kind: review.

Evidence: the test output and the screenshots in the commit's report. Not covered: what Spotlight lists and when, the open intent launching a real app from a Spotlight tap, Siri's phrase recognition, the App Intents Testing framework (it needs a signed UI test run and was not run), the system asking the app to reindex, and a watch app's own search.
