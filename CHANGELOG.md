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
- Make your app ready for a second language, right-to-left text, and every ability: every word it shows is a row in `Shared/Localizable.xcstrings` with a note for the translator, `make see` also draws right to left and strings twice as long, and `make audit DEVICE=iphone` runs Apple's accessibility audit on the first screen, Settings, and the first-run questions. Run `make update` to take these.
- Find an accessibility fault before a person does. `make audit DEVICE=iphone` now runs Apple's audit with Increase Contrast on and again with it off, in light and dark, at the default and the largest text size, on the first screen, on every part of Settings, and on every first-run question. It names each fault it finds, such as a gray you chose, a label too long for its row, or a button with no name. A new app does not pass it yet. On 2026-12-15 it reported 77 findings on an iPhone simulator, most of them about text that grows with the text size on screen. Run `make update` to take the starter changes the audit asked for, which close Settings and Badges with the standard Close button, draw a first-run answer in Settings as a row with a chevron, and keep the empty state below the title at the largest text size.
- The `sync` module with its CloudKit option now brings the sync rules in Swift: revisions that never change, one head that every device names, deletes that stay in force, pending work that survives a stop, and one store for each account. A new app that chooses it gets the files and their tests. Nothing reaches iCloud yet, and `modules/sync/README.md` says what the CloudKit step needs.
- `make update` and `make adopt` keep a file you save while they run. They look at each file again right before they replace it, leave one that changed, and report it as a conflict. Before, an edit saved between the plan and the write was lost.
- Erase Everything and a switched-off Spotlight search now empty Spotlight even when the app stops before the removal runs. The record that a removal is owed is written before the switch changes, and it stays until the system confirms. An app whose person never turned search on owes nothing and calls nothing. Run `make update` to take the fix.
- Delete Answers now deletes the file first and clears the screen only when the file is gone. When it cannot delete it, the answers stay and the screen says "Choose Delete Answers again. Some of your answers could not be deleted." An answer the disk would not take stays on screen with "Your latest changes are not saved yet. If this device is full, make some room and try again.", and the app saves it again at the next change and when it becomes active. Run `make update` to take it.
- A second file the app cannot read no longer replaces the first one it set aside. Each copy keeps its own name, `entries.unreadable.json`, `entries.unreadable-2.json`, and so on up to five, and the oldest four stay when more break. The list in `Shared/Stores.swift`, the export, and Erase Everything cover every copy. A save that arrives after the device locks is still written. Run `make update` to take it.
- Moving work made signed out to an account no longer puts it in two accounts when the app stops partway. The move names the account in the device's file before it writes the account's file, and the next move reads that account's file to see where the work is. Run `make update` to take it.
- Change: `SyncCoordinator.assignSignedOutWork` now throws `SyncError.destinationUnreadable` when the file of the account that the work was handed to cannot be read, such as before the device unlocks. Nothing changed, so call it again after `reopen()`. A `switch` over `SyncError` needs the new case.
- A record the service refuses no longer blocks the queue. The core sets it aside with the reason, saved in the pending list, and sends everything else, deletes included. A revision that follows a refused one waits with it. `SyncCoordinator.setAsideCount` and `state.setAside` tell your app how many records wait and why, and `retryRefused(item:)` sends them again. A new edit of the item does too.

For work on the factory itself:

- A planted fault counts as caught only when its test ran and failed. A test that was skipped, could not be built, or did not finish is "not run", and the run fails. A test command says so by exiting with 75.
- `make verify` runs the tests, the repository check, and the mutants at the same time, and it prints why each test was skipped. It fails when it finds no tests. On one Mac it took 19 seconds in place of about 150. It also runs on Windows without `make`, through `python tooling/run_tests.py`.
- `make verify` now breaks each document check on purpose and fails when the check does not notice. Run `make mutants` for that step alone. A new test that reads a document needs a mutant in `tests/generation/mutants.json`.
- `make verify` also type-checks and lints every Python file with pyright 1.1.414 and ruff 0.17.7, pinned in `pyproject.toml`. A machine that lacks one, or runs a Python older than 3.11 such as the 3.9 in Xcode, prints "NOT RUN" with the reason and counts it, and `make ci-local` fails on it. Run `make check-python` for these checks alone.
- Run `make merge-ready PR=<number>` to see each check as passed, failed, or not run before a merge, where only success passes, and run `make evidence` to write the check table in `RELEASE.md` from records that `make record` keeps.
- `make specs` also checks a model of crash report consent, with a kill before every write and a disk that can refuse. `core/specs/README.md` ties each step to its function and each check to its test.
- Run `make histories` to check `update` and `adopt` over generated histories of builder edits, factory changes, and cut runs, against the checks in the update model. `make verify` runs 50 of those histories. The saved ones in `core/specs/traces/` can be replayed by another implementation.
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
