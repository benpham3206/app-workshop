# Release definition: app-workshop 0.2

App-workshop 0.2 makes an app that is ready to upload: it carries what App Store review asks for, holds its own code to Apple's guidance, and will not pass `make release-check` with an unanswered question. This file says what has to be true before the repository gets the tag `v0.2.0`. `TEMPLATE_VERSION` reads 0.2.0.

Items marked "Decision" belong to the owner. An agent does not make them.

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
- `CHANGELOG.md` starts with Unreleased or the version in `TEMPLATE_VERSION`, and that version and every tagged version have a section. `tests/generation/test_changelog.py` holds this.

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
| Update model | `make specs` locally and on Ubuntu in CI. | Passes on main at 0.2.0. The spec passes, and both mutants fail as they should. GitHub has yet to run the specs job. |
| Generated app builds and passes its tests on iPhone Simulator and Mac | `make verify-xcode` | Passes all 201 at `7515662` on Xcode 27.2, run by hand on one Mac |
| Generated app builds and passes its tests in CI | `make verify-xcode` runs for pushes of `v*` tags and for manual dispatch with Xcode enabled. | GitHub has yet to run the revised Xcode job. |
| An independent review of each change | A separate reviewer | Done on 2026-12-13 for the security fixes, the settings picture, and the design-step fixes. The last review's four app findings are fixed, each with a test that failed before its fix |
| Watch app builds from the current starter | Xcode | The Watch test bundle compiles. The Watch was not booted |
| Generated app runs on a real iPhone | By hand | Not run since 0.1 |
| A widget on a Home Screen | By hand | Not run |
| A Live Activity on a Lock Screen | By hand | Not run |
| One real product takes this version | `make update` | Run on a fresh copy of Stretchy on 2026-12-13: 43 changes applied, the builder's brief kept, `make check` exits 0, and its tests pass on iPhone Simulator. Stretchy itself has not taken it |
| Its site is generated from the same spec | web-workshop `make generate` | Passes on 2026-12-13 with web-workshop 0.2.0. `make generate` writes Stretchy's site from web-workshop at `1adf901`, and the site's own `make verify` passes 28 tests and skips 6 |

## Decisions

- Decided on 2026-12-13: `v0.2.0` is tagged on `74a9b7e` and released.
- Decided on 2026-12-13: accounts and sync are part of 1.0.
- Decision: the tag `v0.1.0`, on the last commit whose version file reads 0.1.0.
- Decision: a license. Until one is added, all rights are reserved.
- Decision: whether CI must run `make verify-xcode`. It needs a macOS runner.
- Decision: Stretchy's philosophy and its icon, which 0.3 needs.
- Decision: whether paid features come before accounts.
