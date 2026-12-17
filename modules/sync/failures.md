# Sync failures: results kept in the sync store

Written before the code of the change that moves an app's results into the sync store. Each line has a gate that a test runs, and the name of the test that runs it follows.

A person who updates to a version of the app with sync finds every result where it was, deletes one and knows its words are gone, and loses nothing when the app stops at any moment. They see no new control. "The store" is the device's own scope in `Sync/`, with no account. "The old file" is `entries.json` and the copies beside it.

## The move from the old file

- The app stops after the store is written and before the old file is gone. Gate: a clean-up that is cut leaves both; the next launch holds each result once, and then the old file is gone. Kind: offline. No test holds it now.
- The app stops before the store is written, and between the empty store and the results. Gate: a cut before each write of the move leaves the old file whole and the store with no result or all of them; the next launch holds each result once. Kind: offline. Test: `SyncedResultsTests.aStopBeforeAnyWriteOfTheMoveRepeatsItAndLosesNothing (cut 0, 1, and 2)`.
- A result is deleted between a failed clean-up and the next launch, and comes back with the old file. Gate: with the old file still there, delete a result, relaunch: it is not in the list and not in the store's live items. Kind: offline. No test holds it now.
- The old file is from a newer version, and the move writes over it or starts a store beside it. Gate: the old file is byte for byte the same, no `Sync` folder exists, and the screen's state is `newer`. Kind: offline. Test: `SyncedResultsTests.aNewerFileStaysAndNoStoreStartsBesideIt`.
- The old file is locked, and the move reads it as empty. Gate: with a read that fails as a locked file does, nothing is written, the state is `locked`, and `reload()` after the unlock moves every result. Following `ScreenLock.swift`, a suite that reads a protected file back is skipped, and the run does not pass, while the screen is locked. Kind: offline. Test: `SyncedResultsTests.aLockedFileStaysAndTheMoveWaitsForTheUnlock`.
- The old file is broken, and the move takes its place or deletes the copy set aside. Gate: the broken file is set aside as `entries.unreadable.json`, kept after the move, and carried whole in the export; the store starts empty. Kind: offline. No test holds it now.
- The disk is full during the move. Gate: a write that fails at each step of the move leaves the old file whole and the results on screen; the next change, with the disk free, moves them and saves the change in one write. Kind: offline. No test holds it now.
- A move leaves a second copy of a result, because it ran twice with new ids. Gate: after any number of repeats each result's id is in the store once. Kind: offline. Test: `SyncedResultsTests.aFileVersionOneWroteMovesInWithEveryResultAndIsGone`.

## Saving and deleting

- The disk is full during a save and the result is lost. Gate: the result stays on screen, a log line says the save failed, the next change writes both in one write, and so does becoming active. Kind: offline. Test: `SyncedResultsTests.theDiskIsFullDuringASaveAndTheResultStaysOnScreenAndGoesInWithTheNextChange`, `SyncedResultsTests.aResultThatCouldNotBeSavedIsSavedAgainWhenTheAppBecomesActive`, `EntryStoreTests.aNewResultThatCouldNotBeSavedStaysOnScreenAndIsSavedWhenTheDiskHasRoom`, `FirstTaskTests.aSaveThatFailsLeavesTheResultOnScreenAndSaysItIsOwed`, `UnsavedShots.theRowFitsTheNarrowestScreenAtTheLargestTextSize. The log line is the one `EntryStore` wrote before, which no test reads`.
- A delete that arrives with the disk full leaves the deleted result in the store. Gate: after the disk is free again, the next change removes it. Kind: offline. No test holds it now.
- A delete is worked out by comparing the screen with the store, and a result that arrived between them is deleted. Gate: the store takes the old list and the new one and removes only what the screen removed; a result the store holds that neither list names stays. Kind: offline. Test: `FirstTaskTests.theNextChangeOffersTheStoreEverythingItHasNotAccepted`.
- A deleted result's title is in the folder. Gate: after the delete, no file anywhere under the app's support folder holds the title's bytes, including the old file when its clean-up failed earlier. Kind: offline. Test: `SyncedResultsTests.aDeletedResultsWordsAreNowhereInTheFolder`.
- The core removes the words of an item in a scope that has an account, where the delete is owed to a service. Gate: `SyncState.discard` given a scope with an account throws `accountScope`, and the change it was part of writes nothing. Kind: offline, a unit check and a planted fault. Test: `tests/sync/UnitChecks.swift`, `a-discard-is-refused-in-a-scope-with-an-account-and-changes-nothing`, and the planted fault `sync-discard-allowed-with-an-account`.
- A deleted id comes back. Gate: saving under a discarded item throws `itemDeleted`, and a repeat of the move skips it. Kind: offline. Test: `tests/sync/UnitChecks.swift`.
- Undo brings back the old id, so something that held it points at the wrong result or the removal of the old id wins. Gate: Undo makes a result with the same title and date and a new id, in an app with the store and in one without; Redo removes the new one; the selection follows the new id; the search index holds the new id and not the old. The reminder names no result. Kind: offline. Test: `FirstTaskTests.undoMakesANewResultInTheSamePlaceAndRedoRemovesIt`, `FirstTaskTests.aViewThatHeldTheRemovedIdFollowsTheNewOne`, `EntryStoreTests.aRemovedResultStaysRemovedAndUndoMakesANewOne`, `SyncedResultsTests.undoMakesANewResultAndTheStoreKeepsTheOldIdDeleted`, `SearchIndexTests.undoingADeleteOffersTheNewResultAndNotTheDeletedId. The reminder holds no result: its body is a fixed string in `App/Reminder.swift``.
- Two results made at the same instant swap places after a relaunch. Gate: with equal `created`, the list is in id order after a launch, after a reorder of arrival, and after a move from the old file. Kind: offline. No test holds it now.
- A result's `created` changes by a bit in the store. Gate: a date with sub-microsecond digits is equal after a save and a launch, and the number in the file is the number that was saved. Kind: offline. No test holds it now.
- A key a newer build wrote inside a result is lost when this build edits it. Gate: an edit keeps the other keys of the content, and a result of another `type` is kept in the file and not listed. Kind: offline. No test holds it now.

## Erase Everything and Export

- Erase Everything while a save is owed writes it after the erase. Gate: after the erase nothing is on disk, and the next result starts a store with a new token and a new writer. Kind: offline. Test: `EntryStoreTests.eraseEverythingClearsWhatIsOwedAndWritesNothingAfterwards`.
- The disk refuses during an erase and the app says it is done. Gate: a refused removal leaves the erase in its failed state, and a second erase removes the rest. Kind: offline. No test holds it now.
- Erase leaves the token or the folder. Gate: the support folder holds no file after an erase, and the list of stores names the folder. Kind: offline. Test: `YourDataTests.eraseEverythingLeavesNothingInAnyStore`.
- Export leaves out results in the store, or holds them under another key. Gate: the export of an app with the store is byte for byte the export of an app with the old file for the same results. Kind: offline. Test: `SyncedResultsTests.theExportLeavesTheTokenOut`.
- A scope file this build cannot read is left out of the export. Gate: a file from a newer build is in `files` whole, and the results key is absent. Kind: offline. No test holds it now.
- Export or erase fails in an app that no longer has the module. Gate: in an app generated without sync, with files in `Sync/`, the export holds each whole, the token excepted, and Erase Everything leaves nothing. Kind: offline. No test holds it now.

## The installation token and a backup

- The token comes back with a backup, so a restored file keeps its writer. Gate: a folder copied without the token opens under a new writer, and the results are all there. Kind: offline. Test: `SyncedResultsTests.aFolderRestoredFromABackupHasNoTokenAndOpensUnderANewWriter`.
- The device is restored to an older day and its counters are used again under the same writer. Gate: after the restore, the next result's counter is above every counter in the older file and its writer is new. Kind: offline. No test holds it now.
- The mark that keeps the token out of backups is lost when the token is written in one step. Gate: a plain atomic write over a marked file drops the mark on this platform, and the token written by the app is marked after each write. Kind: offline. No test holds it now.
- The store came back from a backup, the token did not, and a full disk refuses the new token, so a person with results sees an empty list. Gate: with no token and every write refused, the results of the store and those of an old file it lacks are on screen once each, a new result is owed, and after the disk is free and `reload()` every result is in the store once. Kind: offline. No test holds it now.
- A stop between writing the token and marking it, or a mark that fails, leaves a token that goes into every backup. Gate: the mark is set again each time the token is read, and a mark that cannot be set is logged and never stops the store from opening. Kind: offline. No test holds it now.
- A file of the store has a weaker class than the results had. Gate: each file in `Sync/` has `completeUnlessOpen`. Kind: offline on a Mac and a device. A Simulator reports no class. Test: `YourDataTests.aSavedFileHasTheClassItsStoreDeclares, which writes the sync folder in an app with the module, and SyncedResultsTests.theStoreHasTheCoreVersionAndTheClassTheResultsHad`.

## The generated app

- An app without the option carries the new files, a `Sync` folder, or another file name. Gate: an app generated with no sync keeps `entries.json`, has none of the new names, and its tests pass on an iPhone Simulator. Kind: offline. The starter's tests on an iPhone Simulator in an app with none hold the second half; no test holds the first.
- The flag for the option is missing, or is set for an option that brings no code. Gate: `MODULE_SYNC_CLOUDKIT` is in the project of an app that chose `cloudkit` and in none that did not. Kind: offline. No test holds it now.
- An app made by `v0.2.1` with saved results loses one on `make update`. Gate: updated on a Simulator, it opens with each result. Kind: live.
- Sync adds to the first frame. Gate: `make perf` with 1,000 results with and without the option. Past 30 ms the report says so and proposes a fix. Kind: live.

Not covered: CloudKit, an account, the network, and a background fetch. Nothing here talks to them.
