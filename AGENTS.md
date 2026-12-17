# Agent operating rules

## Purpose and goal

App Workshop exists so a builder can ship a native Apple app that is complete, current, and their own. The goal is the most comprehensive and modern boilerplate for Apple apps, with room for the builder's own ideas, world, and experience. `docs/GUIDE.md` says this in full. For your work it means:

- Add what a shipped app needs, with a current Apple source and the day you read it. Add nothing from memory.
- Write each check as a floor, a minimum with a reason. Never turn one into a closed list of what a builder may choose.
- Keep this repository working alone. It shares `product.json`, its schemas, and the design coverage data with web-workshop, and no code. After a change to one of them, the site workshop renews its copies with its own `make vendor`.

These instructions govern work in this product-neutral Apple ecosystem boilerplate. Follow the user's current request when it sets a narrower scope. Do not infer a product, target audience, price, or supported device from the folder names.

Use the [Principles skills](https://github.com/benpham3206/principles) for engineering method.

## Read first

1. Read `GOAL.md`, `STATUS.md`, `ARCHITECTURE.md`, `PRINCIPLES.md`, `core/principles/GLASS-AND-PERFORMANCE.md`, `core/principles/SECURE-FAST-DEFAULTS.md`, `design/NATIVE-REVIEW.md`, `README.md`, `docs/GUIDE.md`, `docs/agents/NAVIGATION.md`, and `docs/research/apple-guideline-audit.md`.
2. For assigned agent work, identify the source of truth and `May edit` paths, and read the relevant folder before changing it. Use the navigation map to trace generated and runtime consumers.
3. Check current primary Apple Developer documentation for any API, availability, design, privacy, or App Review claim that may have changed. Record the source and check date in the affected specification.
4. For product delivery, use `docs/process/SOLO-AI-OPERATING-SYSTEM.md` as the phase and evidence map.

## Architecture and invariants

The layers, generated-output boundary, and factory invariants are in `ARCHITECTURE.md`. Protect the invariants with the generator tests in `tests/generation/`. A change to `update`, `adopt`, `_blocked`, or the manifest in `tooling/generate/manifest.py` follows `.claude/skills/verify-builder-files/SKILL.md`.

## Working rules

Keep the foundation small. Do not add an app feature, dependency, entitlement, account system, backend, purchase flow, or platform target merely to populate the boilerplate. A new module needs a concrete use case and a documented reason to be reusable.

Give agent work a bounded goal, explicit write scope, relevant files, constraints, acceptance evidence, downstream consumers, and a stop condition. One agent owns each shared source during parallel work. Report actual changed files and checks, and hand off cross-lane changes by naming the affected contract. Keep the builder's product decisions distinct from generated suggestions. A concept prompt or checklist is not evidence of a finished icon, app build, device test, or release approval.
Apply the definitions of great, outstanding, exceptional, and timeless in `PRINCIPLES.md` to reviews. A subagent should read that file before proposing a design or implementation and report where the evidence falls short.

## Design and platform rules

- Use SwiftUI as the default for new Apple app interfaces when implementation begins. Use UIKit or AppKit where a specific capability or mature control warrants it.
- Share interaction meaning, state, data models, and simple views where useful. Give each selected platform its own navigation, window, focus, input, and settings behavior. Choose a single multiplatform app target only when code and settings overlap substantially; watchOS uses a separate target.
- Prefer system controls, semantic colors, text styles, SF Symbols, safe areas, and platform conventions. Put brand expression mainly in content, iconography, accent, motion, and copy. Do not hard-code system color values or use Liquid Glass as a general content background.
- Treat Liquid Glass and performance as design and release gates. Let supported system navigation and controls adopt glass; use custom glass sparingly for functional controls with OS fallbacks. Review contrast, reduced transparency, motion, and input across selected devices. Record a representative hardware matrix and measure launch, response, hitches, memory, and energy before claiming broad device support.
- Every identity recipe needs light and dark or other applicable appearances, increased-contrast handling, readable type, and a Reduce Motion alternative. Treat accessibility and localization as design inputs from the start.
- A design check is a floor with a reason, never a closed menu. Refuse only what breaks for a person, such as text that cannot be read, and say why with the number. Start from the experience the builder describes in `philosophy`; the app is one way to deliver it. Anything the factory does not build is recorded in a direction's `beyond` list and left to the builder. Do not add a check that limits what a product may look like or become.
- Do not promise support for unannounced hardware or APIs. Add a future platform through an availability review, platform profile, previews, and verification when it exists.
- Revisit selected platform profiles and capability availability for each major OS and SDK release; record compatibility decisions in `docs/compatibility/`.
- For an iPhone app, use `platforms/ios/ADAPTIVE-LAYOUT.md` to test ordinary and Duo layouts. Keep task state independent of presentation, derive layout from the current scene/container, and do not claim hinge or performance behavior without device evidence.

## Capability contract

A module is a README and a `contract.json` held to `core/contracts/module.schema.json`. Put a fact in the contract only with a source and a check date; leave a list empty rather than guess. After changing a contract, run `make example-plan` and read the diff in `examples/every-field/plan.json`.

Before implementing an optional module, document: the user's job; entry and exit points; states and recovery; supported platforms and minimum OS versions; APIs and entitlements; permission timing and denial behavior; data collected, stored, shared, exported, and deleted; privacy manifest implications; accessibility and localization; battery and background behavior; and the evidence needed to verify it.

For `active-activity/`, distinguish the iPhone or iPad Live Activity from a persistent widget. A paired Apple Watch can display the Live Activity in its Smart Stack; a Watch widget or complication is a separate WidgetKit experience. Design the Live Activity for a real event with a beginning and end, useful glanceable status, privacy-safe Lock Screen content, and a way to stop it. Do not use it for advertising or assume the system will display it continuously.

## Statechart

`core/statechart/app.json` names the phases of each part of an app that is in one phase at a time. Before a starter model gets phases, give it a region there: each phase says what the person sees and the action that moves them on. Map the region to a Swift file in the starter's `starter.json`. The model changes its phase only through the written `next`. Code that switches over the phases names every one and has no `default`, so a new phase fails the build until it has an answer.

## Product and payment decisions

The boilerplate must ask each future app to state why it should exist, what useful result it delivers, why someone would return, and what ongoing value would justify payment. Treat pricing and conversion benchmarks as hypotheses. Use a subscription only when the selected product supplies continuing value under the current App Review rules; keep one-time purchase possible.

## Review before a push to road-to-1.0

A push to `road-to-1.0` carries reviewed work: a model other than the maker read the diff and passed it. Commit the work, run `make review`, and read the findings in `.reviews/<commit>.md`. Fix each finding or say in the pull request why it stands, commit, and review again. Push only when `make push-check` passes. The reviewer command comes from `REVIEWER` or `git config workshop.reviewer`, and `docs/GUIDE.md` gives the two reviewer commands for this Mac and says which one has run. Never write a review file by hand, and never report a review that did not finish as a pass.

## Verification and release

- Run `make check` for [app coverage](docs/research/workshop-coverage.md). The saved Apple lists and the inventory are in `config/coverage/`. Each kind points to a product spec under `examples/kinds/`.

- Use Xcode previews for representative sizes, states, appearances, large text, and localizations. Validate platform behavior in Simulator and on physical hardware where the behavior depends on hardware or performance.
- Verify the selected app's privacy declarations, required-reason APIs, third-party SDK manifests, permissions, account deletion if accounts exist, purchase restoration if purchases exist, and App Review metadata before release.
- Measure launch responsiveness, interaction hitches, memory, battery use, and crashes for shipped apps. Compare the same journey on representative physical devices and OS versions; keep support and recovery paths clear.
- Report what was actually checked. If Xcode or a device is unavailable, say so and do not claim a build or device test passed.
- Update the smallest relevant specification or checklist when a documented decision changes. Keep generated projects free of boilerplate internals.
- The beginner journey in `config/process.json` owns stable phase and action IDs. Copy edits may change action text, but never reuse or reorder IDs to represent a different task; checklist migration depends on them. Generate a fresh preview and verify its resources after process changes.
- A starter under `templates/starters/` must build, test, and launch; run `make verify-xcode` after changing one and report it as skipped if Xcode is unavailable. A line that says NOT RUN AGAIN names the commit at which that check passed on the same inputs. It is not a run, so do not report it as one. Keep it to one task owner and its tests; product screens belong in the app, not the factory.
- CI budget rule: every repo and generated workflow sets `concurrency` (`cancel-in-progress: true`) and `timeout-minutes` on every job, skips draft PRs, and keeps `macos-*`/`windows-*` runners off automatic PR, branch push, and cron triggers (manual `workflow_dispatch` or `v*` release tags only; default macOS CI uses `make ci-test` without booting a Simulator). `tests/generation/test_workflow_security.py` reads the pinned actions and permissions; no test reads the rest, so read a workflow you change against this rule.
- CI runs `make verify` on Ubuntu. It also runs `make specs` on Ubuntu and `make verify-xcode` on manual dispatch with Xcode enabled or a push of a `v*` tag. When a change needs one of them, run `make ci-local XCODE=1` or `SPECS=1` and put its record in the pull request. The record names each step as passed, failed, or not run. Never write that a check passed when it was skipped, and never read a job that did not start as a pass. A `ci-local` record is the author's own run. Never post it as a passing check, and never make it a required check. After any edit to `.github/workflows/ci.yml`, read `tooling/ci_local.py` against it, because `make ci-local` runs the same steps.
- A generated file's content change reaches existing apps through `make update`. Do not rename or move a generated path without noting it in the change; the old path becomes a retired file.
- A rule in `config/capabilities/apple-rules.json` quotes one sentence from a current Apple page, with the page and the day it was read, and carries code it must report and code it must pass. Do not add a rule from memory or from a pattern with no Apple sentence behind it. After an Xcode update run `make apple-deprecations`, read the diff, and commit it.
- When adding a platform or capability, update `config/troubleshooting.json` with likely failures and first checks only when supported by a current primary Apple source; keep the generated guide specific to selected choices.
