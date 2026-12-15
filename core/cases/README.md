# Cases for the sync rules

`sync.json` is the list of cases that any implementation of the sync rules must pass. The Swift core runs it today. The site's core will run the same file, so a case names no Swift type and no JavaScript name. `sync.schema.json` holds its shape, and `tests/generation/test_sync_core.py` checks the file against it.

The rules are the model's: `core/specs/Sync.tla` and `core/specs/SyncAccounts.tla`. Where a case and the model disagree, the model wins and the case is wrong.

## A case

| Field | Holds |
| --- | --- |
| `id` | A short name that says what the case shows. |
| `rule` | The rule in one or two sentences, in plain words. |
| `model` | `Sync` or `SyncAccounts`, the model whose checks apply. |
| `checks` | The model's check names that the case exercises, spelled as in the model. |
| `devices` | Each device by name, with the writer id its first store gets, the writer ids of the stores it opens later (`writers`), and the account it starts signed in to. Leave `account` out for a device with none. |
| `seeds` | Revisions that the server already holds in an account's zone. A device that starts signed in to that account holds them too. A seed has counter 1 and the writer `origin` unless it says otherwise. |
| `steps` | What happens, in order. |
| `expect` | The state every device and the server end in. |

`expect` is a full state and not a list of facts, so a case also fails when the core does something it did not ask for. For each device it holds the account, the number of replies still on their way (`inflight`), and one store per account, named by the account, or `device` for the store that holds work made signed out. A store lists its writer, its clock, the item heads with their content, every revision with its counter, writer, parent and whether it is complete, the delete records, and the pending list. The pending list also shows `refused`, the records the service refused with its reason, and a store shows `handedTo`, the accounts the work was handed to, when they hold anything. For the server it holds each zone's revisions, heads and delete records.

Most `expect` values were taken from a run of the Swift code and then read against the rule. So they show what the code does and not that it is right. The model's checks, which run after each step, are the independent part. `work-deleted-while-signed-out-stays-off-the-account` was written by hand from the rule first.

## Steps

Every step has a `do`. A step that names a device has `device`.

| `do` | What it does |
| --- | --- |
| `save` | The device makes an edit to `item` as the revision `revision` with `content`. |
| `delete` | The device deletes `item`. |
| `send` | The device sends its next batch. `count` caps the records in it. `through` is `revisions` to send only revisions, or `heads` to send revisions and head updates and stop before delete records. `hold` leaves the reply on its way. |
| `fetch` | The device asks the server for what it has not seen. `hold` leaves the reply on its way. |
| `deliver` | A held reply reaches the device. `reply` counts from 0. `result` is `applied` or `dropped`. |
| `drop` | A held reply is lost. |
| `deliver-revisions` | The listed `revisions` of the server's zone reach the device, in that order, as one reply. A revision it already holds arrives again. |
| `deliver-delete` | The server's delete record for `item` reaches the device alone. |
| `receive` | One revision, given whole in `record`, reaches the device. `result` is `stored`, `duplicate`, `refused-counter-out-of-range` or `refused-differs-from-held`. |
| `restart` | The device stops and starts again from what is on its disk. |
| `backup` | The device's disk is copied under `name`. |
| `restore` | The device's disk becomes the copy `name`, as after a restore from a backup, and the device's next store takes the writer `writer`. |
| `sign-in` | The device changes to `account`. |
| `sign-out` | The device has no account. |
| `assign` | Work made signed out moves to the account the device is signed in to. |
| `lock` | The device cannot read the file of `account` until `unlock`, as when it is locked. Leave `account` out for the file that holds work made signed out. Writing stays open. |
| `unlock` | The device reads that file again. |
| `refuse` | From now on the service will not take the record `name`, such as `revision.r1`, `head.note` or `deleted.note`. It gives `reason`. A batch that holds such a record fails whole: the record answers with its reason and every other record answers that it should be sent again. |
| `allow` | The service takes the record `name` again. |
| `retry-refused` | The caller asks the device to send its set-aside records again, those of `item` or all of them. |
| `settle` | Every held reply, pending record and published record is delivered, until nothing moves. The server does not fail and no device is cut. |
| `fail-next` | The server fails the next `count` batches. |
| `disk-full` | Each write to the device's disk fails until `disk-ok`. |
| `disk-ok` | The device's disk takes writes again. |

Two fields apply to more than one step. `cut` stops the device before that write of the step, counting from 0, and starts it again from its disk. A step that makes fewer writes stops after the step. `fails` is the error the step must end in: `item-deleted`, `save-failed`, `counter-exhausted`, or `destination-unreadable`. A step with no `fails` must end in no error.

## Which cases cover the store

A case runs the rules of the model. The rules of the file the core keeps, such as a newer file left alone and an unknown field kept, are not in the model, so they are not here. `tests/sync/UnitChecks.swift` holds them.

## What the first use puts in an item

The first thing an app keeps in the core is the first task's results, in the device's own scope. The rules above do not read the content of an item, so no case covers its shape, and this is the shape the site's core has to read the same way. `tests/sync/UnitChecks.swift` holds the rules that the core itself makes (`discard`), and the app's own tests hold these.

| Part | Holds |
| --- | --- |
| Item id | The result's UUID in lower case. It is a valid id of the core, and a person never sees it. |
| Content | An object: `type` is `result`, `title` is a string, and `created` is a number. An item whose `type` is another word is not a result, and a build that reads results keeps it in the file and does not list it. |
| `created` | The number of seconds since 2001-01-01T00:00:00Z, a whole number when it is one and a decimal when it is not. That is the `Double` a Swift `Date` holds, so a date comes back from the file bit for bit, and a JavaScript reader gets milliseconds since 1970 as `978307200000 + created * 1000`. It is also the form the results' own file has used since version 1, so a person's old results move without a conversion. |
| Other keys | A key a newer build wrote into the content stays when a build edits the result. |
| Order | Newest first by `created`, then by item id in the core's byte order, so two results made at the same instant keep one order whatever order they arrived in. |

A delete in a scope with no account removes the item's words (`SyncState.discard`) and keeps its id as deleted, so the id cannot come back and a repeat of the move from the old file skips it. In a scope with an account the core refuses that with `accountScope`, because the service holds the words there. The rule for an account is still open.

