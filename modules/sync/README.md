# Sync module

Use when the same user data must stay useful on more than one device. Define the local source of truth, what syncs, what stays private to a device, and what a person should see while offline. Evaluate iCloud's storage options against the actual data shape before choosing CloudKit.

Before implementation, specify stable record identity, conflict resolution, deletion and tombstones, initial download, migrations, account unavailable or changed, retries, and export/recovery. Test two devices editing the same item, an offline edit followed by reconnect, a deleted item reappearing, and an old app version. A sync indicator should describe real state rather than claim instant consistency.

Source checked 2026-09-25: [CloudKit](https://developer.apple.com/documentation/cloudkit), [deciding whether CloudKit fits](https://developer.apple.com/documentation/cloudkit/deciding-whether-cloudkit-is-right-for-your-app).

## What exists today

Nothing reaches iCloud yet. An app that chooses `sync` with the CloudKit option gets the rules and their tests, and no code that talks to CloudKit and no entitlement.

The first task's results live in the core. `Shared/SyncedResults.swift` keeps them in the device's own scope, with no account, in a `Sync` folder of Application Support, and an app without the option keeps them in `entries.json` as before. `FirstTask` has one path for both: it takes a `ResultsStore` that loads, saves, and erases, and `EntryStore` and `SyncedResults` are the two. The compilation flag `MODULE_SYNC_CLOUDKIT` is set in an app that chose the option and in no other, and all the code that uses the store is behind it. The first launch moves every result of `entries.json` into the store in one write and only then removes the old file. `failures.md` lists what can go wrong and the test for each.

The rules are in `Shared/Sync/`. They follow `core/specs/Sync.tla` and `core/specs/SyncAccounts.tla`, and where the code and a model differ the model wins. Foundation and CryptoKit are the only imports, so the same files compile into the app, the watch app, and the widgets. The clock, the writer ids, and the folder come in from outside.

| File | Holds |
| --- | --- |
| `SyncID.swift` | An id of 1 to 64 characters from `0-9`, `a-z`, and `-`, compared byte by byte so Swift and JavaScript order ids the same way. The largest counter, 2^53 - 1. |
| `SyncState.swift` | Revisions, heads, deletes, and the pending list for one scope. Saving, receiving, completing a revision once its parent is complete, building a batch, and taking the service's answer. |
| `SyncRecords.swift` | The scope, the session, a record, a batch, an outcome for each record, a reply, and the `SyncService` protocol. |
| `SyncStore.swift` | One file for each environment, container, and account, and one for work made signed out. Written whole through `VersionedFile`. |
| `SyncCoordinator.swift` | The open scope. It saves before it changes, drops a reply that belongs to an earlier session, and moves signed-out work to an account. |
| `SyncedResults.swift` | The first task's results as items of one scope, and the move from `entries.json`. The shape of an item is in `core/cases/README.md`. |
| `SyncToken.swift` | The installation token, a small file beside the stores that is marked out of backup after each write. |

`AppTests/SyncFakeServer.swift` is a service that follows the model's server. `AppTests/SyncTests.swift` runs the core on real files and against the fake. `core/cases/sync.json` holds the cases, which name no Swift type, so the site's core can run the same file, and `core/cases/README.md` says how to read one. The factory's own tests compile the core with `xcrun swiftc` and run every case, thousands of random histories that check the model's checks by their model names after each step, and the checks of the store. `core/specs/README.md` ties each check to a function, a case, and the faults planted to show the case can fail.

## What the file can carry

The store writes the whole file at each save and reads the whole file at launch, so a save costs time in proportion to the history. Every revision stays for now. How long history is kept is a decision for the owner, and the architecture leaves it open.

`tests/sync/Measure.swift` measured it on 2026-12-15 on an Apple silicon Mac, in an optimized build, with 50 items and about 200 bytes of text in each revision. A revision takes about 300 bytes in the file.

| Revisions | File | One save | One load |
| --- | --- | --- | --- |
| 100 | 30 KB | 1.4 ms | 1.8 ms |
| 1,000 | 0.3 MB | 6.9 ms | 10.7 ms |
| 10,000 | 3.1 MB | 67 ms | 109 ms |
| 50,000 | 15.5 MB | 333 ms | 542 ms |

A scope with a thousand revisions saves in a few milliseconds. At ten thousand each edit waits a fraction of a second on a Mac, and a watch or an older phone would wait longer. Nothing here was measured on those. Past about a thousand revisions in one scope, the next step is to keep each item in a file of its own, or to keep history in checkpoints.

## What the service looks like

`SyncService` has two calls. `send` takes a batch of at most 250 records and answers with one outcome for each, in order. `fetch` takes the service state it kept last time and answers with the revisions and delete records that changed. Every reply carries the session of the request it answers, and the coordinator drops a reply from an earlier session, even when the account is the same.

| The core | `CKSyncEngine` |
| --- | --- |
| `SyncCoordinator.request(limit:)` | `nextRecordZoneChangeBatch`. The engine asks until the delegate returns nil, and the core returns nil when nothing is pending. |
| `SyncOutcome`, one for each record | `sentRecordZoneChanges`, one event for each batch, with saved records and failed saves apiece. |
| `SyncChanges` | `fetchedRecordZoneChanges`, with modifications and deletions. |
| `SyncChanges.serviceState` | `stateUpdate`. The page asks for the state to be kept with the changes fetched before it, and the core saves both in one write. |
| `SyncCoordinator.change(to:)` | `accountChange`, as sign in, sign out, or a switch of accounts. |

The core keeps its own pending list. `CKSyncEngine` keeps a list of its own, and its page says it clears that list when the account changes, so the adapter fills the engine again from the core's list.

## Where the code and the model differ

- The model's `AssignDraft` is one step. The code writes three times: the device's file names the account the work goes to, the account's file takes the work, and the device's file loses the work and the name. A stop before any write leaves the work in the device's file, or in both files, and never in two accounts. The next move reads the file of each account the device's file names. Work that file holds is that account's, so it leaves the device's file and goes nowhere else. Work it does not hold goes to the open account. A file it cannot read now, or one from a newer build, stops the move with `SyncError.destinationUnreadable` and changes nothing, so the caller tries again after the device unlocks. An item that a named account holds in part, because the person edited it again signed out after a stop, stays in the device's file until that account is open. `SyncCoordinator.assignSignedOutWork` returns how many revisions it moved to the open account. The runner allows a stale copy in the device's file after a stop and nowhere else.
- The model has one item and a shared root revision. The code has many items, and the first revision of an item has no parent. A seed in a case has counter 1.
- The model sends one head update for each revision. The code sends one head record for each item in a batch, naming the greatest pending revision and the others it covers, because a batch holds a record once.
- The model completes a revision in a step of its own. The code completes it when it is received, and holds a child until its parent is complete.
- The model's `Save` needs a head. The code refuses a save under a deleted item with `itemDeleted`, and under an item whose revisions are all waiting with `itemNotAvailable`.
- A record the service refuses is set aside with its reason, saved in the pending list, and comes back to the caller in `SyncApplied.refused`. The work is still owed, but the record is not sent again until the person edits its item or the caller calls `retryRefused`. A revision that follows a refused one waits with it, and so does the head that names it, because the service would hold a revision with no parent. Everything else goes on, deletes included. `setAsideCount` and `setAside` tell the caller how many records wait and why. A fetched revision the core refuses also comes back, by its id, because the service will not send it again. The model has no refusal, so the cases and `tests/sync/RefusalChecks.swift` hold these rules, and the model's liveness checks do not apply to a store that holds set-aside records.
- `SyncState.discard` removes an item's revisions, its head, and its pending work, and keeps the id deleted, so the file holds none of its words. The model has no discard. `SyncCoordinator.commit` makes it with other changes in one write. It refuses a scope with an account, with `accountScope`, because there the service holds the words and a delete is owed to it. What a delete removes in an account's scope, and whether a revision may leave the service, is still open. Nothing here decides it, and `tests/sync/UnitChecks.swift` holds the rule for a scope with no account.
- A field this build does not know survives at the top of the file and inside each revision. It does not survive inside the pending list.
- Five model mutants cannot be planted in the core as the model states them. `core/specs/README.md` says which and what stands in for each.

## What the CloudKit adapter will need

- A batch is not ordered inside CloudKit. The core puts each revision before the head that names it, and the model's server refuses a head whose revision it lacks. CloudKit cannot refuse it, so the adapter sets `atomicByZone` to true, or sends the revisions and then the heads as separate batches. The page says that with `atomicByZone`, one failed change fails every other change in that zone with `batchRequestFailed`.
- A mapping from each record to a `CKRecord`. The record names are fixed as `revision.<id>`, `head.<item>`, and `deleted.<item>`. A head record has to carry its revision's counter and writer, so that on `serverRecordChanged` the adapter can compare it with the server's head and answer `serverHolds` or `retry`.
- `serverRecordChanged` for a revision or a delete record means the record is there. The adapter answers `saved` when the server's copy is the same edit, and `refused` when it differs, because a revision never changes.
- `limitExceeded` for more than 250 records is already kept by the core's batch limit. A change token that expired, a zone the person deleted, and a full iCloud storage are not in the core. Each needs a reply and a status the person can see.
- The state the engine hands over in `stateUpdate` goes in `SyncChanges.serviceState`, and the core saves it with the revisions it covers.
- The adapter that sends and fetches uses the token that exists: `SyncFiles.installation` is read from `Sync/installation`, a small file marked out of backup after each write, and not from the Keychain, because a Keychain item can come back with a backup of the same device and a restored file would keep its writer. Apple's page for `isExcludedFromBackupKey`, read 2026-12-15, says to set the property each time a file is saved, because some common file operations reset it, and a write in one step is one. A stop between the write and the mark is another, so the mark is set again each time the token is read, and a mark that fails is logged and never stops the store from opening. A test shows the first on the platform it runs on.
- `Store.sync` is in `Shared/Stores.swift` with the folder `Sync`, and the export and the erase cover it in every app, so an app that later drops the option still exports and erases what an earlier version saved. The export carries a file it cannot read whole, and leaves the token out.
- A decision for the account step that this one leaves open: the device's scope is `SyncScope(environment: "device", container: "results", account: nil)`, so a build for development and one for production read the same results. `SyncScope.signedOut` of an account's scope names that account's environment and container, not these, so `assignSignedOutWork` does not find the device's work until the adapter says how the two meet. The rule for a delete in an account's scope, and whether a revision may leave the service, is open too, and `SyncState.discard` refuses an account's scope until it is decided.
- The files of the store have the class `completeUnlessOpen`, as the results had. A background fetch that runs while the device is locked cannot write one, so the adapter that fetches decides whether the class changes, and `Store.sync.protection` is where it says so.
- A region of `core/statechart/app.json` for `SyncStatus`, because it is a set of phases.
- The entitlements `icloud-cloudkit`, `push-notifications`, and `background-modes`, which the contract lists for the option, and the privacy manifest and data inventory for what the records hold.
- Assets, which the core does not carry, and the project home zone, which the architecture describes and the core does not model.

## Sources read on 2026-12-15

Each page is Apple's, and the platforms it lists are iOS 17, iPadOS 17, macOS 14, and watchOS 10 for the sync engine.

- [CKSyncEngine](https://developer.apple.com/documentation/cloudkit/cksyncengine-5sie5). A batch holds at most 250 records and fails with `limitExceeded` beyond that. The app handles `serverRecordChanged` itself. The engine needs the CloudKit and Remote notifications entitlements.
- [CKSyncEngineDelegate](https://developer.apple.com/documentation/cloudkit/cksyncenginedelegate-1q7g8) and [handleEvent](https://developer.apple.com/documentation/cloudkit/cksyncenginedelegate-1q7g8/handleevent(_:syncengine:)). Events come one at a time.
- [nextRecordZoneChangeBatch](https://developer.apple.com/documentation/cloudkit/cksyncenginedelegate-1q7g8/nextrecordzonechangebatch(_:syncengine:)). A batch holds only changes inside the context's scope, and the engine asks until the delegate returns nil.
- [RecordZoneChangeBatch](https://developer.apple.com/documentation/cloudkit/cksyncengine-5sie5/recordzonechangebatch) and [atomicByZone](https://developer.apple.com/documentation/cloudkit/cksyncengine-5sie5/recordzonechangebatch/atomicbyzone). It defaults to false.
- [sentRecordZoneChanges](https://developer.apple.com/documentation/cloudkit/cksyncengine-5sie5/event/sentrecordzonechanges(_:)) and [SentRecordZoneChanges](https://developer.apple.com/documentation/cloudkit/cksyncengine-5sie5/event/sentrecordzonechanges). Saved records, failed saves, deleted record ids, and failed deletes.
- [fetchedRecordZoneChanges](https://developer.apple.com/documentation/cloudkit/cksyncengine-5sie5/event/fetchedrecordzonechanges(_:)) and [FetchedRecordZoneChanges](https://developer.apple.com/documentation/cloudkit/cksyncengine-5sie5/event/fetchedrecordzonechanges). Modifications and deletions.
- [AccountChange](https://developer.apple.com/documentation/cloudkit/cksyncengine-5sie5/event/accountchange). The engine clears the pending changes that the app added, and several changes while the app is quit arrive as one event.
- [StateUpdate](https://developer.apple.com/documentation/cloudkit/cksyncengine-5sie5/event/stateupdate) and [State](https://developer.apple.com/documentation/cloudkit/cksyncengine-5sie5/state-swift.class). The app keeps the state with the changes fetched before it.

## Build vs. buy

| Option | Choose when | Tradeoff |
| --- | --- | --- |
| SwiftData and CloudKit (default) | The data belongs to a person's Apple devices and iCloud fits its shape. | No sync vendor; test conflicts, offline use, and account changes. |
| Supabase | A named need for a relational backend shared with web or Android. | Own schema, access rules, and hosted data; verify current price, license, privacy declarations, and export before adopting. |
| Firebase | A named need for its document model or existing Firebase operations. | A different data model and service dependency; verify current price, license, privacy declarations, and migration path before adopting. |

Apple source: [CloudKit](https://developer.apple.com/documentation/cloudkit) (checked 2026-09-27).
