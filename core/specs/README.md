# Specs

Each `.tla` file here is a model of one protocol, checked by TLC. Run them with `make specs`.

A spec earns its place when the order of events matters and a test cannot try every order. Each spec has mutants in `mutants/`: the same model with one rule broken. `make specs` fails unless every mutant fails a check, so a pass cannot be empty.

## FactoryUpdate

Checks that `scaffold.py update --apply` never writes over a builder's file and always recovers from a run that was cut short. The code is `tooling/generate/manifest.py`.

The model has two files, a builder who edits and deletes between runs, a factory whose output changes between runs, and a run that can stop before any write.

| Check | Meaning |
|---|---|
| `KeepsBuilderFiles` | A run never changes a file the builder edited and never removes a file. |
| `FactoryFilesAreKnown` | The manifest always knows a file the factory wrote, even after a cut. |
| `CleanIsCurrent` | After a full run, every file the builder has not touched holds the factory's output. |
| `CleanIsRecorded` | After a full run, the manifest is right about every file that matches the factory. |
| `SecondRunIsEmpty` | A second run straight after a full run has nothing to do. |
| `ManifestReadable` | Between runs the manifest can be read, so the next run can start. |
| `RunsEnd` | A run that is not cut ends. |

What the model found in the code as it was:

1. **A cut during the manifest write left half a manifest.** No later run could read it, and `adopt` refused because a manifest existed. The manifest and every file are now written to a temporary file and moved into place.
2. **A cut after a file was replaced, followed by a factory change, turned that file into a conflict for good.** The manifest still held the old hash, so the next run took the factory's own file for a builder edit. A run now logs what it is about to write under `pending` before it writes, and the next run trusts a file that matches the log.

`tests/generation/test_recovery.py` cuts the real code before every write and checks the same recovery. It also covers `adopt`, which the model does not.

What the model does not cover: `adopt` and `generate`, links and folders at a generated path (`test_builder_files.py` covers those), a change the builder makes while the tool runs, and the builder's `product.json`.

| Mutant | What it breaks | The check that catches it |
|---|---|---|
| `FactoryUpdate.no-log.cfg` | Whole-file writes, but no log. | `FactoryFilesAreKnown` |
| `FactoryUpdate.in-place.cfg` | Files and the manifest written in place, as before. | `ManifestReadable` |

## Sync

Checks the proposed sync rules for the Swift and JavaScript cores before either core exists. The source is "What a project is", "Sync on CloudKit", and "Two cores, one set of cases" in FABLE's *Workshops architecture on the road to 1.0*, read 2026-12-14.

`Sync.tla` has one account, one project, one item with a seed revision, two device slots, and three writer identities. The second slot can restore once under the third writer. A run can save up to two new revisions and cut one upload between revision and head acknowledgments. Two edits are enough to form siblings or a parent and child. Each installation can delete the same item once. The server can deliver any accepted revision to either device in any order, including a repeat.

`SyncAccounts.tla` has one device, two accounts with one zone and one seed record each, and a device store for signed-out work. It allows three session changes, one new edit per account, and one signed-out edit that can be assigned once. The account model has no upload cuts. Keeping the models separate leaves the ordering of account replies independent of the revision graph.

| Check | Meaning |
|---|---|
| `CaughtUpDevicesAgree` | Devices that have caught up and have empty queues agree on history, head, and deletion. |
| `HeadsAreGreatest` | Each visible head is the greatest complete revision of the item. The server head is greatest after all queues drain. |
| `CountersFollowParents` | Every new revision's counter exceeds its parent's counter. |
| `WriterClocksAreUnique` | Each writer uses a counter for at most one edit. |
| `DeleteRecordsStayInForce` | A device that knows the delete keeps the tombstone and hides the head. |
| `PublishedDeletesPersist` | The server retains the tombstone once it has accepted it. |
| `LateJoinLearnsDelete` | A restored writer eventually learns of a published delete. |
| `SavedRevisionsAreDurable` | Every acknowledged revision still has a copy on disk or on the server. |
| `RevisionRecordsAreImmutable` | A saved revision keeps its ID, parent, counter, and writer. |
| `DuplicateRevisionDeliveryIsHarmless` | A repeat delivery changes nothing on disk. |
| `CompleteRevisionsHaveParents` | A device can mark a revision complete only once its parent is complete there. |
| `ContentPrecedesHead` | The server has a revision before its head points to that revision. |
| `HeadChangesStayPending` | Each saved revision still has a pending head entry unless the server head has reached or passed it. |
| `PendingWorkDrains` | A device's pending uploads eventually drain under fair delivery. |
| `PublishedRecordsArrive` | Each device eventually completes the published revisions and applies the tombstone. |
| `AccountWorkStaysIsolated` | Each store, pending queue, and zone holds work for its owner. |
| `SavedWorkSurvivesAccountChanges` | The local store still has each acknowledged edit under its owner. |
| `StaleRepliesAreDropped` | A reply from an earlier session changes no store, zone, or queue. |
| `ActiveAccountPendingDrains` | An account's pending work drains if the account stays active under fair delivery. |

The model uses these interpretations of the design:

- A revision uses the current complete local head as its parent. The clock includes every revision the writer has seen, including a revision waiting for its parent. Numeric IDs stand for a shared total order. The two cores still need to agree on the actual integer range and ID encoding.
- A device computes its local head from complete revisions. It can hold a child on disk before integrating it. The server accepts the parent before the child and the revision before its head update. Downloads can arrive in any order. A head write that loses to a greater server head succeeds without replacing it. A delivery can repeat without changing history.
- The save acknowledgment follows the atomic local write. A cut stops a device after the server accepts a revision and before the pending head update succeeds. A restart keeps the same writer and disk. A restore introduces a fresh writer whose backup contains only the seed revision. The model permits replacement of the second installation after its work has reached the server and its queue has drained.
- A local delete hides the item at once. A peer can still edit until it learns of the delete. A restored device learns the tombstone through delivery, so it can see the backup's head before catch-up. The revision history stays available under the deleted item.
- An in-flight request uses the account that started it. When the account changes, the request can leave a reply in flight. The reply must match the session as well as the account. A signed-out edit stays in the device store until the person assigns it to the active account. An inactive account's queue waits for that account to return.
- Fair delivery gives a continuously enabled protocol step a chance to run. A cut can end with a restart, which is one of those steps. The edit, cut, restore, and session bounds make each model's protocol work finite.

The models omit asset transfer, project deletion and its home zone, zone removal outside the protocol, history cleanup, container or environment changes, document migration, and loss of the last durable copy. Payload bytes and the server's change-tag exchange are outside the modeled state. No application or service behavior follows from these checks until the cores and their adapters are tested.

| Mutant | What it breaks | The check that catches it |
|---|---|---|
| `Sync.writer-count.cfg` | A writer counts its own edits and ignores counters it has received. | `CountersFollowParents` |
| `Sync.forget-delete.cfg` | A restored device accepts a delete delivery and loses its tombstone. | `DeleteRecordsStayInForce` |
| `Sync.head-marked-sent.cfg` | A cut clears the pending head update after only the revision succeeds. | `HeadChangesStayPending` |
| `SyncAccounts.shared-pending.cfg` | The active account can upload pending work from another account. | `AccountWorkStaysIsolated` |

## Tools

TLC needs Java and `tla2tools.jar` from the [tlaplus releases](https://github.com/tlaplus/tlaplus/releases). `check.sh` looks for the jar at `~/.cache/tla/jar/tla2tools.jar` and for Java at `~/.cache/tla/jre`, then on the path. Set `TLA_JAR` or `TLA_JAVA` to point elsewhere. The jar is not in this repository.
