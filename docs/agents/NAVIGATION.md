# Agent navigation: boilerplate factory

This map is for changing the **factory**. A generated app has a separate `docs/agents/NAVIGATION.md`. Start with [AGENTS.md](../../AGENTS.md) and [PRINCIPLES.md](../../PRINCIPLES.md); then read the smallest relevant lane below. The assigned outcome and file scope govern the work, not the size of a directory.

## Find the right file

| If the task is about… | Source of truth | Derived files or evidence to inspect |
| --- | --- | --- |
| What a builder reads first | `README.md`, then `docs/GUIDE.md` | no test runs the commands of both, so run them in a fresh folder after you change either |
| What a future app must decide | `docs/process/`, `config/process.json` | `tooling/process_guide.py`, generated `docs/BEGINNER-GUIDE.md` and `resources/process.json` |
| Meaning of an action or its states | `ux/interactions/`, `ux/patterns/` | generated `docs/ux/interactions/`, `docs/ux/patterns/`, `docs/ux/FLOWS.md`, platform profiles, relevant modules |
| How the app behaves: waits, saving, undo, permissions, haptics | `core/principles/app-behaviors.json`, then `make design-guide` | `core/principles/APP-BEHAVIORS.md`, generated `docs/ux/BEHAVIORS.md`, the starter file each rule names |
| A rule from Apple's guidance that code can break | `config/capabilities/apple-rules.json` with a `bad` and a `good` example, then `make design-guide` | `core/principles/APPLE-COVERAGE.md`, generated `docs/engineering/APPLE-RULES.md` and `resources/rules.json`, `tests/generation/test_apple_rules.py` |
| APIs the SDK deprecates without a warning | `tooling/apple_sdk.py`, then `make apple-deprecations` after an Xcode update | `config/capabilities/apple-deprecations.json`; `make verify-xcode` compares it with the installed SDK |
| Which Apple design pages anything reads | `tooling/apple_hig.py`, then `make hig-coverage` | `core/principles/hig-coverage.json`, `core/principles/APPLE-COVERAGE.md`; `make hig-coverage-check` names changed pages |
| Visual identity, type, motion, or icons | `design/identity/`, `design/type/`, `design/motion/`, `design/app-icon/`, `design/NATIVE-REVIEW.md` | generated `design/identity/RECIPE.md`, `docs/design/`, `design/icon-brief.json`, `Shared/Typography.swift`, `Shared/AppIcon.icon` |
| How a product's philosophy becomes its type, colors, and icon | `tooling/design.py`, `design/directions/README.md`, `philosophy` and `design` in `config/schema/product.schema.json` | `tooling/validate/product.py`, `tooling/generate/resolve.py` (`plan.type`, `plan.tokens`), `tooling/generate/starter.py` (accent, `Typography.swift`), `tooling/readiness.py` (`palette_problems`), generated `tools/design.py`, `docs/design/DESIGN-STEP.md`, `docs/design/DIRECTION.md`, `AppTests/DesignShots.swift`, `tests/generation/test_design.py`; web-workshop reads `plan.tokens` |
| Liquid Glass or device performance | `core/principles/GLASS-AND-PERFORMANCE.md` | generated `docs/quality/GLASS-AND-PERFORMANCE.md`, selected platform profiles, quality matrix, physical-device evidence |
| Secure and responsive implementation | `core/principles/SECURE-FAST-DEFAULTS.md` | generated `docs/engineering/SECURE-FAST-DEFAULTS.md`, app state and service boundaries, privacy plan, test matrix |
| Native platform behavior | `platforms/<platform>/README.md` | generated `platforms/<platform>/PROFILE.md`, selected module contracts, quality matrix |
| A new OS, SDK, or device class | `docs/compatibility/REVIEW.md`, relevant platform profile; `platforms/ios/ADAPTIVE-LAYOUT.md` for iPhone | generated compatibility review, iPhone Duo contract if iOS is selected, native review, test matrix, release checklist |
| An optional capability | `modules/<module>/README.md`, `modules/<module>/contract.json`, `config/catalog.json` | `tooling/generate/resolve.py`, generated `modules/<module>/CONTRACT.md`, `resources/plan.json`, `docs/quality/gates.json`, `config/troubleshooting.json` |
| A capability, entitlement, or privacy data type | `config/capabilities/` | module contracts that name it, generated `resources/plan.json` and `resources/rules.json`, `tooling/readiness.py` |
| The shape of a contract | `core/contracts/`, `tooling/validate/schema.py` | every contract of that kind, `tests/generation/test_contracts.py` |
| A selection field or validation rule | `config/catalog.json`, `config/schema/product.schema.json`, `tooling/validate/product.py` | `examples/`, `tests/generation/`, generated `product.json` and `.apple-scaffold.json`, web-workshop's vendored schema |
| Generated wording or file layout | `templates/generated-app/`, `tooling/generate/render.py` | fresh temporary generation, `tests/generation/test_scaffold.py` |
| What Xcode has to prove about a generated app | a check in `tests/xcode/`, its app in `tests/xcode/apps.py`, and the files it reads in its `@check` | `tooling/xcode_checks.py`, the parts in `.github/workflows/ci.yml` |
| Which checks stand in for CI on this machine | `tooling/ci_local.py`, `.github/workflows/ci.yml` | `make ci-local`, the records under `.ci-local/` |
| Whether a second model reviewed the work before a push | `tooling/review.py`, `docs/REVIEW-BRIEF.md`, `scripts/pre-push.sh` | `make review`, `make push-check`, the records under `.reviews/`, `tests/generation/test_review.py` |
| A likely failure | `config/troubleshooting.json`, `tooling/troubleshoot.py` | generated `docs/TROUBLESHOOTING.md`, selected platform/module source |

Find files with `rg --files <lane>`. Find consumers with `rg -n 'term' config tooling templates docs tests`. Search names and symbols before making a new file. Generated `dist/` previews are outputs. Fix shared rules at their source, then generate a fresh preview.

## Lanes and write scope

| Lane | Normal write scope | Read across to | Handoff trigger |
| --- | --- | --- | --- |
| Product and process | `docs/process/`, `config/process.json` | beginner guide generator, generated resources, release | A phase, promise, or acceptance gate changes. |
| Experience and identity | `ux/`, `design/` | platform profiles, generated design docs, quality | An interaction requires API support, state ownership, or a new asset contract. |
| Platform and capability | `platforms/`, `modules/`, capability entries in `config/` | privacy, troubleshooting, generation | Selection, entitlement, data lifecycle, or availability changes. |
| Generation | `tooling/`, `templates/`, schema and catalog | every output consumed by the changed generator | New output path, config field, or rendering behavior appears. |
| Quality | `tests/`, `examples/`, generated app evidence | owning source and generated artifact | A failure points to a design or factory defect. |
| Research, release, support | `docs/research/`, release and support guidance | product, capability, generated checklist | A current Apple rule changes a promise or implementation. |

The write scope is a default, not a substitute for the user's instruction. If an assigned task must cross lanes, name the shared contract and affected files in the handoff. Avoid simultaneous edits to a shared source file; split work at independent files or agree on one owner first. Do not silently change another lane's product decision to make a test pass.

## Follow the change to its consequences

1. **Locate the authority.** Read the source, relevant selected platform/module profile, and current tests. For Apple API or policy claims, check primary Apple documentation and record the check date.
2. **Draw the path.** Name the inputs, generated copies, runtime consumers, and user-visible behavior. For example, `config/process.json` → `tooling/process_guide.py` → generated guide and `resources/process.json`.
3. **Probe the next failure.** Consider missing/old data, interruption, permission denial, accessibility, localization, device size, appearance, OS availability, privacy, battery, and support burden where relevant. Pick credible cases; do not add speculative machinery.
4. **Change the narrowest source set.** Update a consuming contract or test when the behavior actually changes. Regenerate a snapshot only when it consumes the changed source.
5. **Verify at the right level.** Run `make verify` for factory contracts, generate into a fresh temporary directory for output changes, and run `make verify-xcode` for starter build or runtime changes. Report checks you could not run.
6. **Hand off clearly.** State changed files, decision and reason, observed evidence, credible remaining risk, and the exact next owner/action. Record the goal, write scope, constraints, and required evidence before assignment.

## Quick routes

- **New platform:** platform profile → catalog/schema/validator → generated navigation and profile → troubleshooting → tests → compatibility note.
- **New module:** concrete user job → module contract → catalog/validator → privacy/availability → troubleshooting → generation test. A catalog entry without a real module contract is incomplete.
- **New interaction:** action contract → state/recovery → platform input paths → accessibility → generated copy → focused test or preview.
- **New design asset:** brief → rough exploration → vector or production source → sizes/appearances → generated asset path → visual check.
- **Generator defect:** failing selection or output fixture → source/template fix → repeatable test → fresh generation. Do not patch only `dist/`.
