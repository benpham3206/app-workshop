# Status

## Current goal

One product spec feeds the app and its site. See `GOAL.md` and `ARCHITECTURE.md`.

## Factory CI

The quick CI jobs run on pull request pushes, including drafts, and on pushes to `main`. Linux runs lint, the type check, the factory tests on Python 3.9, 3.14, and 3.15, and the TLC models. Two Macs run the native app tests and the factory tests without booting an iPhone simulator. The required `verify` job waits for each quick job to succeed.

The four simulator jobs run nightly, by hand with Xcode enabled, and on version tags. The schedule starts when this workflow reaches the default branch. A push to `main` leaves the nightly run going. A tag forces every check. The Macs use Xcode 27.2 from the [GitHub Xcode 27 image software list](https://github.com/actions/runner-images/blob/main/images/macos/xcode-27-arm64-Readme.md#xcode), read on 2026-12-14.

Run 49428339960 on 2026-12-14 was the first on GitHub to pass all three jobs, at `0c6a712`. Its Xcode job ran 224 tests, skipped one, and took 33 minutes. Run 49571402142 on 2026-12-15 was cancelled at the 60-minute limit. Run 49799271101 passed all seven jobs on 2026-12-16, before the workflow split into two speeds.

## Update protocol histories

`tests/generation/test_update_histories.py` runs `update` and `adopt` on real folders over generated histories. After each step it checks the seven checks of `core/specs/FactoryUpdate.tla` and three promises from the builder-files skill. `make verify` runs it. On 2026-12-14 at `dd7fabb`, on one Mac, `make verify` passed, and `make histories` in a fresh clone ran seeds 1 to 500, broke no check, and wrote the saved histories in `core/specs/traces/` again with no change. No fault in `update` or `adopt` was found. The new module took 14 to 15 seconds in three runs at a load average of 12 to 14, and 16 to 35 seconds in four runs on a busier machine. It has not run on Linux, where CI runs `make verify`.

## Working

- `product.json` (schema version 2) is the selection. A version 1 `project.json` migrates.
- Every module, platform, identity, and preset has a contract held to a schema. The catalog and the files on disk are checked against each other.
- A selection resolves to one plan. Generation, adoption, and conflict-safe updates read it. Editing `product.json` in a generated app and running `make update` reselects.
- A generated app's `make check` reads the plan and the rules as data: plan freshness, owed gates, entitlements, Info.plist keys, purpose strings, required-reason APIs, and the privacy manifest against the spec.
- The `apple` starter generates its own Xcode project: one app for iPhone, iPad, and Mac, a watch app, and a widget extension for the `widgets` and `active-activity` modules.
- A generated app needs iOS 26, iPadOS 26, macOS 26, or watchOS 26 or later. The four platform contracts in `platforms/` hold these floors, and the project file copies them. Apple's [App Store support page](https://developer.apple.com/support/app-store/), read 2026-12-14, counts devices that transacted on the App Store on June 7, 2026: 79 percent of all iPhones ran iOS 26, and 68 percent of all iPads ran iPadOS 26. The page gives no figures for Mac or Apple Watch. `make update` names any floor it would raise above an app's own before it writes it.
- A sensor is off twice: no code, key, or prompt until `product.json` names it with a reason, and a per-person switch that starts off.
- Apple's design principles and HIG foundations are data (`core/principles/apple-design.json`), checked against the files they name and rendered for the factory and for each generated app.
- `site.home` (`page` or `place`) joins `site.world` in the spec and the plan, so one file sets how far the site leans from function to form.
- The first task's phases are a statechart region (`core/statechart/app.json`). The workshop writes its Swift types and the states page from it and refuses a chart with a phase nobody can reach or leave.
- Every app ships with the parts an upload needs: an Icon Composer icon for every appearance (`make icon-preview` renders them), the export-compliance key, the system font in the identity's design, and crash reports that start off and stay on the device. The `notifications` module adds a daily reminder that asks for permission when the person turns it on.
- A generated app's `make release-check` lists what still stops an upload: the starter's icon, an `example.com` bundle id or link, and each open gate.
- The rules for an app people like are data (`core/principles/app-behaviors.json`): 23 rules in seven groups, each with the file that holds it, what checks it, and what is left for the product. Every app carries them as `docs/ux/BEHAVIORS.md`.
- The starter follows them: results are saved after every change and read back at launch, progress appears only after 300 ms, and one haptic marks a result. `make check` fails on a string that shows an error code, because Apple's Alerts page says an alert title is never one, and the rule quotes the sentence. A string that asks "Are you sure", an emoji, a selling word, or the not-just formula is advice. The check prints a note and still passes, because the same page asks for a confirmation before an uncommon action that cannot be undone.
- Two more optional modules: `badges` (an award for a result, earned once and kept) and `mascot` (a character whose mood follows the task's phase, with a placeholder that `make release-check` lists until it is replaced).
- Apple's guidance is checked by `make check` in every app, and each finding names its rule: 28 rules from the Human Interface Guidelines and Apple's API documents (`config/capabilities/apple-rules.json`). Fifteen of them, read on 2026-12-14, cover ARKit, Object Capture, Gaussian splats, Foundation Models, and headphone motion. A support check in another Swift file, a purpose string in the project, or an entitlement answers them. No starter file uses these APIs, so a fresh app reports none of them. The check also covers 80 APIs that the Xcode 27.2 SDK deprecates without a build warning (`config/capabilities/apple-deprecations.json`, written by `make apple-deprecations`). Each rule carries code it must report and code it must pass. `core/principles/APPLE-COVERAGE.md` lists all 166 Human Interface Guidelines pages with what reads each: 7 are checked by a rule, 18 are held by the starter or a review, and 133 are open.
- The design step accepts one or more directions based on the philosophy in `product.json`. A direction can name an optional icon idea and a custom typeface for the builder. The board uses the app's effective colors and the system font design. It replaces its previous output after every expected screenshot is present. `make check` reports the ratio and floor for contrast failures. Once the builder replaces the App Icon, updates leave the whole package in place.
- The mascot module's placeholder is Dew, a drop of glass that answers taps, drags, throws, and typing, with tests on its model. It has not been tried by hand on a device. The module is `Shared/Mascot.swift`, under 120 lines: the moods, the setting, and the view that shows a character for the task's phase. How Dew plays is one example in `Shared/MascotPlay.swift`. A builder deletes it with `MascotArt.swift` and its tests, writes a `MascotCharacter` of their own, and lists the three deleted paths under `unmanaged` in `.apple-scaffold.json` so `make update` does not add Dew again. The settings switch takes its name from `MascotCharacter.name`.
- A generated app's `make check` checks its Swift against `.swift-format` with the swift-format that comes with Xcode, and `make format` rewrites the files. The config is the builder's to change. Without swift-format the check says the format was not run. An app made before this gets the config on `make update`. A starter file the builder edited keeps its old format, so `make check` fails on it until the builder runs `make format`. The format check runs only where someone runs `make check`: the generated app's workflow runs `make ci-test`, which does not lint. A builder who changes `.swift-format` and runs `make format` has edited every starter file, so a later `make update` reports those files as conflicts. `check` in the generated Makefile has no commands of its own. The structure check and the starter's lint are its prerequisites, in that order, so a format failure does not hide the structure check, and an app whose `starter.mk` adds a prerequisite or commands to `check` still runs it.
- The tracked secret scan checks for the key prefix each vendor's page names (Stripe, Clerk, RevenueCat, Supabase, OneSignal, AWS, GitHub), a private key such as the one in a Firebase service account file, a service-role JWT, and a secret assigned in an `.xcconfig`. The comment above the shapes in `tooling/readiness.py` lists each page and the day it was read. No page gives a key length, so each length is the scan's own floor.
- A scan that cannot run says it was not run. The factory's own scan (`scripts/security-check.sh`) then exits 3 and `make verify` fails. A generated app's `make check` prints the same words and still exits 0, and its `make release-check` fails until the scan runs.
- A local CI record goes to GitHub as a commit comment and never as a passing check.
- `make update` runs when the app's record names a module or starter the factory has retired. It reads the selection from `product.json` and keeps the retired files. It also runs for an app that selects visionOS with the starter. The app's code stays as it is, and the planning files update.
- On 2026-12-13 at `7515662`, `make ci-local XCODE=1 SPECS=1` ran on one Mac. `make verify` ran 201 tests, passed 197, and skipped four that need Xcode. `make verify-xcode` passed all 201 in 292 seconds on Xcode 27.2. `make specs` passed one spec, and both mutants failed, as they should. A count in this file names its commit, and a test fails when one does not.
- On 2026-12-14 at `dc6580e`, `make specs` ran on one Mac and checked three models: the update protocol, sync revisions, and sync accounts. All three passed, and each of the six mutants failed its named check. The sync models check rules only. The rules are in Swift in draft pull request #49. There is no JavaScript sync code, and nothing has run against CloudKit.

## First run

In draft pull request #49. The `first-run` module turns the questions under `first_run` in `product.json` into one screen each, with no Swift to write. Its choice, date, text, age, and birth-date controls are system controls. A generated app with each kind built and passed its unit tests on an iPhone 17e Simulator and on a Mac on 2026-12-14, and the iPhone run drew every screen in light, dark, and at the largest text size.

- A birth date is listed in the privacy manifest and in the plan, though Apple's App privacy details page (read 2026-12-14) says data kept only on the device need not be disclosed in App Store Connect. The owner can choose to drop that listing.
- An age question adds the Declared Age Range entitlement. Xcode signs it only with a development team, so ad hoc Mac builds leave it out.
- `make verify-xcode` does not pass on this Mac. On 2026-12-14, 292 of 293 tests passed and `test_starter_passes_its_tests_on_iphone_and_mac` failed. In a rerun its iPhone tests passed, then it failed because a fresh `make test` compiles `PerformanceTests.swift`. Commit `e836c2a`, before this module, fails the same way. The test stops before its Mac step, which passed when run by hand.
- The iPhone test runner hung before connecting in two of five runs of the app with every module. The cause is not known. The app launched by hand showed its first question, and the one run without this module passed. Some runs on this Mac overlapped another agent's Xcode build.
- Not checked: the real age sheet on a signed device with an Apple Account, VoiceOver on a device, and a review by someone who did not build it.
- web-workshop needs `make vendor` for the new `first_run` field and the plan's `device_only` mark, and its privacy page should say a date marked `device_only` stays on the device.

## Cold-run follow-up

The quick start takes a new app through a sample design, the factory update, and a check with its source staged in Git. The generated app prints the tracked secret scan result after its gate list. A generated-file test checks the starter and its design board for trailing whitespace and final newlines.

## Reading a Sketch document

`make sketch-read SKETCH=file PROJECT=dir` reads a saved Sketch document into the project's `product.json` without a running Sketch. The light and dark palettes go into `tokens`, and the text styles and any drawn Increase Contrast colors go into the new optional `sketch` field. `design/directions/README.md` gives the swatch names. `tests/generation/test_sketch.py` opens a fixture that `tests/fixtures/sketch/look.py` builds from the file format. No test depends on Sketch. Nothing reads `sketch.type` or `sketch.contrast` yet. web-workshop's copy of the schema has no `sketch` field and allows no unknown field, so web-workshop needs `make vendor` before it reads a `product.json` that has one.

## Turning a rule off for an app

A builder turns one of Apple's guidance rules off for the whole app with `checks_off` in `product.json`, a list of a rule id and the reason. The reason needs at least 12 characters, the same as a line's `// allow`. The factory refuses an unknown id and lists the real ones, a short reason, and an id named twice. The tracked secret scan, the match between code and entitlements, and the privacy manifest have no switch, and naming one fails with the reason. A generated app's `make check` prints each rule that is off with its reason on every run, and `make release-check` prints the list last. The rules have no groups, so each entry names one rule. `tests/generation/test_checks_off.py` covers it. web-workshop's copy of the schema has no `checks_off` field, so web-workshop needs `make vendor` before it reads a `product.json` that has one.

## Evidence limits

Built and tested with Xcode 27.2 on 2026-12-12: every module and every sensor that compiles without visionOS, for iPhone Simulator and Mac. Run by hand on iPhone 17 (iOS 26.5), iPhone Duo closed, half open, and open (iOS 27.2), iPad Pro 11, Apple Watch SE 40mm, and Mac.

Not run: visionOS and tvOS. No starter target builds either. The starter refuses a selection that names visionOS, and the `surroundings` and `hands` sensor files have never compiled. Also not run: a widget on a Home Screen, a Live Activity on a Lock Screen, any sensor on hardware, and a physical iPhone Duo. No starter file reads a sensor yet; each sensor file holds its availability check and its switch.

iPhone Duo: the app is built with the iOS 27 SDK and the system lays it out on both displays. It has not been submitted for the Made for iPhone Duo badge, and that needs Duo screenshots approved by Apple.

The contracts state what Apple documents as of each source's check date. The collected-data entries for third-party options (RevenueCat, Supabase, Firebase, Clerk, OneSignal) are starting points. Confirm each against the vendor's current privacy guidance before release; the notes in the plan say so.

The code checks in `make check` match text patterns. They catch a missing entitlement or key for code that is present. They do not prove a capability works, and a passing check does not approve a release.

Identities hold no color values. The colors come from the chosen direction's accent and neutrals, or from `tokens` written by hand in the spec, which win. The site reads all six; the app reads the accent.

The board draws in the iPhone Simulator, or in the iPad Simulator when the app has no iPhone target. It shows light and dark with and without Increase Contrast, the largest text size, and fixed sample results. Check native control contrast on a device.

## Speed measures

In draft pull request #49, an app made with the `apple` starter has `make perf DEVICE=iphone|ipad|mac|watch`. On 2026-12-14 it measured launch, the first result, a scroll, and memory on iPhone, iPad, and Apple Watch simulators with Xcode 27.2 on a Mac with an M3 Max. Three iPhone 17 runs of one commit put launch between 2.53 and 2.81 s, Start to the first result between 1.21 and 1.25 s, and the memory in use after the scroll between 41,425 and 41,582 kB. These compare commits on that Mac and set no budget.

Not measured: any iPhone, iPad, or Apple Watch device; the Mac, where automation mode was off and the run stopped with "Timed out while enabling automation mode"; scroll hitches, which a simulator did not report; cold launch; and the end of the 2,000 entry list. The Mac steps of the UI tests have therefore never run.

The starter's widget crashed when the system loaded it, in 0.2.0 too. This branch fixes it.

## Monthly Apple guidance review

On 2026-12-14, the local [Human Interface Guidelines](https://developer.apple.com/design/human-interface-guidelines) and Xcode 27.2 checks matched the committed ledger and deprecation list.

The [Apple guidance workflow](.github/workflows/apple-guidance.yml) schedules the guidelines check for the first day of each month at 08:17 UTC. The schedule has not run. A manual start runs both checks. Each check opens an issue with its reported difference. If the same report already has an open issue, the check comments there.

The manual SDK job selects Xcode 27.2 build 27B52 at `/Applications/Xcode_27.2.app` on the Arm64 `xcode-27` runner. The [runner image list](https://github.com/actions/runner-images#available-images) and its [Xcode 27 software list](https://github.com/actions/runner-images/blob/main/images/macos/xcode-27-arm64-Readme.md) were read on 2026-12-14.

## Ownership

Engineering method comes from the external Principles skills. Sales, publishing research, and App Store templates belong to distribution. The site and its legal pages belong to web-workshop, which vendors this repository's product schema. The links are in `docs/GUIDE.md`.

## Next smallest step

Adopt the first real app's `product.json` and generate its site from the same file with web-workshop. Then write the first sensor reader the product needs.

## Checks that break the checks

At `32340d0` on one Mac, `make verify` passed, and each of the 29 mutants in `tests/generation/mutants.json` failed its test. A test whose own code reads a Markdown file, a workflow, or `dependabot.yml` fails `make verify` until a mutant names it. GitHub has yet to run this.

## Release evidence and merge readiness

`make evidence` writes the check table in checkpoint 0.2.1 of `RELEASE.md` from the records in `docs/release/records/`, and a test fails when the table differs from them. A person or agent keeps a record with `make record`. `make merge-ready` passes only when every check that GitHub's rulesets require succeeded on the head commit and the pull request is not a draft. The ruleset for `main` requires `verify`. The gate now requires the specs and every other quick job to succeed.
