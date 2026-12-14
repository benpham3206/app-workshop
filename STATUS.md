# Status

## Current goal

One product spec feeds the app and its site. See `GOAL.md` and `ARCHITECTURE.md`.

## Working

- `product.json` (schema version 2) is the selection. A version 1 `project.json` migrates.
- Every module, platform, identity, and preset has a contract held to a schema. The catalog and the files on disk are checked against each other.
- A selection resolves to one plan. Generation, adoption, and conflict-safe updates read it. Editing `product.json` in a generated app and running `make update` reselects.
- A generated app's `make check` reads the plan and the rules as data: plan freshness, owed gates, entitlements, Info.plist keys, purpose strings, required-reason APIs, and the privacy manifest against the spec.
- The `apple` starter generates its own Xcode project: one app for iPhone, iPad, and Mac, a watch app, and a widget extension for the `widgets` and `active-activity` modules.
- A sensor is off twice: no code, key, or prompt until `product.json` names it with a reason, and a per-person switch that starts off.
- Apple's design principles and HIG foundations are data (`core/principles/apple-design.json`), checked against the files they name and rendered for the factory and for each generated app.
- `site.home` (`page` or `place`) joins `site.world` in the spec and the plan, so one file sets how far the site leans from function to form.
- The first task's phases are a statechart region (`core/statechart/app.json`). The workshop writes its Swift types and the states page from it and refuses a chart with a phase nobody can reach or leave.
- Every app ships with the parts an upload needs: an Icon Composer icon for every appearance (`make icon-preview` renders them), the export-compliance key, the system font in the identity's design, and crash reports that start off and stay on the device. The `notifications` module adds a daily reminder that asks for permission when the person turns it on.
- A generated app's `make release-check` lists what still stops an upload: the starter's icon, an `example.com` bundle id or link, and each open gate.
- The rules for an app people like are data (`core/principles/app-behaviors.json`): 20 rules in seven groups, each with the file that holds it, what checks it, and what is left for the product. Every app carries them as `docs/ux/BEHAVIORS.md`.
- The starter follows them: results are saved after every change and read back at launch, progress appears only after 300 ms, and one haptic marks a result. `make check` reports a string that asks "Are you sure" or shows an error code.
- Two more optional modules: `badges` (an award for a result, earned once and kept) and `mascot` (a character whose mood follows the task's phase, with a placeholder that `make release-check` lists until it is replaced).
- Apple's guidance is checked by `make check` in every app, and each finding names its rule: 12 rules from the Human Interface Guidelines and Apple's API documents (`config/capabilities/apple-rules.json`), and 80 APIs that the Xcode 27.2 SDK deprecates without a build warning (`config/capabilities/apple-deprecations.json`, written by `make apple-deprecations`). Each rule carries code it must report and code it must pass. `core/principles/APPLE-COVERAGE.md` lists all 166 Human Interface Guidelines pages with what reads each: 7 are checked by a rule, 17 are held by the starter or a review, and 134 are open.
- The look starts from a philosophy. `philosophy` in `product.json` says what it is like when the product works; a few directions written from it each choose a type design, an accent with a family of neutrals, and an icon idea, and quote the philosophy for each choice. `make design` in an app draws its first screen in every direction, in light, dark, Increase Contrast, and the largest text size, and `make design-choose` writes the pick into `product.json`. `make check` fails a pair of colors that does not read and prints its ratio. The checks are floors; a direction's `beyond` list records anything the factory does not build.
- The mascot module's placeholder is Dew, a drop of glass that answers taps, drags, throws, and typing, with 16 tests on its model. It has not been tried by hand on a device.
- `make verify` passes: 130 tests, 3 skipped (Xcode). `make verify-xcode` last passed on 129 of them (2026-12-13); the test added since reads the docs and needs no Xcode. `make specs` passes: one spec, two mutants.

## Evidence limits

Built and tested with Xcode 27.2 on 2026-12-12: every module and every sensor that compiles without visionOS, for iPhone Simulator and Mac. Run by hand on iPhone 17 (iOS 26.5), iPhone Duo closed, half open, and open (iOS 27.2), iPad Pro 11, Apple Watch SE 40mm, and Mac.

Not run: visionOS and tvOS (no starter target; the `surroundings` and `hands` sensor files have never compiled), a widget on a Home Screen, a Live Activity on a Lock Screen, any sensor on hardware, and a physical iPhone Duo. No starter file reads a sensor yet; each sensor file holds its availability check and its switch.

iPhone Duo: the app is built with the iOS 27 SDK and the system lays it out on both displays. It has not been submitted for the Made for iPhone Duo badge, and that needs Duo screenshots approved by Apple.

The contracts state what Apple documents as of each source's check date. The collected-data entries for third-party options (RevenueCat, Supabase, Firebase, Clerk, OneSignal) are starting points. Confirm each against the vendor's current privacy guidance before release; the notes in the plan say so.

The code checks in `make check` match text patterns. They catch a missing entitlement or key for code that is present. They do not prove a capability works, and a passing check does not approve a release.

Identities hold no color values. The colors come from the chosen direction's accent and neutrals, or from `tokens` written by hand in the spec, which win. The site reads all six; the app reads the accent.

The design board's screens are drawn in the iPhone Simulator, or the iPad Simulator when the app has no iPhone. A navigation title stays in the default font design, because the system bar does not read the app's. No direction has been chosen for a real product yet.

## Ownership

Engineering method comes from the external Principles skills. Sales, publishing research, and App Store templates belong to distribution. The site and its legal pages belong to web-workshop, which vendors this repository's product schema. The links are in `README.md`.

## Next smallest step

Adopt the first real app's `product.json` and generate its site from the same file with web-workshop. Then write the first sensor reader the product needs.
