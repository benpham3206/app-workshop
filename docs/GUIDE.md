# The guide

[The README](../README.md) is the short version. This is the rest.

- [Purpose and goal](#purpose-and-goal)
- [Choose a look, step by step](#choose-a-look-step-by-step)
- [Run and maintain an app](#run-and-maintain-an-app)
- [Bring an app you already have](#bring-an-app-you-already-have)
- [What the factory supplies](#what-the-factory-supplies)
- [Working with agents](#working-with-agents)
- [Repository map](#repository-map)
- [External material](#external-material)

## Purpose and goal

App Workshop exists so a builder can ship a native Apple app that is complete, current, and their own.

The goal is the most comprehensive and modern boilerplate for Apple apps. Comprehensive means a generated app carries what a shipped app needs. It does not yet. `RELEASE.md` names the gaps, and each release closes some of them on the way to 1.0. Modern means it follows Apple's current guidance, and each rule cites the page it came from and the day it was read. Neither limits what the builder can make. The product's ideas, world, and experience come from `product.json` and the builder's own files. The workshop chooses no product. Every check is a floor, a minimum with a reason, and never a closed list of what an app may be.

App Workshop runs without [web-workshop](https://github.com/benpham3206/web-workshop). Nothing here imports, runs, or reads it. To ship, an app still needs a published privacy page and support page. web-workshop makes them, and any host can serve pages you write yourself. The two also work in tandem. The same `product.json` generates the app here and its site there. They share that file, its schemas, and the design coverage data, and no code.

A product-neutral factory for native Apple apps. Write one `product.json`: the platforms, identity, and optional capabilities. The factory resolves it against its contracts into a plan, generates an app scaffold from the plan, adds the starter when you ask for it, and carries later factory changes into existing apps without overwriting your edits.

This repository owns app construction and build verification. The [Principles skills](https://github.com/benpham3206/principles) supply the engineering method. Sales, publishing, and hosted legal templates live in the repositories linked below.

## Choose a look, step by step

This makes an iPhone app and gives it its first design direction. `make design` uses Xcode with an installed iOS Simulator runtime. Set `DEVELOPER_DIR` if Xcode is not the active developer directory. Xcode 27.2 has Python 3.9.6 at `/usr/bin/python3`, read with `/usr/bin/python3 --version` on 2026-12-15.

Run these commands from the factory checkout.

```sh
make init PRESET=minimal NAME="My App" SLUG=my-app OUTPUT=my-app.json
make plan CONFIG=my-app.json
make generate CONFIG=my-app.json OUTPUT=dist/my-app STARTER=apple
cd dist/my-app
```

Add a sample philosophy to the app's `product.json`. Then print the design brief.

```sh
python3 - <<'PYTHON'
import json
from pathlib import Path

path = Path("product.json")
product = json.loads(path.read_text())
product["philosophy"] = {
    "experience": "You jot down one task and see what to do next.",
    "feel": ["like a paper notebook"],
}
path.write_text(json.dumps(product, indent=2) + "\n")
PYTHON
make design-brief
```

Copy this example to `design/directions.json`. Run `make design` and open `docs/design/board/index.html` to see the direction on the first screen.

```sh
cat > design/directions.json <<'JSON'
{
  "schema_version": 1,
  "directions": [
    {
      "id": "paper",
      "name": "Paper notebook",
      "type": {
        "design": "serif",
        "answers": "feel[0]",
        "why": "Serifs give the headings a printed look."
      },
      "color": {
        "accent": "#2E6B4F",
        "neutral": "warm",
        "answers": "feel[0]",
        "why": "Green ink marks actions on a warm paper background."
      }
    }
  ]
}
JSON
make design
```

Choose the direction. Return to the factory checkout and run the update printed by `make design-choose`.

```sh
make design-choose DIRECTION=paper
cd ../..
make update PROJECT="$PWD/dist/my-app" APPLY=1
cd dist/my-app
```

Review the app files, then stage them before the first check so the tracked secret scan has files to read.

```sh
git init
git add -- .
make check
```

`Tracked secret scan: clean` means the scan ran and found no matches. `Tracked secret scan: findings` means it ran and found matches. `Tracked secret scan: not run` gives the reason the scan was skipped. The check can exit successfully when the scan was skipped.

## Run and maintain an app

In the generated app, run `make run` to build and launch in Simulator, or `make test` to run the Swift Testing state tests. Both use Xcode and an installed iOS Simulator runtime. Run `make icon-preview` to render the app icon in each appearance. Run `make release-check` to see what still stops an upload.

In the factory, run `make verify` for repository checks, `make ci-local` to record the workflow checks for a commit, or `make specs` to model-check the update protocol with Java and `tla2tools.jar`. With no arguments, `make generate` writes the preview to `dist/neutral-preview/`. `make verify-xcode` uses Xcode and an installed iOS Simulator runtime. It runs the checks in `tests/xcode/` side by side on simulators of its own, named "App Workshop checks", one for each 16 GB of memory. A check whose inputs are what they were when it last passed does not run again, and its line names the commit it passed at. `AGAIN=1` runs every check. The simulators stay on for the next run. `python3 tooling/xcode_simulators.py stop` shuts them down, and `delete` removes them.

`make init` writes a selection from a preset in `config/presets/`. You can also copy `examples/neutral-preview/product.json`, or `examples/every-field/product.json` to see every optional field. Choose an identity, platforms, and modules from `config/catalog.json`. `translucent_window: true` lets the desktop show softly through the Mac app's window, and gives the Mac app's Settings a switch for it; it is off unless the spec turns it on. A module with a build-or-buy choice takes its default unless `options` names another. Generation requires an empty destination. The planning files cover iOS, iPadOS, macOS, watchOS, and visionOS. The starter builds for iOS, iPadOS, macOS, and watchOS. It refuses a selection that names visionOS, because no check has built it there.

See [Liquid Glass in the Apple starter](../design/materials/GLASS.md) for material placement, the two glass checks, and the Mac window walkthrough.

Each identity draws its own material behind the empty list and the first run. `material` in `product.json` chooses another recipe, `none`, or layers of your own: see [materials](../design/materials/README.md). An app with a material needs Xcode's Metal Toolchain to build.

The generated app holds its own `product.json`. To add a module or change an option later, edit that file and run `make update` again: the plan, the module files, and the gates follow the new selection. `make check` in the app fails while the plan is older than the spec. A `project.json` from before version 0.8.0 still works; `python3 tooling/scaffold.py migrate --config old.json` prints its current form.

[web-workshop](https://github.com/benpham3206/web-workshop) generates the product's site from the same `product.json` and the app's `resources/plan.json`, so the site's privacy page lists what the app declares.

## Bring an app you already have

To add the scaffold to an existing app and receive later changes, run these commands from the factory:

```sh
make adopt CONFIG=my-app.json PROJECT=path/to/app
make update PROJECT=path/to/app               # report only
make update PROJECT=path/to/app APPLY=1       # update files you never edited
```

Adoption preserves app source and existing root instructions. It writes nothing when a generated path conflicts. Updates preserve edited files and the whole icon package once you edit or replace it. They report retired files and leave them in place.

## What the factory supplies

- An optional starter (`--starter apple`) with a generated Xcode project in Swift 6: one app for iPhone, iPhone Duo, iPad, and Mac, a watch app, and a widget and Live Activity extension when the selection names them. One task owner with tests, and `make run` for each device.
- Every device sensor as a file that is left out until `product.json` names the sensor with a reason, and a switch that starts off for each person. The catalog is `config/capabilities/sensors.json`.
- A statechart as data, `core/statechart/app.json`. The workshop writes the first task's phases, events, and transitions from it as Swift, and draws it in the app's `docs/ux/STATES.md`.
- Apple's eight design principles and the Human Interface Guidelines foundations as data, with the file that holds each one in the app and on the site: `core/principles/APPLE-DESIGN.md`.
- What an app people like does, as 23 rules that can be checked: `core/principles/APP-BEHAVIORS.md`. The starter saves every change, hides a wait shorter than 300 ms, asks for permission at the moment of use, and marks a result with one haptic.
- Apple's guidance as checks, in `core/principles/APPLE-COVERAGE.md`. `make check` in an app reports a fixed font size, a color written as numbers, a spinner on Apple Watch, a permission asked at launch, and 80 APIs the SDK deprecates without a warning. `python3 tools/readiness.py --explain <id>` prints Apple's sentence and code that passes.
- A design step that starts with the experience in `product.json`. Write one or more directions that quote or reference the philosophy. `make design` draws each direction on the starter's first screen and measures contrast for the colors the app and site will get. `make design-choose` records the pick. The factory builds the system type and accent. The icon idea is optional, a custom face is recorded for the builder, and `beyond` keeps ideas the builder will make by hand. See [the design guide](../design/directions/README.md).
- App specifications for the first useful result, flows, state, native interactions, identity, icons, privacy, and architecture.
- Optional capability contracts for accounts, commerce, sync, notifications, widgets, Live Activities, App Intents, background work, sharing, badges, pins, attachments, drawing with Apple Pencil, on-device intelligence, and a mascot. Each has a README for the builder and a `contract.json` the generator reads: capabilities, entitlements, Info.plist keys, collected data, gates, and tests.
- A resolved plan in each app, and a `make check` that compares the app's code, entitlements, Info.plist, and privacy manifest with it.
- Release requirements, evidence gates, and troubleshooting filtered to the selected platforms and modules. A passing structure check does not approve a release.
- A tracked-secret scan, signing exclusions, privacy manifest, icon and entitlement requirements, and version checks for the starter.
- What an upload needs in every starter app: a placeholder Icon Composer icon wired for iPhone, iPad, Mac, and Watch; the export-compliance key; the system font in the identity's design (`docs/design/TYPE.md` explains why Apple's font files cannot be bundled); and crash reports that start off, stay on the device, and are sent one at a time by the person. The `notifications` module adds a daily reminder. `make release-check` lists each placeholder until it is replaced.

The starter has no visionOS or tvOS target. Upload automation and store publishing are outside the current implementation.

## Working with agents

Start at [AGENTS.md](../AGENTS.md). [The navigation map](agents/NAVIGATION.md) identifies the owning files. Give each assignment a bounded goal, exact write scope, granted capabilities, constraints, and acceptance evidence. Signing, account, pricing, and submission actions require the builder's explicit authorization.

[The Apple quality guide](../PRINCIPLES.md) is locally authored and records app-specific review and release expectations. It is separate from the external Principles skills.

## Review before a push to road-to-1.0

Work reaches `road-to-1.0` only after a second model has read it. `make review` makes that a check you can run instead of a step to remember.

1. Commit everything. `make review` refuses while a tracked file has uncommitted changes, because a review names one commit.
2. Set the reviewer once per clone. It is a command that reads the review on stdin and prints findings that end in a Verdict line. Pick a model other than the one that wrote the change:

   ```sh
   git config workshop.reviewer 'codex exec -m gpt-6.2-sol -s read-only --ephemeral --color never -'
   git config workshop.reviewer 'claude -p --safe-mode --model opus --no-session-persistence --tools=Read,Grep,Glob'
   ```

   `REVIEWER='...'` in the environment overrides it for one run. On the make command line, write a dollar sign in it as `$$`. The Claude line ran a review of this workshop with `--model haiku` in place of `opus`. The Codex line comes from `codex exec --help` and has not run yet. Its read-only sandbox lets the reviewer read files and change none; the help names no separate switch for network access.
3. Run `make review`. It compares HEAD with its upstream branch, or with `origin/road-to-1.0`, or with the default branch, whichever first lacks HEAD. `REVIEW_BASE` names another. It sends `docs/REVIEW-BRIEF.md`, `AGENTS.md`, the commit messages, and the diff, and refuses to send anything the tracked-secret scan in `tooling/readiness.py` would find. The scan covers what `make review` sends. Both reviewer commands can also read files in the clone, ignored ones such as `.env` included, so keep keys outside it. It stops the reviewer after `REVIEW_TIMEOUT` seconds, 1200 by default.
4. Read `.reviews/<commit>.md`. It names the reviewer, the model, the date, the range of commits, and the findings, and ends with `Verdict: pass` or `Verdict: changes requested`, as the reviewer decided. A reviewer that fails, times out, prints nothing, or ends on any other line writes no record, and an earlier record of the same commit stays as it was. The records stay in this worktree's `.reviews/` and out of Git, because committing one would make a new commit that it does not name.
5. `make push-check` fails unless HEAD has a passing review that covers every commit `origin/road-to-1.0` lacks. When it cannot check that range, because this clone has no `origin/road-to-1.0` or the push creates the branch, it fails and says why. `make hooks` installs `scripts/pre-push.sh` as the clone's pre-push hook, which runs the same check on a push to `road-to-1.0` and leaves other branches alone. The hook is optional, and `git push --no-verify` skips it.

## Repository map

| Directory | Contents |
| --- | --- |
| `core/` | Contract schemas, and shared Apple app performance, Liquid Glass, and security requirements. |
| `config/` | Selection catalog, product schema, capability and privacy vocabularies, presets, process, and troubleshooting rules. |
| `design/`, `ux/` | Identity recipes, icon process, native interactions, and recovery patterns. |
| `platforms/` | A profile and a contract for each of the five supported Apple platforms. |
| `modules/` | A README and a contract for each optional capability. |
| `templates/`, `tooling/` | Generated files, the Apple starter, generator, checker, and planners. |
| `docs/` | App process, compatibility, Apple guideline audit, and navigation. |
| `scripts/` | Locally owned repository structure, token, and tracked-secret checks, and the optional pre-push review hook. |
| `tests/` | Contract, plan, generation, adoption, update, migration, security, and optional Simulator checks. |

The quick CI jobs run on pull request pushes, including drafts, and on pushes to `main`. Linux runs the factory tests on Python 3.9, 3.14, and 3.15. It also runs the linters and the type check. The large TLC model and the remaining configs run on separate Linux runners. Each part reports a current pass or names its earlier pass on the same inputs. Two Macs check the native app and factory separately without starting an iPhone simulator. Each Mac checks its installed Xcode and system before deciding whether it needs to build. The required `verify` job requires success from every quick job. A manual run or a tag that asks for the simulator checks must pass those too. The Mac runs the factory tests with the Python, shell, and Swift that come with Xcode, and leaves the long update histories to Linux. The sync rules print `NOT RUN AGAIN` and the commit they passed at when nothing they read has changed. `AGAIN=1` and a version tag run everything.

Four more Mac jobs cover the iPhone tests and design readings, the accessibility audit, planted faults, and performance. They run nightly, on a `v*` tag, or when a manual run has Xcode enabled. The nightly schedule starts after this workflow reaches the default branch. Nightly runs reuse earlier passes on unchanged inputs. A tag runs every check. To force the same coverage by hand, turn on `again`.

`make ci-local` runs the linters, type check, and factory tests in a fresh clone of the commit and records which steps passed, failed, or did not run under `.ci-local/`. `XCODE=1` adds `make verify-xcode` with your local Xcode. `SPECS=1` adds `make specs` with your local Java and `tla2tools.jar`. `AGAIN=1` reruns selected checks whose inputs are unchanged. A step in which every check was unchanged is recorded as not run. `POST=1` leaves the record as a comment on the commit on GitHub. It sets no check, because the author's own run is not a review. Use the record to show what you ran before GitHub checks the commit, and paste it into the pull request.

## External material

| Material | Home |
| --- | --- |
| Account, payment, review, legal, and acquisition research | [Distribution research](https://github.com/benpham3206/distribution/tree/main/research/app-store-to-first-subscriber) |
| Product and publishing platform research | [Productivity platform research](https://github.com/benpham3206/distribution/tree/main/research/productivity-platform) |
| Store page and measurement templates | [App Store templates](https://github.com/benpham3206/distribution/tree/main/templates/app-store) |
| Privacy policy, Terms of Use, and support page templates | [Legal templates](https://github.com/benpham3206/web-workshop/tree/main/templates/legal) |

The research is dated. Recheck current Apple requirements before release.
