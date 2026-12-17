# {{PROJECT_NAME}}

This is an Apple app scaffold. `product.json` is its selection: identity, platforms, optional modules, and options. `docs/engineering/RESOLVED-PLAN.md` says what that selection needs. To change the selection, edit `product.json` and run the factory's `make update`.

## First hour

1. Write `docs/product/BRIEF.md`: who, what job, and the first useful result. One paragraph is enough.
2. Draw the first flow in `docs/ux/FLOWS.md`: launch to result, plus one failure path.
3. Run it. With the iOS starter, `make run` builds and launches the app in Simulator and `make test` runs its state tests. Without a starter, create one app target in Xcode and launch it before planning further.
4. Give the app its own repository. Run `git init` in this folder unless the folder is already the top of a repository. A folder inside another repository still needs it: the factory ignores its own `dist/`, so Git stages nothing from an app there until the app has a repository of its own. Review the source, then run `git add -- .` to stage it for the tracked secret scan.
5. Run `make check`. Look for `Tracked secret scan: clean` or `Tracked secret scan: findings` to confirm the scan ran. `Tracked secret scan: not run` gives the reason it was skipped. The check also lists the gates in `docs/quality/gates.json`. Keep a gate `open` until you can mark it `done` with evidence files.

Everything below is reference. Open it when a gate asks for it, not before.

## Reference

1. Read `docs/BEGINNER-GUIDE.md` for the step-by-step path. Complete `docs/product/BRIEF.md` with the user's job and first useful result. Use `docs/START-TO-SHIP.md` and `docs/OPERATING-SYSTEM.md` as the delivery maps.
2. Choose the look from what the product should feel like: `docs/design/DESIGN-STEP.md` takes a `philosophy` in `product.json` to a few directions, shows each on the app's first screen with `make design`, and records your pick in `docs/design/DIRECTION.md`. Then review `docs/design/IDENTITY.md` and the selected identity recipe.
3. Map the main journey in `docs/ux/FLOWS.md`.
4. Define each important action with `docs/ux/interactions/ACTION-CONTRACT.md`. Read the button, menu, and input guides before styling controls.
   Use `docs/ux/patterns/` for first launch, permissions, settings, and help decisions when they apply.
5. Read the first task's chart in `docs/ux/STATES.md` and fill a row for each state your own journeys reach; then choose semantic tokens and components in `docs/design/` and review `APP-ICON.md`.
6. Confirm selected platform profiles and module contracts. Use `docs/TROUBLESHOOTING.md` for likely failures.
7. When a product is chosen, fill `docs/engineering/PROJECT-SETUP.md` before creating the Xcode project. Track work in `docs/operations/WORKBOARD.md`, evidence in `docs/quality/TEST-MATRIX.md`, and later automation in `docs/quality/AUTOMATION.md`.
8. Treat `docs/quality/GLASS-AND-PERFORMANCE.md` as a design and release gate: use native glass for controls and navigation where supported, and measure the real journey across representative devices.
9. Use `docs/design/NATIVE-REVIEW.md` to inspect the runnable experience and record evidence for each supported platform.
10. Revisit `docs/compatibility/REVIEW.md` for each OS, SDK, or device change that could affect the app.

Run `make check` in this project to verify its generated structure and list its gates. A chosen design direction fills `design/icon-brief.json`; without one, fill it yourself once the product promise and motifs are real. Then run `make icon-plan` here. These tools are included in the generated project. `make check` does not verify an app build or approve release.

For findings a script can act on, run `make check JSON=1` or `make release-check JSON=1`: standard output holds one JSON document, and lint still reports on standard error.

Read `AGENTS.md` and `docs/agents/NAVIGATION.md` before changing this project. Give each assigned agent a clear goal, file scope, constraints, and evidence target.
