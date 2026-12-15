# Specs

Each `.tla` file here is a model of one protocol, checked by TLC. Run them with `make specs`.

A spec earns its place when the order of events matters and a test cannot try every order. Each spec has mutants in `mutants/`: the same model with one rule broken. A mutant config names one check, and `make specs` fails unless the mutant fails that check. A check with no mutant has not been shown to fail, so its pass may be empty. The tables below say which checks have one. `tests/generation/test_specs.py` fails when a table and the mutant configs disagree.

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

What the model does not cover: `adopt` and `generate`, links and folders at a generated path (`test_builder_files.py` covers those), a change the builder makes while the tool runs, and the builder's `product.json`.

`tests/generation/test_update_histories.py` ties the model to the code. It runs `update` and `adopt` on real project folders over generated histories of builder edits, factory changes, cut runs, and adopts. After each step it checks the seven checks above, under the same names, and three promises from `.claude/skills/verify-builder-files/SKILL.md`: a dry run changes nothing, a run creates files only where the factory produces one, and a run that has to refuse writes nothing. `make verify` runs seeds 1 to 50. `make histories` runs 500 and writes [`traces/`](traces/README.md) again, one history for each fault planted in a copy of `manifest.py`, so each of the test's checks has been seen to fail. That gives the model's checks none of the mutants that the table lacks. The test cannot check a stop that skips cleanup, such as a power loss, a change the builder makes while a run is in progress, or a link or a folder at a generated path.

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

## Tools

TLC needs Java and `tla2tools.jar` from the [tlaplus releases](https://github.com/tlaplus/tlaplus/releases). `check.sh` looks for the jar at `~/.cache/tla/jar/tla2tools.jar` and for Java at `~/.cache/tla/jre`, then on the path. Set `TLA_JAR` or `TLA_JAVA` to point elsewhere. The jar is not in this repository. `check.sh` runs TLC with one worker per core.
