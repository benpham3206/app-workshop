# Changelog

This file tells a builder on an older version what changed and what an update asks of them. Each line says what a builder can now do or must now change, and names the pull request. A line that starts with "Change:" asks the builder to act. `RELEASE.md` says which change raises which number.

To take a new version, run `make update PROJECT=path/to/app` from the factory checkout to list the changes, then add `APPLY=1` to write them. Update never overwrites a file the builder edited.

## Unreleased

In draft pull request #49, on branch `road-to-1.0`.

For your app:

- Change: a new app needs iOS 26, iPadOS 26, macOS 26, or watchOS 26. For an app you made earlier, `make update` names each floor it would raise. Apply it to take the new floor, or edit the deployment target in Xcode first to keep yours. The updated starter code may then not build.
- Change: a new app keeps results and first-run answers through an update, and Settings can export everything as one file or erase everything. Each place the app keeps data is declared once in `Shared/Stores.swift`, and `make check` fails on code that keeps something outside it. Declare the store there, or end the line with `// not stored: <why>`. An app you made earlier is held to this once `make update` has added that file.
- Change: `make check` holds ARKit, Object Capture, Gaussian splat, Foundation Models, and headphone motion code to 15 more of Apple's sentences. A support check in any Swift file, a purpose string in the project, or an entitlement answers them. Run `python3 tools/readiness.py --explain <id>` on a finding to see what counts.
- The new `first-run` module asks a new person the questions in `first_run`, one per screen, with no Swift to write. An age question uses Apple's Declared Age Range, and a birth-date question needs a reason that the privacy manifest and plan record.
- Let a person find a result without opening the app. Every new app has a search field above its results that filters as they type, ignoring case and accents. The new `app-intents` module adds Spotlight, Siri, and Shortcuts: the Start intent runs the same code as the Start button, and a result opens from Spotlight. Finding results sits behind one switch in Settings that starts off, and a deleted result, the switch turned off, and Erase Everything each remove the results from the system's index. Run `make update` to take it.
- Turn one of Apple's guidance rules off for the whole app with `checks_off` in `product.json`, each with a reason of at least 12 characters. `make check` prints every rule that is off with its reason, and `make release-check` prints the list last. An app made earlier has every rule on until you add the field. `site.checks_off` names the site's own checks the same way, and web-workshop reads it.
- Run `make sketch-read SKETCH=Look.sketch PROJECT=path/to/app` to read the colors and type you drew in Sketch into `product.json`. Name the swatches as `design/directions/README.md` shows.
- Run `make perf DEVICE=iphone|ipad|mac|watch` to measure launch, the first result, a scroll down a long list, and memory on an optimized build. Each run writes a record under `docs/quality/evidence/`. `docs/quality/TEST-MATRIX.md` says what a simulator record proves.
- Run `make update` to take a fix for the starter's widget, which crashed when the system loaded it. The update also adds the UI tests, the Measure configuration, and `Shared/MeasureFixture.swift`.
- See each state of your app with `make see`. A build or a test now prints its progress, stops at a limit with the last lines and the process list (`XCODE_LIMIT` changes it), and waits for another run on the same Mac. Run `make update` to take these.
- `make test DEVICE=mac` on a locked Mac now says which suites it could not run and to unlock the screen. Those tests used to fail there, because a locked Mac will not open the app's protected files. Run `make update` to take it.
- `make test` runs on the simulator it boots. Xcode used to boot a copy of it, and on a busy Mac that copy could wait forever without starting a test. A simulator's boot now takes its turn too, and stops after ten minutes. A run also ends an app that an earlier run left suspended in the simulator, which made the next install wait forever. Run `make update` to take these fixes.
- Turning Save Crash Reports off now holds when the app is killed partway. Before, a kill could leave the switch on while the app kept nothing, or leave a half-written report that made every later removal fail. Run `make update` to take the fix.
- Let an agent act on a generated app's findings without reading a sentence: `make check JSON=1` and `make release-check JSON=1` print each finding with a stable id, its file and line, what to do, and which checks did not run or are off.
- Make your app ready for a second language, right-to-left text, and every ability: every word it shows is a row in `Shared/Localizable.xcstrings` with a note for the translator, `make see` also draws right to left and strings twice as long. Run `make update` to take these.
- Change a screen and know in seconds whether a person can still read it. `make readings` draws every screen in `AppTests/Screens.swift` with the iOS runtime, in light and dark, at the default text size and the largest, with Increase Contrast on, and it boots no simulator. It measures every text: its contrast by WCAG's formula, whether all of its words are on the screen, and whether it grows with the text size. It names each text a person cannot read, with the number, and each button that has no name. Add a line to `AppTests/Screens.swift` for each screen you add. Run `make update` to take it.
- `make audit DEVICE=iphone` runs the readings, and beside them Apple's accessibility audit on the first screen, every part of Settings, and every first-run question, with Increase Contrast on. It took about 15 minutes and takes about 3. It passes only when each screen was audited in each look, and it stops when the simulator does not turn dark for a look that is called dark. A finding that is not a fault ends in a measurement of that element in that run, and the log prints it with its number.
- `make audit` works on a new simulator. When the first change of appearance in a simulator's life came from a test, no app on it turned dark until a restart, so the audit stopped. The command now sets the appearance once itself, before the test does. `AUDIT_SCREENS=start` and `AUDIT_SCREENS=settings` split the work between two simulators, and each says what it left to the other. Each finding is on one line with its measurement, and a text that no picture can decide is named at the end. Run `make update` to take these.
- `make readings` and `make audit` read three things they used to miss. A grey letter that touches a black one is read with its own ink, and not with the black one's. A sign, a decimal point, or a degree sign inside a number is part of it, so `-10` read as `10` is not the whole text. The accent of a thin letter is read with its letter, so `Résumé` in a thin font no longer fails when its ink is dark enough. Run `make update` to take these.
- `make build DEVICE=iphone` builds the app and its tests and runs nothing. With `BUILT=1`, `make test`, `make audit`, `make readings`, `make see`, and `make perf` then run that build, and they refuse when a source file has changed since.
- Every word of the starter can be read in dark with Increase Contrast on. `Start`, `Next`, and `Done` were white on a light blue at 2.1 to 1, the red of `Delete Answers` and `Erase Everything` read 4.1 to 1, and a result's time and `Working` read 4.0 to 1. The label of a prominent button is now black or white, whichever reads on your accent, and the red moves toward the text color. At the largest text sizes Dew's caption lay over the app's title, so there Dew plays without words. Run `make update` to take it.
- The `sync` module with its CloudKit option now brings the sync rules in Swift: revisions that never change, one head that every device names, deletes that stay in force, pending work that survives a stop, and one store for each account. A new app that chooses it gets the files and their tests. Nothing reaches iCloud yet, and `modules/sync/README.md` says what the CloudKit step needs.
- `make update` and `make adopt` keep a file you save while they run. They look at each file again right before they replace it, leave one that changed, and report it as a conflict. Rules that `make adopt` appends to your `AGENTS.md` go after what you last saved. Before, an edit saved between the plan and the write was lost.
- What a person erases is gone, and what they keep is kept, whatever the disk does. An erase that could not finish says so and is tried again. Delete Answers clears the screen only when the file is gone, and an answer the disk would not take stays on screen with a line that says it is not saved yet. A file the app cannot read is set aside under a name of its own, `entries.unreadable.json` and then `entries.unreadable-2.json`, up to five, and Export Your Data and Erase Everything cover each one.
- A new app with the `sync` module keeps its results in the sync store, in a `Sync` folder, and the first launch moves the results of `entries.json` in once, with none lost if the app stops partway. A deleted result's words leave the folder. Nothing else about the app changes, and nothing reaches iCloud. Run `make update` to take it; the update adds `Shared/SyncedResults.swift`, `Shared/SyncToken.swift`, and a `Sync` entry in `Shared/Stores.swift`, so Export Your Data and Erase Everything cover the folder in every app.
- Change: Undo on a deleted result now makes a new result with the same title and date and a new id, in every app. A view or a store that held the old id must follow `FirstTask.restoration`. The starter's list and search index already do.
- A result that cannot be saved, such as when the device is full, stays on screen, and a row at the top of the list says so with a Try Again button. The app saves again with the next change and when it becomes active, in one write. Run `make update` to take it. The task's new phase is the `save` region of `core/statechart/app.json`. Export Your Data holds what is on screen, a result or an answer that is not saved yet included.
- Put pictures, videos, and paper on a result. The `photos` module adds the system's photo picker, several at once, and the camera on iPhone and iPad. The `scans` module turns pages into one PDF whose text a search finds. Files and pictures from another app can be dropped or pasted. One pick that fails leaves the others, a video is moved and never read into memory, and the stored copy does not say where a picture or a video was taken.
- Sell something. The `commerce` module with StoreKit 2 adds a purchases screen to Settings from Apple's own store views, with Restore Purchases, Manage Subscription, and Request a Refund. A purchase is finished only after it is saved. What a person paid for works offline: a product bought once has no end, and a subscription lasts its paid period and three days more when the renewal cannot be checked. Erase Everything leaves what they bought alone, and `make release-check` fails while a sample product id remains.
- Sensors now read live. Motion, altitude, activity, location, proximity, microphone level, and the iPhone Duo hinge show their value in Settings beside the switch. Each asks permission only when its switch goes on, and stops when the switch goes off, its row leaves the screen, or the app goes to the background. Run `make update` to take it.
- A flag `MODULE_<MODULE>_<OPTION>`, such as `MODULE_SYNC_CLOUDKIT`, is set in the project of an app that chose the option, beside `MODULE_<MODULE>`.
- See everything the workshop can put in an app, and switch it: `make features PROJECT=path/to/app` prints each feature, sensor, and check with `[x]` or `[ ]`. `ON=badges OFF=mascot` changes `product.json` and shows what `make update` would do, and `APPLY=1` does it. A feature's tests go on and off with it. `make update` still deletes nothing: the files of a feature that is off stay, and build to nothing.
- The new `pins` module lets a person keep a result at the top of the list: swipe a row from its leading edge, or choose Pin in its menu or its detail. Undo of a delete brings the pin back too.
- The new `attachments` module puts files on a result, with the system's previews. Undo brings them back with their result, Export Your Data becomes a zip that holds each one as the file it is, and Erase Everything removes them. Other modules can add kinds of their own.
- The new `pencil` module lets a person draw on a result with Apple Pencil or a finger, on iPad and iPhone. The drawing saves as they go, has its own Undo, and is never written over when newer pens made it. A Mac opens and prints it.
- The new `intelligence` module asks the device for a better title or a short summary, with Apple's Foundation Models. The words appear as they are written, and nothing changes until the person takes them. Where the model is missing, the app says why and what helps. It needs no account and no server.
- `make run DEVICE=ipad ON=device` puts the app on your own iPhone, iPad, or Apple Watch, signed with your team, and opens it. No simulator starts. `make devices` lists what this Mac can reach and what is missing. Your Team ID goes in your shell or in `Local.xcconfig`, which git ignores. An app you made earlier keeps its own `.gitignore`, so add `Local.xcconfig` to it first.
- A store that keeps something under a result's id conforms to `ResultFollower`, and `firstTask.tell(_:)` tells it of each removal and each Undo. A view can miss the first of two Undos, so follow the task this way and not through `restoration`.
- Deleting looks the same on every row. The last result slides out as the others do, where it used to vanish, and on iPad a row you swipe no longer turns a gray that does not match the sidebar. Run `make update` to take it.

For work on the factory itself:

- `README.md` is half as long and starts with what you get. Its quick start ends with your app open in the simulator, and a test runs those commands. The steps to a look, and the rest, are in `docs/GUIDE.md`.
- A fault run (`make mutants`) removes its copies when it ends, and the next run removes what a killed one left. Copies from one night of runs had come to 45 million files.
- `make verify-xcode` runs its checks side by side, each on a simulator of its own, and builds an app once for every check that needs it. A check whose app, code, Xcode, macOS, Python, and simulator are what they were when it last passed does not run again. Its line says NOT RUN AGAIN and names the commit it passed at, and no total counts it as passed. `AGAIN=1` runs every check, and `PART=perf` one job's checks or one check. On GitHub the checks are five jobs. The name of each job says whether it ran every check or only the changed ones, and `make record` takes only the first kind for a run. A tag runs every check. The simulators have a fixed name for each device and runtime, every run uses them again, and no run deletes one. When Xcode cannot start an app, the simulator is restarted and that check runs once more, and a line says so.
- An Xcode check is a test in `tests/xcode/` with `@check`, which names its app and the files it reads. A check that reads a file it did not name fails, because a change to that file would not run it again. `APP_WORKSHOP_XCODE` is gone.
- `make ci-local XCODE=1` records the unchanged checks as not run again, and the whole step as not run when every check was unchanged. `AGAIN=1` runs them all.
- A run in which every test was skipped is not a pass. `tooling/run_tests.py` prints "NO TESTS RAN" and exits with 5, and `make record` refuses a record that says passed with no test passed.
- `make merge-ready` holds a check to the app that a ruleset names for it. A commit status, or another app's check of the same name, no longer meets that rule.
- A planted fault counts as caught only when its test ran and failed. A test that was skipped, could not be built, or did not finish is "not run", and the run fails. A test command says so by exiting with 75.
- `make verify` runs the tests, the repository check, and the mutants at the same time, and it prints why each test was skipped. It fails when it finds no tests. On one Mac it took 19 seconds in place of about 150. It also runs on Windows without `make`, through `python tooling/run_tests.py`.
- `make verify` now breaks each document check on purpose and fails when the check does not notice. Run `make mutants` for that step alone. A new test that reads a document needs a mutant in `tests/generation/mutants.json`.
- `make verify` also type-checks and lints every Python file with pyright 1.1.414 and ruff 0.17.7, pinned in `pyproject.toml`. A machine that lacks one, or runs a Python older than 3.11 such as the 3.9 in Xcode, prints "NOT RUN" with the reason and counts it, and `make ci-local` fails on it. Run `make check-python` for these checks alone.
- Run `make merge-ready PR=<number>` to see each check as passed, failed, or not run before a merge, where only success passes, and run `make evidence` to write the check table in `RELEASE.md` from records that `make record` keeps.
- `make specs` also checks a model of crash report consent, with a kill before every write and a disk that can refuse. `core/specs/README.md` ties each step to its function and each check to its test.
- Run `make histories` to check `update` and `adopt` over generated histories of builder edits, factory changes, and cut runs, against the checks in the update model. `make verify` runs 50 of those histories. The saved ones in `core/specs/traces/` can be replayed by another implementation.
- `make verify` makes an app with the code of each version tag and updates it to today's code. An app nobody edited must become the app a new builder gets, byte for byte, and an edited file must be kept and named.
- `make verify-xcode` passes on a newer Xcode that states the same deprecations. It used to fail on the version number alone.
- `make verify` on a Mac runs the audit's own measurement tests through Mac Catalyst in about five seconds, with no simulator, and plants four faults in them. Five of the 38 tests need an iPhone's text sizes and run only with `make audit`.
- `make verify` also plants each fault of `tests/generation/mutants-swift.json` in a copy of the Swift sync core, and fails when the cases, the random histories, and the store checks do not notice. Run `make sync-faults` for that step alone. It prints NOT RUN where there is no Swift compiler, as on the Ubuntu runner, and it took 27 seconds on one Mac. The cases are in `core/cases/sync.json`, and `core/specs/README.md` ties each check to the code.
- The sync cases have the steps `lock`, `unlock`, `refuse`, `allow`, and `retry-refused`, and a store shows `handedTo` and `refused` when it holds them. The runner has three new sets of unit checks, in `tests/sync/FileChecks.swift`, `MoveChecks.swift`, and `RefusalChecks.swift`, and `tests/generation/mutants-swift.json` holds 16 more planted faults for them. The random histories add a move with a stop, followed by another account's move.

## 0.2.1

The tag `v0.2.1` goes on the commit that merges pull request #47. Pull requests #45 and #46 are the fixes from the reviews of 0.2.0, and #47 is the housekeeping.

- Run `make ci-local` to run the workflow's checks on your own machine and keep a record of what ran. (#42)
- Read the workshop's purpose and goal at the top of `README.md` and `AGENTS.md`. (#43)
- Read in `RELEASE.md` what was tagged and checked for 0.2.0. (#44)
- The secret scan finds the key shapes of every vendor in the module catalog, and a secret set in an `.xcconfig` file. (#45)
- Change: a secret scan that cannot run now prints "not run" and exits 3, and `scripts/verify-repo.sh` fails. Run the scan inside a Git worktree. (#45)
- `make update` runs when the app's record names a module the factory has retired. It reports that module's files and keeps them. (#45)
- A copy rule from the UI-smells gist now prints a note and no longer fails `make check`. Only a rule that quotes an Apple page fails it. (#45)
- `make ci-local POST=1` posts its record as a commit comment, never as a passing check. (#45)
- Change: `make generate` with the `apple` starter refuses a `product.json` that lists visionOS, because no check has built the starter for it. Remove `visionos` from `platforms`, or generate without `STARTER`. An existing app that lists visionOS still takes updates to its planning files, and its code stays as it is. (#45)
- The mascot module holds only Dew's moods and the switch. How Dew plays is one example file, `Shared/MascotPlay.swift`. To use your own character, delete the play file, its art, and its tests, write a `MascotCharacter` view, and list Dew's three files as `unmanaged` as the mascot guide shows. (#46)
- Change: a generated app's `make check` now lints its Swift with `swift-format`, after the structure check. Run `make format` to rewrite the files, or edit `.swift-format` to choose your own format. Without `swift-format` installed, the lint says it was not run. (#46)

From pull request #47:

- The factory's CI runs `make specs` on Ubuntu, and `make verify-xcode` with Xcode 27.2 on GitHub's `xcode-27` runner for a pushed `v*` tag or a manual run with Xcode on.
- A workflow compares Apple's Human Interface Guidelines with the factory's ledger on the first day of each month and opens an issue when they differ. When the same report already has an open issue, it comments there. A manual run also compares the Xcode SDK with the deprecation list.
- The quick start in `README.md` works in the order it gives. It takes a new app through a sample design, the factory update, and `make check` with the source staged in Git.
- Change: `make check` in a generated app prints whether the tracked secret scan ran. Run `git init` in the app's folder unless the folder is already the top of a repository, and stage your source before `make check`.
- Change: the starter writes empty product links without trailing spaces, and the design board ends with one newline. Run `make design` after you update to write the board again.
- `README.md` says the repository has no license yet, and `GOAL.md` holds a draft of the non-goals for the owner to decide.
- Run a generated Mac app's tests on GitHub's macOS runners, where Time Machine is switched off. The crash report store now confirms a backup exclusion from the file itself and waits on no Time Machine service, and `scripts/run.sh` picks a simulator on a runtime that serves every device.
- The repository has this changelog, and `RELEASE.md` holds the release rules.
- Dependabot proposes updates to the workflow actions once a month.
- `RELEASE.md` holds checkpoints 0.2.1 and 0.3, each with its pieces, checks, review, decisions, and tag.
- `GOAL.md` states the workshop's purpose in the owner's words.
- `make specs` also checks a model of sync across devices and accounts. The model is in `core/specs/Sync.tla` and `core/specs/SyncAccounts.tla`, and `core/specs/README.md` gives its bounds. No sync code exists yet.

## 0.2.0

Tagged `v0.2.0` on `74a9b7e` and released on 2026-12-13, Pacific time. The [release notes](https://github.com/benpham3206/app-workshop/releases/tag/v0.2.0) list what was checked and what was not.

- A generated app's workflow skips draft pull requests, cancels a run that a newer one replaces, and limits each job's minutes. Its macOS job runs only by hand or on a `v*` tag. (#31)
- Every starter app has what an App Store upload needs: a privacy manifest, purpose strings, an icon plan, a release checklist, and `make release-check`, which lists what is still open. (#32)
- The starter follows the rules for an app people like, kept as data in `core/principles/app-behaviors.json`. Select the `badges` or `mascot` module in `product.json`. (#33)
- `make check` reports app code that breaks a rule taken from Apple's guidance, and each finding names its rule and source. (#34)
- Run `make design` to turn a product's philosophy into type, colors, and icon directions, see them on a board, and install the one you pick. Dew is the mascot module's placeholder. (#35)
- The identity chooses the settings button, a gear for a technical app and three lines for an app led by its look, and a person can hide Dew. (#36, #38)
- Change: `make release-check` blocks an upload until every shipping configuration has a reviewed export compliance answer. (#37)
- Crash report consent and deletion run in one order, saved reports stay out of backups, and logs keep error descriptions private. (#37)
- `make design` refuses a destination or an icon that is a symbolic link, and the spec digest follows RFC 8785, so web-workshop computes the same bytes. (#41)

## 0.1.0

Never tagged. `TEMPLATE_VERSION` first read 0.1.0 in #30, which defined the release. Whether to tag it is the owner's decision, listed in `RELEASE.md`.

- Change: `product.json` is the selection, at `schema_version` 2. It resolves to one plan, and generation, adoption, and updates read that plan. The factory converts a version 1 selection when it reads one. (#24)
- A generated app's `make check` checks entitlements, Info.plist keys, purpose strings, and the privacy manifest against the plan. (#23)
- The `apple` starter makes one app for iPhone, iPad, and Mac, a Watch app, and a widget extension, and adapts to iPhone Duo. (#25)
- An app made from the earlier starter passes the readiness check. (#26)
- `update` and `adopt` can be cut short and run again. They never write through a symbolic link. (#19, #21, #27)
- `make check` flags emoji, selling words, and the "not just" formula in app text. (#28)
- The first task's phases come from `core/statechart/app.json`. (#29)
- The first iOS starter, the update path, research, and method documents came in #1 to #18 and #22. #20 narrowed the repository to building Apple apps. (#20)
