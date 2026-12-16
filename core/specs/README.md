# Specs

Each `.tla` file here is a model of one protocol, checked by TLC. Run them with `make specs`.

An earlier pass on the same models, runner, jar, and machine prints `NOT RUN AGAIN` with its commit. Use `make specs AGAIN=1` to run every selected model again. CI runs the large three-edit config and the remaining configs on separate Linux runners. Both parts must finish with a current or matching earlier pass before the merge gate can succeed.

A spec earns its place when the order of events matters and a test cannot try every order. Each spec has mutants in `mutants/`: the same model with one rule broken. A mutant config names one check, and `make specs` fails unless the mutant fails that check. A check with no mutant has not been shown to fail, so its pass may be empty. The tables below say which checks have one. `core/specs/check.py` fails when a spec has no mutant, and when a mutant does not fail the one check it names. No test compares the tables below with the configs, so keep them true by hand.

## FactoryUpdate

Checks that `scaffold.py update --apply` never writes over a builder's file and always recovers from a run that was cut short. The code is `tooling/generate/manifest.py`.

The model has two files, a builder who edits and deletes between runs, a factory whose output changes between runs, and a run that can stop before any write.

| Check | Meaning | Mutants that fail it |
|---|---|---|
| `KeepsBuilderFiles` | A run never changes a file the builder edited and never removes a file. | None. |
| `FactoryFilesAreKnown` | The manifest always knows a file the factory wrote, even after a cut. | `FactoryUpdate.no-log.cfg` writes whole files but keeps no log. |
| `CleanIsCurrent` | After a full run, every file the builder has not touched holds the factory's output. | None. |
| `CleanIsRecorded` | After a full run, the manifest is right about every file that matches the factory. | None. |
| `SecondRunIsEmpty` | A second run straight after a full run has nothing to do. | None. |
| `ManifestReadable` | Between runs the manifest can be read, so the next run can start. | `FactoryUpdate.in-place.cfg` writes files and the manifest in place, as before. |
| `RunsEnd` | A run that is not cut ends. | None. |

Five of the seven checks have no mutant, so nothing yet shows that they can fail.

What the model found in the code as it was:

1. **A cut during the manifest write left half a manifest.** No later run could read it, and `adopt` refused because a manifest existed. The manifest and every file are now written to a temporary file and moved into place.
2. **A cut after a file was replaced, followed by a factory change, turned that file into a conflict for good.** The manifest still held the old hash, so the next run took the factory's own file for a builder edit. A run now logs what it is about to write under `pending` before it writes, and the next run trusts a file that matches the log.

`tests/generation/test_recovery.py` cuts the real code before every write and checks the same recovery. It also covers `adopt`, which the model does not.

What the model does not cover: `adopt` and `generate`, links and folders at a generated path (`test_update_does_not_follow_project_symlink_outside_project` in `test_scaffold.py` covers the link outside the project, and nothing covers the rest), a change the builder makes while the tool runs, and the builder's `product.json`.

`tests/generation/test_update_histories.py` ties the model to the code. It runs `update` and `adopt` on real project folders over generated histories of builder edits, factory changes, cut runs, and adopts. After each step it checks the seven checks above, under the same names, and three promises from `.claude/skills/verify-builder-files/SKILL.md`: a dry run changes nothing, a run creates files only where the factory produces one, and a run that has to refuse writes nothing. `make verify` runs seeds 1 to 4, `make verify ALL=1` runs 1 to 50, and `make histories` runs 500. The test cannot check a stop that skips cleanup, such as a power loss, a change the builder makes while a run is in progress, or a link or a folder at a generated path. The model has no builder who edits during a run either. `tests/generation/test_recovery.py` changes files between the plan and the write, and the code keeps them.

## Sync

Checks the proposed sync rules for the Swift and JavaScript cores before either core exists. The source is "What a project is", "Sync on CloudKit", and "Two cores, one set of cases" in FABLE's *Workshops architecture on the road to 1.0*, read 2026-12-14.

`Sync.tla` has one account, one project, one item with a seed revision, two device slots, and three writer identities. The second slot can restore under the third writer. A run can save a bounded number of new revisions and cut one upload between revision and head acknowledgments. Each installation can delete the same item once. The server can deliver any accepted revision to either device in any order, including a repeat.

`Sync.tla` runs under three configs, because the edit bound decides which states exist.

| Config | Edits | Checks | Distinct states | Time on an M3 Max |
|---|---|---|---|---|
| `Sync.cfg` | 2 | Every check | 25,612 | 4 seconds |
| `Sync.three-edits.cfg` | 3 | Every check except the three liveness properties | 616,702 | 10 seconds |
| `slow/Sync.three-edits.cfg` | 3 | Every check | 616,702 | 91 to 113 seconds over three runs |

Two edits form siblings or a parent and child. Three edits are the least that let a device save while it holds a child whose parent has not arrived: one device saves a parent and a child, the other receives the child first and then saves. Two edits cannot reach that state. `make specs` runs the first two configs. `SLOW=1 make specs` adds the third, which checks liveness at three edits.

`SyncAccounts.tla` has one device, two accounts with one zone and one seed record each, and a device store for signed-out work. It allows three session changes, one new edit per account, and one signed-out edit that can be assigned once. The account model has no upload cuts. Keeping the models separate leaves the ordering of account replies independent of the revision graph. It has 22,458 distinct states and takes 3 seconds.

| Check | Meaning | Mutants that fail it |
|---|---|---|
| `CaughtUpDevicesAgree` | Devices that have caught up and have empty queues agree on history, head, and deletion. | `Sync.lost-upload.cfg` clears a pending revision without the server storing it. |
| `HeadsAreGreatest` | Each visible head is the greatest complete revision of the item. The server head is greatest after all queues drain. | `Sync.last-wins.cfg` makes the last revision completed the head. |
| `ClocksCoverSeenRevisions` | Every new revision's counter exceeds the counter of every revision its writer held when it saved, including a child still waiting for its parent. | `Sync.complete-clock.cfg` counts only complete revisions and fails at two edits. `Sync.orphan-clock.cfg` skips only a child whose parent is missing and fails at three edits. |
| `CountersFollowParents` | Every new revision's counter exceeds its parent's counter. | `Sync.writer-count.cfg` counts a writer's own edits and ignores counters it has received. |
| `WriterClocksAreUnique` | Each writer uses a counter for at most one edit. | `Sync.others-clock.cfg` counts only other writers' revisions. |
| `DeleteRecordsStayInForce` | A device that knows the delete keeps the tombstone and hides the head. | `Sync.forget-delete.cfg` lets a restored device accept a delete delivery and lose its tombstone. |
| `PublishedDeletesPersist` | The server retains the tombstone once it has accepted it. | `Sync.revive.cfg` clears the server's tombstone when a revision arrives. |
| `LateJoinLearnsDelete` | A restored writer eventually learns of a published delete. | `Sync.restored-ignores-delete.cfg` never delivers a delete to a restored device. |
| `SavedRevisionsAreDurable` | Every acknowledged revision still has a copy on disk or on the server. | `Sync.early-restore.cfg` replaces the installation before its work reaches the server. |
| `RevisionRecordsAreImmutable` | A saved revision keeps its ID, parent, counter, and writer. | `Sync.shared-ids.cfg` gives two writers the same revision IDs. `Sync.reuse-writer.cfg` restores under the old writer and fails at three edits. |
| `DuplicateRevisionDeliveryIsHarmless` | A repeat delivery changes nothing on disk. | `Sync.redeliver-resets.cfg` marks a delivered revision incomplete again. |
| `CompleteRevisionsHaveParents` | A device can mark a revision complete only once its parent is complete there. | `Sync.complete-orphan.cfg` completes a revision whose parent is missing. |
| `ServerRevisionsHaveParents` | The server holds a revision's parent before the revision. | `Sync.child-first.cfg` uploads a child before its parent. |
| `ContentPrecedesHead` | The server has a revision before its head points to that revision. | `Sync.head-first.cfg` sends a head update before its revision. |
| `HeadChangesStayPending` | Each saved revision still has a pending head entry unless the server head has reached or passed it. | `Sync.head-marked-sent.cfg` clears the pending head update when a cut follows the revision upload. |
| `PendingWorkDrains` | A device's pending uploads eventually drain under fair delivery. | `Sync.losing-head-retries.cfg` keeps a head update pending while a greater server head exists. |
| `PublishedRecordsArrive` | Each device eventually completes the published revisions and applies the tombstone. | `Sync.deleted-stops-fetch.cfg` stops downloads once a device deletes the item. |
| `AccountWorkStaysIsolated` | Each store, pending queue, and zone holds work for its owner. | `SyncAccounts.shared-pending.cfg` uploads another account's pending work. |
| `AcknowledgedWorkReachesZone` | Assigned work that has left its owner's pending queue is in that owner's zone. | `SyncAccounts.ack-without-write.cfg` replies with success and skips the zone write. |
| `SavedWorkSurvivesAccountChanges` | The local store still has each acknowledged edit under its owner. | `SyncAccounts.sign-out-clears.cfg` empties an account's store when the session changes. |
| `StaleRepliesAreDropped` | A reply from an earlier session changes no store, zone, or queue. | `SyncAccounts.account-only-match.cfg` applies a reply that matches the account and not the session. |
| `ActiveAccountPendingDrains` | An account's pending work drains if the account stays active under fair delivery. | `SyncAccounts.draft-not-sent.cfg` never uploads an assigned signed-out edit. |

The Swift core in `templates/starters/apple/Shared/Sync/` keeps every check above. Its runner in `tests/sync/` evaluates each one by the model's name after each step of every case in `core/cases/sync.json` and of the random histories. The table below names the function that holds the rule, a case that names the check, and the planted faults in `tests/generation/mutants-swift.json` that trip it. A check with no fault has not been shown to fail in the code, so its pass may be empty there. `tests/generation/test_sync_core.py` fails when a row names a function, a case, or a fault that is not there. The model wins where a case and the model disagree.

| Check | Function | Case | Planted faults |
|---|---|---|---|
| `CaughtUpDevicesAgree` | `SyncState.integrate` | `two-offline-edits-of-one-item` | None. |
| `HeadsAreGreatest` | `SyncState.integrate` | `two-offline-edits-of-one-item` | `sync-last-write-wins`, `sync-repeat-delivery-resets` |
| `ClocksCoverSeenRevisions` | `SyncState.receive` | `a-clock-follows-what-was-received` | `sync-clock-ignores-received`, `sync-clock-skips-waiting-revisions`, `sync-clock-ignores-own-edits` |
| `CountersFollowParents` | `SyncState.save` | `a-clock-follows-what-was-received` | None. |
| `WriterClocksAreUnique` | `SyncState.restored` | `a-device-restored-from-a-backup` | `sync-restore-keeps-the-writer`, `sync-restore-not-noticed` |
| `DeleteRecordsStayInForce` | `SyncState.receiveDelete` | `a-delete-meets-a-late-edit` | `sync-delete-record-not-kept`, `sync-late-edit-revives-the-item`, `sync-fetched-deletes-ignored` |
| `PublishedDeletesPersist` | `FakeSyncServer.process` | `two-devices-delete-the-same-item` | None. |
| `LateJoinLearnsDelete` | `SyncState.apply` | `a-restored-device-learns-a-published-delete` | None. |
| `SavedRevisionsAreDurable` | `SyncCoordinator.commit` | `a-save-cut-after-its-write-leaves-all-three` | None. |
| `RevisionRecordsAreImmutable` | `SyncState.receive` | `a-revision-never-changes` | `sync-held-revision-overwritten` |
| `DuplicateRevisionDeliveryIsHarmless` | `SyncState.receive` | `the-same-delivery-twice` | `sync-repeat-delivery-resets` |
| `CompleteRevisionsHaveParents` | `SyncState.integrate` | `a-child-arrives-before-its-parent` | `sync-completes-without-the-parent` |
| `ServerRevisionsHaveParents` | `SyncState.nextBatch` | `a-parent-goes-to-the-service-before-its-child` | `sync-child-before-parent` |
| `ContentPrecedesHead` | `SyncState.nextBatch` | `a-parent-goes-to-the-service-before-its-child` | `sync-head-before-revision`, `sync-failed-record-counted-as-sent` |
| `HeadChangesStayPending` | `SyncState.apply` | `an-upload-cut-between-the-revision-and-its-head` | `sync-head-marked-sent-with-its-revision`, `sync-failed-save-is-ignored`, `sync-failed-upload-forgotten` |
| `PendingWorkDrains` | `SyncState.apply` | `a-head-that-loses-to-a-greater-server-head-leaves-the-queue` | `sync-losing-head-stays-pending` |
| `PublishedRecordsArrive` | `SyncState.receive` | `a-delete-meets-a-late-edit` | `sync-delete-stops-the-fetch` |
| `AccountWorkStaysIsolated` | `SyncCoordinator.change` | `one-accounts-pending-work-is-not-sent-to-another` | `accounts-new-account-keeps-the-old-state`, `accounts-move-never-looks-at-the-named-file`, `accounts-move-names-no-account-first` |
| `AcknowledgedWorkReachesZone` | `SyncState.adopt` | `work-made-signed-out-goes-to-an-account-only-when-assigned` | `accounts-assigned-work-not-queued` |
| `SavedWorkSurvivesAccountChanges` | `SyncCoordinator.assignSignedOutWork` | `an-account-change-keeps-the-first-accounts-work` | `accounts-sign-out-clears-the-store`, `accounts-share-one-file`, `accounts-device-emptied-before-the-account-holds-it` |
| `StaleRepliesAreDropped` | `SyncCoordinator.apply` | `a-reply-from-an-earlier-session-of-the-same-account-is-dropped` | `accounts-reply-matched-by-account`, `accounts-session-number-stays` |
| `ActiveAccountPendingDrains` | `SyncState.adopt` | `work-made-signed-out-goes-to-an-account-only-when-assigned` | None. |

Five model mutants cannot be planted in the core as the model states them. `Sync.early-restore.cfg` replaces an installation, which only the runner does. `Sync.shared-ids.cfg` has two writers pick the same revision ids, and the core takes ids from its caller, so `sync-held-revision-overwritten` is the nearest. `Sync.revive.cfg` clears a tombstone on the server, and `sync-late-edit-revives-the-item` is the core's version of it. `Sync.restored-ignores-delete.cfg` never delivers a delete, and `sync-fetched-deletes-ignored` is the core's version. `SyncAccounts.ack-without-write.cfg` is a service that reports a write it did not make, and `sync-failed-upload-forgotten` is the nearest.

What an independent review found on 2026-12-14, and what changed:

1. **An acknowledged upload could lose its server write.** With the zone write removed from `SendWork` and the success reply kept, every check still passed over 15,594 distinct states. `ActiveAccountPendingDrains` saw the queue empty and nothing required the work to be in the zone. `AcknowledgedWorkReachesZone` now requires it, and `SyncAccounts.ack-without-write.cfg` keeps that fault.
2. **No check stated the clock rule.** With the clock computed from complete revisions only, every check still passed over 17,597 distinct states. `ClocksCoverSeenRevisions` now states the rule. At two edits it catches a device that saves while a delivered revision waits to be completed. `Sync.three-edits.cfg` reaches the state the review named, a save while a child waits for its parent, and `Sync.orphan-clock.cfg` fails only there. The same bound also exposed a restore that reuses the old writer, which passes at two edits.

The model uses these interpretations of the design. A check named in brackets establishes the rule within the model's bounds. A rule with no check is built into the model, and no check would fail if the model broke it.

- A revision uses the current complete local head as its parent. The clock includes every revision the writer has seen, including a revision waiting for its parent. [`ClocksCoverSeenRevisions`] Numeric IDs stand for a shared total order. The two cores still need to agree on the actual integer range and ID encoding.
- A device computes its local head from complete revisions. [`HeadsAreGreatest`] It can hold a child on disk before integrating it. [`CompleteRevisionsHaveParents`] The server accepts the parent before the child [`ServerRevisionsHaveParents`] and the revision before its head update. [`ContentPrecedesHead`] Downloads can arrive in any order. A head write that loses to a greater server head succeeds without replacing it. [`HeadsAreGreatest`, `PendingWorkDrains`] A delivery can repeat without changing history. [`DuplicateRevisionDeliveryIsHarmless`]
- The save acknowledgment follows the atomic local write. A cut stops a device after the server accepts a revision and before the pending head update succeeds. [`HeadChangesStayPending`] A restart keeps the same writer and disk. A restore introduces a fresh writer whose backup contains only the seed revision. [`RevisionRecordsAreImmutable`] The model permits replacement of the second installation after its work has reached the server and its queue has drained. [`SavedRevisionsAreDurable`]
- A local delete hides the item at once. [`HeadsAreGreatest`, `DeleteRecordsStayInForce`] A peer can still edit until it learns of the delete. A restored device learns the tombstone through delivery, so it can see the backup's head before catch-up. [`LateJoinLearnsDelete`] The revision history stays available under the deleted item. [`PublishedRecordsArrive`]
- An in-flight request uses the account that started it. [`AccountWorkStaysIsolated`] A reply that reports success means the work is in that account's zone. [`AcknowledgedWorkReachesZone`] When the account changes, the request can leave a reply in flight. The reply must match the session as well as the account. [`StaleRepliesAreDropped`] A signed-out edit stays in the device store until the person assigns it to the active account. [`SavedWorkSurvivesAccountChanges`] An inactive account's queue waits for that account to return.
- Fair delivery gives a continuously enabled protocol step a chance to run. A cut can end with a restart, which is one of those steps. The edit, cut, restore, and session bounds make each model's protocol work finite.

These rules have no check: the parent is the complete local head, the save is one atomic step, a restart keeps the writer and disk, a peer may edit before it learns of a delete, and an inactive account's queue waits. Each is how the model is written, so a fault in one would change the model and not fail a check.

The models omit asset transfer, project deletion and its home zone, zone removal outside the protocol, history cleanup, container or environment changes, document migration, and loss of the last durable copy. Payload bytes and the server's change-tag exchange are outside the modeled state. No application or service behavior follows from these checks until the cores and their adapters are tested.

## CrashReports

Checks that the promise in the starter's crash report footer survives a relaunch and a failing disk. The footer reads "The app saves reports on this device and asks the system to exclude them from backups. You choose which reports to send. Turning this off deletes saved reports." The code is `templates/starters/apple/App/CrashReports.swift`, and the footer is in it (read 2026-12-14).

The model has two report names, MetricKit's deliveries one at a time, the three defaults keys that hold the switch, the time of the latest yes, and the requests to remove files, and a disk with a folder, report files, and a backup mark on the folder and on each file. The store runs one function at a time. Each function is a row of steps with one step for each write, and the app can be killed before any step. The disk can refuse a removal, a write, or a backup mark. The person can say yes, say no, delete a report, tap Retry Deletion, and tap Share on a report. A delivery's start time is a wall-clock value, so the model lets it fall in any consent period so far, or after now.

`CrashReports.tla` runs under two configs, because the number of deliveries decides which states exist.

| Config | Deliveries | Kills | Checks | Distinct states | Time on an M3 Max |
|---|---|---|---|---|---|
| `CrashReports.cfg` | 1 | 2 | Every check | 20,115 | 1 second |
| `CrashReports.two-deliveries.cfg` | 2 | 2 | Every check except `RemovalsAreRetried` | 253,610 | 1 second |

Two deliveries are the least that give the person two reports to share or delete, and the least that show a saved report followed by a late copy of it. Both configs allow two yeses and one delete, and two failures of the disk. The mutants for `DeletedReportsStayGone`, `NothingIsWrittenAfterNo`, and `ShareNeedsATap` use two deliveries, and the others use one.

| Check | Meaning | Mutants that fail it |
|---|---|---|
| `NoReportAfterNo` | After the person says no and the removal has run, no report is on the device. | `CrashReports.start-skips-removal.cfg` leaves the removal key unset at a launch with the switch off. |
| `RemovedStaysRemoved` | A report the person asked to remove, or one that came back without their yes, is gone or has a removal waiting in the keys, so a relaunch carries it out. | `CrashReports.retry-clears-keys.cfg` clears the removal keys and leaves the files. |
| `NothingIsWrittenAfterNo` | A report is written only while the switch is on, this process has seen the yes, and no removal of the folder is waiting. | `CrashReports.ignore-pending-folder.cfg` saves into a folder that is waiting for removal. |
| `LateReportsAreNotKept` | A written report arrived after the latest yes and started on or after it. | `CrashReports.no-receipt-check.cfg` drops the test on when the delivery arrived. `CrashReports.no-start-check.cfg` drops the test on when the report started. |
| `DeletedReportsStayGone` | A copy of a deleted report that arrived before the delete is not written. | `CrashReports.no-delete-cutoff.cfg` drops the delete cutoff. |
| `ShareNeedsATap` | A report leaves the device only in the step where the person taps it, and only that report leaves. | `CrashReports.tap-shares-all.cfg` makes one tap share every listed report. `CrashReports.auto-share.cfg` shares each report when it is saved. |
| `ProtectedOrRemoved` | With no removal waiting, every report is in a marked folder and is marked itself. | `CrashReports.keep-unprotected.cfg` keeps a report after its mark fails. `CrashReports.no-protect-on-launch.cfg` skips the pass that marks the reports already on the disk. |
| `WriteNeedsAMarkedFolder` | The first byte of a report goes into a folder that is already marked. | `CrashReports.write-before-mark.cfg` writes before it marks the folder. |
| `YesStaysLive` | A switch that is on has a recorded start time, and this process counts from it, so the next report is kept. | `CrashReports.off-flag-first.cfg` writes the removal key and clears the start time before it writes the switch, as the starter did. `CrashReports.yes-switch-first.cfg` writes the switch before the start time. |
| `WantedReportsSurvive` | A report the person wants leaves the disk, or stops counting as wanted, only in a step that carries out a no, a delete, or a discard. | `CrashReports.start-deletes-all.cfg` asks for a removal at every launch. |
| `RemovalsAreRetried` | A removal that failed is tried again until it works, for the folder and for each deleted report. | `CrashReports.retry-skips-files.cfg` never removes the listed files. `CrashReports.retry-never-rearmed.cfg` leaves the retry's handle in place when it fires, so a second failure schedules nothing. |

What the model found in the code as it was:

1. **A kill while the switch went off left a yes that keeps nothing.** `set(false)` wrote the removal key and cleared the start time before it wrote the switch. A kill after the second write left the switch on and the start time empty. The next launch read that as a yes, `keeps(start:since:)` refused every report, and Settings showed the switch on while the app kept nothing. The launch had also removed the folder. The model reaches it in 20 steps, and `CrashReports.off-flag-first.cfg` keeps that order. `set(false)` now writes the switch first. A kill after that write leaves a no, and `start()` writes the removal key again at every launch with the switch off, so `CrashReports.start-skips-removal.cfg` fails.

Each model step stands for one write or one short run of statements in `CrashReports.swift`, and a kill can fall before any of them.

| Step | Code |
|---|---|
| `Launch` and `Crash` | The app starts, and the system kills it. A kill keeps the defaults and the disk and empties everything the running app holds. |
| `Start` | `CrashReportStore.start()`. With the switch on it sets `consentBegan`. With the switch off it writes the removal key. |
| `SetOn`, `YesFirst`, `YesSecond` | `CrashReportStore.set(true)`. It sets `consentBegan`, writes the start time, then writes the switch. |
| `SetOff`, `OffFirst`, `OffSecond`, `OffThird` | `CrashReportStore.set(false)`. It clears `consentBegan` and `deletedAt`, then writes the switch, writes the removal key, and clears the start time. |
| `Delete`, `DeleteFirst`, `DeleteSecond` | `CrashReportStore.delete(_:)`. It records the cutoff in `deletedAt`, then writes the file names to remove. |
| `Retry` | `retryDeletion()`. The folder branch calls `removeReportsFolder()` and clears both keys. The report branch calls `removeReport(named:)` for each name and keeps the names that failed. |
| `Protect` | `protectExistingReports()`. |
| `DiscardFirst`, `DiscardSecond` | `discardUnprotectedReports()`. It removes the folder and writes the removal key when that fails. |
| `Snap` | `snapshot()` and `CrashReports.apply(_:)`, which subscribes or unsubscribes and arms the retry task. |
| `TimerFires` | The retry task in `CrashReports.apply(_:)`, 30 seconds after a failure. |
| `PersonRetries` | The Retry Deletion button, which calls `CrashReports.retryDeletion()`. |
| `Arrive` | `CrashReports.didReceive(_:)` and `processDelivery(_:)`, which read the receipt time before they encode. |
| `SaveBegins`, `SaveFolder`, `SaveFile`, `SaveMark` | `CrashReportStore.save(_:receivedAt:)`. The guards, then `createDirectory` and `excludeFromBackup` on the folder, then `write(_:to:)`, which renames a finished copy into place, then `excludeFromBackup` on the folder and the file. |
| `Tap` | The `ShareLink` in `CrashReportsSection`. |

Each check has Swift tests in `AppTests/CrashReportsTests.swift`. `aFailedRemovalIsTriedAgainWithoutATap` waits 30 seconds, so it runs only when `TEST_RUNNER_CRASH_REPORT_RETRY=1` is in the environment of `make test`.

| Check | Swift tests |
|---|---|
| `NoReportAfterNo` | `turningItOffDeletesEverySavedReport`, `relaunchRetriesAnOptOutThatCouldNotRemoveItsFolder`, `aKillAfterAnyWriteOfTurningItOffLeavesNoReportsOrAYesThatKeepsThem` |
| `RemovedStaysRemoved` | `relaunchRetriesAnOptOutThatCouldNotRemoveItsFolder`, `aKillAfterAnyWriteOfADeleteRemovesTheReportAtRelaunch` |
| `NothingIsWrittenAfterNo` | `aDeliveryThatArrivesWhileItIsOffIsNotKept`. No test covers a delivery that arrives while the folder waits for removal. |
| `LateReportsAreNotKept` | `aDeliveryFromAnEarlierConsentCannotReturnAfterOptOut` for the receipt time. `aReportThatStartedBeforeTheLatestYesIsNotKept` and `nothingIsKeptBeforeThePersonSaysYes` for the start time. |
| `DeletedReportsStayGone` | `aDelayedCopyCannotRestoreADeletedReport`, `aKillAfterAnyWriteOfADeleteRemovesTheReportAtRelaunch` |
| `ShareNeedsATap` | `aReportCanLeaveOnlyThroughTheShareLinkOnItsOwnRow` reads the source, because no test can tap the share sheet. |
| `ProtectedOrRemoved` | `crashReportsAreExcludedFromBackupAfterRelaunchAndReplacement`, `aFolderThatCannotBeExcludedDoesNotReceiveReports` |
| `WriteNeedsAMarkedFolder` | `aFolderThatCannotBeExcludedDoesNotReceiveReports` |
| `YesStaysLive` | `aKillAfterAnyWriteOfTurningItOffLeavesNoReportsOrAYesThatKeepsThem`, `aKillAfterAnyWriteOfTurningItOnLeavesNoReportsOrAYesThatKeepsThem` |
| `WantedReportsSurvive` | `relaunchKeepsTheReportsThePersonAskedToKeep`, and the state before the change in each kill test |
| `RemovalsAreRetried` | `relaunchRetriesAnOptOutThatCouldNotRemoveItsFolder` for the relaunch. `aFailedRemovalIsTriedAgainWithoutATap` for the first retry. No test fails a second retry, so nothing in Swift matches `CrashReports.retry-never-rearmed.cfg`. |

The kill tests take the defaults and the folder after each write to the defaults, start a new app from each copy, and require one of two outcomes: the switch is off and nothing is on the device, or the switch is on and the next report is kept. They are the Swift counterpart of the model's `Crash` step. They see each write only through the change notification, so a kill between a folder removal and the next write is not one of their states.

What the model leaves out:

- The backup itself. A marked report counts as excluded, and the model never runs a backup.
- A removal that takes some files and fails on others. In the model a failed removal takes none.
- A file in the folder that the app did not write. `removeReport(named:in:)` refuses it, so the folder removal fails on every retry.
- The copy a save writes before its rename. A kill can leave one. `aCopyThatAKilledSaveLeftIsRemoved` holds that a no and the next launch remove it. The starter used Data's atomic write before, whose copy has a name the removal refused, so one kill made every later no fail.
- Erase Everything. It runs `set(false)` and then removes the switch key, and a missing switch reads as off.
- Two store calls at once, and the order in which two snapshots reach the main actor. The model runs one function to its end, then applies its snapshot.
- A batch of deliveries. `save` loops over a batch and the model saves one delivery.
- A delete of several reports at once, the `isChangingConsent` guard on the switch, and the watchOS target, where this file is not built.
- The content of a payload, the file name's date and kinds, and what Share does after the tap.
- A list on screen that is older than the disk. Settings can show a row the store has already removed.

## Tools

TLC needs Java and `tla2tools.jar` from the [tlaplus releases](https://github.com/tlaplus/tlaplus/releases). `check.py` looks for the jar at `~/.cache/tla/jar/tla2tools.jar` and for Java at `~/.cache/tla/jre`, then on the path. Set `TLA_JAR` or `TLA_JAVA` to point elsewhere. The jar is not in this repository. `check.py` runs the small configs side by side with one worker each, and gives the largest one the cores that are left.
