# Status

## Current goal

One product spec feeds the app and its site. See `GOAL.md` and `ARCHITECTURE.md`.

## Working

- `product.json` (schema version 2) is the selection. A version 1 `project.json` migrates.
- Every module, platform, identity, and preset has a contract held to a schema. The catalog and the files on disk are checked against each other.
- A selection resolves to one plan. Generation, adoption, and conflict-safe updates read it. Editing `product.json` in a generated app and running `make update` reselects.
- A generated app's `make check` reads the plan and the rules as data: plan freshness, owed gates, entitlements, Info.plist keys, purpose strings, required-reason APIs, and the privacy manifest against the spec.
- `make verify` passes: 46 tests, 1 skipped (Simulator).

## Evidence limits

No Xcode run was made for this change. `make verify-xcode` was not run, so the iOS starter's build and tests are not re-proven on template version 0.8.0. The starter's files did not change.

The contracts state what Apple documents as of each source's check date. The collected-data entries for third-party options (RevenueCat, Supabase, Firebase, Clerk, OneSignal) are starting points. Confirm each against the vendor's current privacy guidance before release; the notes in the plan say so.

The code checks in `make check` match text patterns. They catch a missing entitlement or key for code that is present. They do not prove a capability works, and a passing check does not approve a release.

Identities hold no color values. `tokens` in the spec is the only source, and only the site reads it so far.

## Ownership

Engineering method comes from the external Principles skills. Sales, publishing research, and App Store templates belong to distribution. The site and its legal pages belong to web-workshop, which vendors this repository's product schema. The links are in `README.md`.

## Next smallest step

Run `make verify-xcode` on a host with Xcode. Then adopt the first real app's `product.json` and generate its site from the same file with web-workshop.
