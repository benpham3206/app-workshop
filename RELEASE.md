# Release definition: app-workshop 0.2

App-workshop 0.2 makes an app that is ready to upload: it carries what App Store review asks for, holds its own code to Apple's guidance, and will not pass `make release-check` with an unanswered question. This file says what has to be true before the repository gets the tag `v0.2.0`. `TEMPLATE_VERSION` reads 0.2.0.

Items marked "Decision" belong to the owner. An agent does not make them.

## What every checkpoint holds

A checkpoint is a tagged point release of both workshops, written down before its work starts, so the work has a fixed bar. The checkpoints are at the end of this file. Each one has these six parts. A person reads each checkpoint for the six parts before it is tagged.

1. **A builder can.** What a builder can do at this version that they could not do before, in one sentence.
2. **Pieces.** The pieces of work, each with the test that fails without it.
3. **Checks.** The checks that ran, where they ran, and what did not run.
4. **Review.** Who read the work, what they found, and how each finding was answered.
5. **Decisions.** The owner's decisions, each marked Decision. An agent does not make them.
6. **The tag.** The owner's yes for the tag.

## In 0.2

- Every starter app has what an upload needs: a privacy manifest, purpose strings, an icon plan, a release checklist, and `make release-check`, which lists what is still open.
- The starter follows the rules for an app people like, kept as data in `core/principles/app-behaviors.json`. Results are saved, deletion can be undone, and crash reports are saved only after a person turns them on.
- `make check` holds app code to Apple's guidance, and each finding names the rule it comes from.
- Two modules: badges and a mascot. Dew is the placeholder mascot, a person can turn it off, and a release is blocked until the builder draws their own.
- `make design` turns a product's philosophy into type, colors, and icon directions, shows them on a board, and installs the one the builder picks.
- The identity chooses the settings button: a gear for a technical app, three lines for an app led by its look. It keeps its own place in the toolbar.
- Security: crash report consent and deletion run in one order, reports stay out of backups, the secret scan reads staged and working files and says when it could not run, workflow actions are pinned to commits, and every shipping configuration needs a reviewed export compliance answer.

The quick start now walks through a design choice and tells builders to stage their source before `make check`. New and updated starters render empty product links without trailing spaces. Run `make design` after updating to regenerate the board with a single final newline.

The design step, the settings button, and Dew were planned for 0.3 and landed early. 0.3 keeps its proofs: one real product with its own philosophy and a chosen icon.

## Not in 0.2

Sign-in, purchases, onboarding, permission and connection phases, an offline write queue, the AI service, messaging, sensor readers, visionOS, tvOS, and Gaussian splatting.

## Release rules

These rules tell a builder on an older version whether an update can hurt them. Each rule says whether code holds it or the owner still has to decide it.

### What the code already holds

- `product.json` names its `schema_version`. The factory reads version 2 and converts version 1 when it reads one. It refuses any other version with "Unsupported schema_version". `tooling/validate/product.py` holds this, and `tests/generation/test_contracts.py` tests it.
- `plan.json` names its `plan_version`, which `core/contracts/plan.schema.json` fixes at 1. It also records the `TEMPLATE_VERSION` that resolved it and the digest of the `product.json` it came from.
- A generated app's `make check` fails when `product.json` changed after the plan was resolved, and tells the builder to run the factory's update. `tooling/readiness.py` holds this.
- web-workshop reads a plan from another app-workshop version when the plan still fits its copies of the schemas. When a schema refuses the plan, the refusal names both versions and the command that renews the older side.
- `make update` never overwrites a file the builder edited, and it reports a retired file without deleting it. Each app's `.apple-scaffold.json` records the `TEMPLATE_VERSION` it was made from.
- `CHANGELOG.md` starts with Unreleased or the version in `TEMPLATE_VERSION`, and that version and every tagged version have a section. No test holds this, so read `CHANGELOG.md` before a tag.

### Proposals

- Decision: which number a change raises. A fix that asks nothing of the builder raises the last number. A new feature raises the middle number. Before 1.0, a breaking change also raises the middle number. From 1.0 on, it raises the first.
- Decision: what breaks `product.json`. A change breaks it when the factory refuses a spec it accepted before, or reads a field it accepted before with a new meaning. Such a change raises `schema_version`, and the factory converts the older version when it reads one, as it does for version 1.
- Decision: what breaks `plan.json`. A change breaks it when web-workshop's copies of the schemas would refuse a plan they accepted before, or when a field is removed, renamed, or given a new meaning. Such a change raises `plan_version`, and web-workshop takes new copies with `make vendor` in a release of its own that names this one.
- Decision: what breaks a generated app. A change breaks it when an app's `make check` or `make release-check` fails after `make update` where it passed before, or when the builder has to edit their own files.
- Decision: what a builder is told. Each breaking change has a line in `CHANGELOG.md` that starts with "Change:". The line names the field, file, or command, says what now fails, and gives the command or edit that fixes it. The release notes repeat those lines under "Before you use it".
- Decision: the order of a release. One commit sets `TEMPLATE_VERSION` and renames the Unreleased section to that version. The tag goes on the commit that merges it.

## Checks that must pass

| Check | How | Today |
| --- | --- | --- |
| Factory tests | `make verify` locally and on Ubuntu in CI. | Passes at `7515662` on one Mac. It ran 201 tests and skipped 4 without Xcode. |
| Update model | `make specs` locally and on Ubuntu in CI. | Passes on main at 0.2.0. The spec passes, and both mutants fail as they should. GitHub first passed the specs job on 2026-12-14, in run 49428339960 at `0c6a712`. |
| Generated app builds and passes its tests on iPhone Simulator and Mac | `make verify-xcode` | Passes all 201 at `7515662` on Xcode 27.2, run by hand on one Mac |
| Generated app builds and passes its tests in CI | `make verify-xcode` runs for pushes of `v*` tags and for manual dispatch with Xcode enabled. | Passes in run 49428339960 on 2026-12-14, started by hand at `0c6a712` with Xcode 27.2. It ran 224 tests, skipped one, and took 33 minutes of the job's 60-minute limit. |
| An independent review of each change | A separate reviewer | Done on 2026-12-13 for the security fixes, the settings picture, and the design-step fixes. The last review's four app findings are fixed, each with a test that failed before its fix |
| Watch app builds from the current starter | Xcode | The Watch test bundle compiles. The Watch was not booted |
| Generated app runs on a real iPhone | By hand | Not run since 0.1 |
| A widget on a Home Screen | By hand | Not run |
| A Live Activity on a Lock Screen | By hand | Not run |
| One real product takes this version | `make update` | Run on a fresh copy of Stretchy on 2026-12-13: 43 changes applied, the builder's brief kept, `make check` exits 0, and its tests pass on iPhone Simulator. Stretchy itself has not taken it |
| Its site is generated from the same spec | web-workshop `make generate` | Passes on 2026-12-13 with web-workshop 0.2.0. `make generate` writes Stretchy's site from web-workshop at `1adf901`, and the site's own `make verify` passes. No count is given: the note from that day does not match the number of tests in the site's suite at `1adf901` |

## Decisions

- Decided on 2026-12-13: `v0.2.0` is tagged on `74a9b7e` and released.
- Decided on 2026-12-13: accounts and sync are part of 1.0.
- Decision: the tag `v0.1.0`, on the last commit whose version file reads 0.1.0.
- Decision: a license. Until one is added, all rights are reserved.
- Decision: whether CI must run `make verify-xcode`. It needs a macOS runner.
- Decision: Stretchy's philosophy and its icon, which 0.3 needs.
- Decision: whether paid features come before accounts.

## Checkpoint 0.2.1

**A builder can** trust what 0.2.0 shipped, and read how each repository is run.

### Pieces

The state of each piece was read from `git log` and GitHub's pull requests on 2026-12-14. Pull request #47 holds branch `chore/0.2.1-housekeeping`.

| Piece | The test that fails without it | State on 2026-12-14 |
| --- | --- | --- |
| The faults from the two principles reviews of 0.2.0 | Each fix's test is named in its pull request | Merged here in #45 and #46. web-workshop's fixes are merged in its #25, #27, and #28 |
| H1. The README says there is no license, and `GOAL.md` drafts the non-goals | None since 2026-12-15, when the test was cut. A person reads `README.md` and `GOAL.md`. | Done on the branch at `f82e5c7` |
| H2. A changelog and the release rules | None since 2026-12-15, when the test was cut. A person reads `CHANGELOG.md`. | Done on the branch at `d143273` |
| H3. CI runs the model check, and the Xcode job runs on a release tag | None since 2026-12-15, when the test was cut. `make ci-local` runs the workflow's steps. | Done on the branch at `3af7c83` |
| H4. A monthly read of Apple's guidance | None since 2026-12-15, when the test was cut. A person reads the workflow. | Done on the branch at `a193649` |
| H5, this repository's part. Dependabot proposes updates to the workflows' actions once a month | `test_factory_and_generated_workflows_pin_actions_and_set_permissions` in `tests/generation/test_workflow_security.py` reads the workflows' pins and permissions. Nothing reads the Dependabot keys since 2026-12-15. | Done on the branch at `14ad9f6` |
| F2. The quick start works in the order the README gives | None since 2026-12-15, when the test was cut. A person runs the commands of the README. | Done on the branch at `dd43c7c` |
| H8. A cold run of the documents by someone who had not seen them | A run, not a test. The faults it found are F1 and F2 | Done on 2026-12-14. It wrote a report and changed no file in either repository |
| A generated app's tests run on GitHub's Macs, where Time Machine is off and not every simulator runtime is installed | The backup tests in `AppTests/CrashReportsTests.swift` and `AppTests/SyncedResultsTests.swift` read the file's own attribute, not Time Machine's answer. No test covers the simulator runtimes since 2026-12-15. | Done on the branch at `0c6a712`, and passed in GitHub run 49428339960 |
| Aperture takes the update | Aperture's `tools/readiness.py`, which reports the lines its updated rules refuse | Draft pull request #20 in Aperture. Its check reports 13 lines in Aperture's own Swift, and each one is the owner's call |

web-workshop's `RELEASE.md` lists its own pieces. On 2026-12-14, F1, H1, H2, H5, and H7 are done on its branch, and H6 has not started.

### Checks

- At the tag, `make ci-local XCODE=1 SPECS=1` runs on main on one Mac, and GitHub's CI workflow runs on main. web-workshop runs its own `make ci-local` and its `Verify` workflow.
- These run on the merge commit, after this file is written and before the tag. The release notes of `v0.2.1` give each result.
- Known and not fixed at the tag. No run on GitHub covers Dew's tests or the world's tests. Safari, Firefox, a real phone, and a screen reader have not seen the site unless H6 lands first.

<!-- evidence: 0.2.1 -->

`make evidence` wrote this block from `docs/release/records/0.2.1/`. Do not edit it by hand. Each row holds for the commit it names and for no other.

| Check | Commit | Where it ran | Result | Tests |
| --- | --- | --- | --- | --- |
| `CI / verify` | `dbf6f5e` | GitHub Actions, [run 49239984952](https://github.com/benpham3206/app-workshop/actions/runs/49239984952) | passed | no count in the record |
| `CI / verify-xcode` | `dbf6f5e` | GitHub Actions, [run 49239984952](https://github.com/benpham3206/app-workshop/actions/runs/49239984952) | not run: skipped |  |
| `CI / verify-xcode` | `1300712` | GitHub Actions, [run 49351386561](https://github.com/benpham3206/app-workshop/actions/runs/49351386561) | not run: cancelled |  |
| `CI / verify` | `1300712` | GitHub Actions, [run 49351386561](https://github.com/benpham3206/app-workshop/actions/runs/49351386561) | passed | no count in the record |
| `CI / specs` | `1300712` | GitHub Actions, [run 49351386561](https://github.com/benpham3206/app-workshop/actions/runs/49351386561) | passed | no count in the record |
| `CI / specs` | `69fe77d` | GitHub Actions, [run 49397470838](https://github.com/benpham3206/app-workshop/actions/runs/49397470838) | not run: skipped |  |
| `CI / verify-xcode` | `69fe77d` | GitHub Actions, [run 49397470838](https://github.com/benpham3206/app-workshop/actions/runs/49397470838) | not run: skipped |  |
| `CI / verify` | `69fe77d` | GitHub Actions, [run 49397470838](https://github.com/benpham3206/app-workshop/actions/runs/49397470838) | not run: skipped |  |
| `make verify` | `69fe77d` | darwin 27.3.0 arm64, Python 3.15.2 | passed | 219 passed, 4 skipped, 0 failed |
| `make verify-xcode` | `69fe77d` | darwin 27.3.0 arm64, Python 3.15.2 | not run: Pass XCODE=1 to run it. It needs Xcode and takes about five minutes. |  |
| `make specs` | `69fe77d` | darwin 27.3.0 arm64, Python 3.15.2 | passed |  |

<!-- /evidence: 0.2.1 -->

### Review

- The faults fixed in #45 and #46 came from two principles reviews of 0.2.0.
- A separate reviewer read the housekeeping branch at `b950f9d` on 2026-12-14 and found eight faults. `8b79f42` fixes six. `7751c75` fixes the other two, both in the sync model: an upload could be acknowledged with no write on the server, and the clock rule was never reached at two edits. Each now has a check and a mutant that fails it. Nobody has reviewed the fixes themselves.

### Decisions

- Decided on 2026-12-14: a version is tagged when its checkpoint holds. The owner first said to wait, then said to tag each version once it satisfies its checkpoint, without asking again.
- Decision: the non-goals list that H1 drafted in `GOAL.md`.

### The tag

Given in advance on 2026-12-14, for the commit on main that passes the checks above. The tag goes on the commit that merges #47.

## Checkpoint 0.3, the look

**A builder can** choose how their product looks in the browser, and get an app and a site in that look.

### Pieces

| Piece | What it is | The test that fails without it |
| --- | --- | --- |
| Light Box | The builder draws in Sketch, on Apple's UI kit. Apple offers the iOS 27 and iPadOS 27 UI kit and the macOS 27 UI kit in Sketch ([Apple Design Resources](https://developer.apple.com/design/resources/), read on 2026-12-14). A Sketch document is a ZIP archive of JSON files ([Sketch file format](https://developer.sketch.com/file-format/), read on 2026-12-14). A step reads that document into the project: the colors for each appearance, the type, and the icon's layers. The board shows what was read, beside the philosophy and the directions. The workshops build no drawing canvas. | A test reads a fixture Sketch document and finds its colors and type in `product.json`. A color that fails the contrast floor is refused with its ratio. |
| Shadow Box, with web-workshop | What was generated, each check with its result, and what did not run, on one page. | A check that is skipped shows on the page as not run, with its reason. |
| Prism Box, with web-workshop | The release list, the package, the site's publish check, and the way back to the last version. | The page for a product that fails its publish check names what is missing. |
| The workshops go first, with web-workshop | The workshops have their own `product.json`, philosophy, direction, mark, and icon, made through this flow. | The starter's default look is the chosen one, and the placeholder's values are gone from a generated product. |
| Apple's sentences on camera, AR, and on-device models become checks | Research on 2026-12-14 found 32 sentences in Apple's documentation and the App Store Review Guidelines that could become checks. The ones a file check can decide join `config/capabilities/apple-rules.json` and `privacy-rules.json`, each with Apple's sentence, its page, and the day it was read. | Each new rule reports its `bad` lines and passes its `good` lines. |
| The app is fast before a product exists | One command measures launch, the first result, a long scroll, and memory on each device, and the starter and modules are tuned to it. | A two-second sleep at launch moves the launch number, and the comparison reports it. |

web-workshop's `RELEASE.md` holds the rest of 0.3: the site takes the look, first paint on any stack, and checks as named sets.

- Waits on the mockups of Shadow Box, Prism Box, and the page that shows what was read from Sketch, and on the owner's yes on how they feel.
- Not in 0.3. The same research ranked five things to port for the first product, which analyzes posture and form. The camera and AR rules are the piece above. The other four are not in 0.3: body pose on the device, form scoring in plain Swift, a hosted AI module that defaults to the on-device model, and a Gaussian splat viewer that needs the 27 systems. Each is written as a checkpoint piece when it is next, and all come before the first product at 0.8.
- An audit of Apple's design sources on 2026-12-14 found candidates the owner has not ordered yet. The ones for this repository are the Mac icon preview in all six appearances, SF Symbols as design data, a flat icon for marketing, and the launch screen in the chosen direction.

### Checks

One piece is built, in draft pull request #49: `make perf` measures launch, the first result, a scroll, and memory, and `tests/xcode/check_perf.py` holds its comparison. `STATUS.md` gives the numbers and what was not measured. The other pieces have not started.

### Review

Not done. A reviewer who did not make the board or a starter screen sees them beside the owner's UI smells list and three well-known boilerplates, and says which one is ours.

### Decisions

- Decided on 2026-12-14: the builder draws in Sketch, and the workshops build no drawing canvas.
- Decided on 2026-12-14: an app made here opens fast and does not stutter on Mac, iPad, iPhone, and Apple Watch, and the work on speed comes before a product exists.
- Decision: the workshops' philosophy, direction, mark, and icon. Sol draws options and the owner chooses.
- Decided on 2026-12-14: the starter's floors rise to iOS 26, iPadOS 26, macOS 26, and watchOS 26. The change is in draft pull request #49.
- Decided on 2026-12-14: the purpose in `GOAL.md`. Apple's guidance and documentation become checks, the default feels native to Apple's platforms, and a builder's own expression goes on top.

### The tag

Not given.

## Checkpoint 1.0

**A builder can** put a product on the App Store and its site on the web, and keep both up to date from these two repositories, without losing what a person made or what the builder changed.

The bar was written down on 2026-12-13: two real products are live, each an app on the App Store with its site, made and updated by the workshops. Every check in this file has dated evidence. A change to a contract after 1.0 ships with a migration.

### Pieces

Draft pull request #49 holds every piece that says "on the branch". None of them is on main.

| Piece | The test that fails without it | State on 2026-12-15 |
| --- | --- | --- |
| Two products are live, app and site | None. Apple's record of each app is the evidence | Not started. It needs the owner's Apple team and signing |
| What a person makes is kept through an update, a full disk, and a kill. It exports as one file, and an erase leaves none of it | `StoresTests`, `EntryStoreTests`, `FirstTaskTests`, `YourDataTests`, and `SyncedResultsTests` in the starter | On the branch |
| Results are the same on every device | `make verify` runs the sync cases in `core/cases` and plants faults in the Swift core | Partly on the branch. The rules are in Swift and results live in their store. Nothing reaches iCloud |
| Accounts | Not written | Not started. Sync does not need one, because iCloud knows the person |
| Paid features | Not written | The contracts name the options. No starter file sells anything |
| Every screen passes Apple's accessibility audit | `make audit` in a generated app | On the branch, and it has not passed in full. The last run on an iPhone simulator failed on one footer in Settings. No iPad was audited |
| An app made at any tagged version can update | `tests/generation/test_update_histories.py` for the rules. The test that updated an app made at each tag was cut on 2026-12-15 | On the branch. Both tags pass. An edited Swift file that update keeps can stop the build until the builder merges it, and no test builds that app |
| A change to a contract ships with a migration | Not written | One exists, from schema version 1 to 2. Nothing makes the next one |

### Checks

None has run for this checkpoint. Each runs on the commit that gets the tag, and `make evidence` writes the table here.

- `make ci-local XCODE=1 SPECS=1 AGAIN=1` on a Mac whose screen is unlocked, because the tests that read saved files need it. `AGAIN=1` runs every Xcode check, so that no line rests on an earlier pass.
- `make audit` on an iPhone and on an iPad, and `make perf` on each device.
- The quick GitHub jobs cover lint, the type check, Linux tests on Python 3.9, 3.14, and 3.15, TLC, and two Mac checks without an iPhone simulator. The required `verify` gate waits for them all.
- The four simulator jobs run nightly after this workflow reaches the default branch, by hand with Xcode enabled, and on a version tag. A tag runs every check.
- Each product on a real iPhone, with VoiceOver, by a person.

### Review

An independent reviewer read the branch at `b047278` on 2026-12-15 and found 13 faults. Pull request #49 lists each with its state. The work that joined after it is under a second review.

### Decisions

- Decided on 2026-12-13: accounts and sync are part of 1.0.
- Decided on 2026-12-14: sync uses CloudKit, on every device and on the web.
- Decision: which two products.
- Decision: a license.
- Decision: whether iCloud starts on, whether Erase Everything offers this device alone, and how long an old version of a result is kept.
- Decision: whether accounts and paid features stay in 1.0 when neither product needs them.

### The tag

Not given. It waits for the owner's yes.
