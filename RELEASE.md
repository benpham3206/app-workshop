# Release definition: app-workshop 0.1

App-workshop 0.1 turns one `product.json` into an Apple app that builds, passes its tests, and can take later workshop changes. This file says what has to be true before the repository gets the tag `v0.1.0`.

Items marked "Decision" belong to the owner. An agent does not make them.

## In 0.1

- `product.json` is the selection. It resolves to one plan, and generation, adoption, and updates read that plan.
- The `apple` starter makes one app for iPhone, iPad, and Mac, a watch app, and a widget extension.
- A generated app's `make check` reads the plan and the rules. It checks entitlements, Info.plist keys, purpose strings, the privacy manifest, and the copy rules.
- `update` and `adopt` can be interrupted and run again.
- The first task's phases come from `core/statechart/app.json`.
- A sensor is off until `product.json` names it with a reason, and each person has a switch that starts off.

## Not in 0.1

Sign-in, purchases, onboarding, the AI service, messaging, sensor readers, the behaviors file, design tokens beyond the accent color, visionOS, tvOS, and Gaussian splatting. They come after 0.1.

## Checks that must pass

| Check | How | Today |
| --- | --- | --- |
| Factory tests | `make verify` | Passes with 70 tests |
| Update model | `make specs` | Passes. CI does not run it |
| Generated app builds and passes its tests on iPhone Simulator and Mac | `make verify-xcode` | Passes on Xcode 27.2 by hand. CI skips it |
| The same on CI's Xcode | `make verify-xcode` on Xcode 26.6 | Not run |
| Watch app builds from the current starter | Xcode | Not run since the statechart change |
| Generated app runs on a real iPhone | By hand | Last run on 2026-12-12, before the statechart change |
| A widget on a Home Screen | By hand | Not run |
| A Live Activity on a Lock Screen | By hand | Not run |
| One real product generated from its own `product.json` | `make generate` | Not done. Aperture came from the retired `ios` starter |
| An app from an earlier `apple` starter takes this version | `make update` | Not run on a real app |

## Decisions

- Decision: the version number. `TEMPLATE_VERSION` already reads 0.9.0, so the tag `v0.1.0` would disagree with it. Either set `TEMPLATE_VERSION` to 0.1.0 or name this release 0.9.
- Decision: whether CI must run `make verify-xcode` before 0.1. It needs a macOS runner.
- Decision: which product is the first one generated.
