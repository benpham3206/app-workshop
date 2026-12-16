# Goal

## Objective

Give an Apple app builder a native, product-neutral scaffold, a runnable iOS starter, and verifiable build and release requirements, all resolved from one product spec that the product's site also reads.

## Purpose

This section says why the workshop exists, in the owner's words of 2026-12-14, so no one has to ask again.

- Port Apple's design guidance and Apple's documentation into boilerplate and into checks a machine runs. A builder then sees whether an app holds up before App Review and before release.
- An app made here should feel more native to Apple's platforms than an app from any other boilerplate.
- Expression and function are the end goal. The checks are floors. A builder's own idea, world, and experience go on top of them, and no check may close that off.

## Success conditions

- A selection generates a scaffold that passes its own `make check`. Evidence: `make verify`.
- A selection resolves to one plan, and a generated app's `make check` fails when its code, entitlements, Info.plist, or privacy manifest disagree with it. Evidence: `tests/generation/test_contracts.py` in `make verify`.
- The iOS starter builds, tests, and launches in Simulator. Evidence: `make verify-xcode`.
- An existing app receives factory changes without losing the builder's edits. Evidence: generation, adoption, and update checks in `make verify`.
- Repository structure, unresolved template tokens, and tracked secret files are checked by locally owned scripts. Evidence: `make verify`.

## Constraints

Native Apple frameworks first. No backend, account, purchase, or dependency until a selected product needs it. The invariants in `ARCHITECTURE.md` hold.

## Non-goals

Choosing a product, price, or audience for the builder. Selling, store publishing, hosted legal pages, and general engineering method. External homes are linked in `docs/GUIDE.md`.

### Proposed non-goals

Draft. The owner decides.

This list tells a builder what the workshop may never do, once the owner accepts an item. Until then each item is a proposal.

- Android, or any platform Apple does not make. App Workshop generates native Apple apps. A backend the builder chooses may still serve an Android app of their own, the case `modules/sync/README.md` names for Supabase.
- Remote feature flags. The `modules` list in `product.json` decides what an app contains when it is generated, and App Store Connect's phased release covers a staged rollout. `docs/research/apple-guideline-audit.md` links Apple's page on phased release.
- A server that the workshop itself runs. The workshop runs on the builder's machine and in the builder's CI. A backend that an app selects through a module is the builder's to host.
- Support for hardware or APIs Apple has not announced. `AGENTS.md` already forbids promising it.

These are undecided, so they are not non-goals:

- Whether the boilerplate holds a hosted AI service is undecided. The owner said on 2026-12-14 that it probably will, so it is not a non-goal.
- Where synced data lives is undecided past the first choice. The owner chose CloudKit for now on 2026-12-14, and how sync reaches a browser is decided when sync is next.

Accounts, sync, and payments are not on this list. They are on the road to 1.0.
