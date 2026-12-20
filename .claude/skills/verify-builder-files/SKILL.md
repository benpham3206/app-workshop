---
name: verify-builder-files
description: Check that update and adopt never change, remove, or write around a builder's file. Use when a change touches update, adopt, _blocked, the manifest, product.json handling, or generated file paths in tooling/generate/manifest.py.
---

# Verify builder files

The promise: `update` and `adopt` never change, remove, or write around a file the builder owns.

The harm when it breaks: a builder loses work they wrote, or the factory writes files outside their project.

## What holds it

- `tests/generation/test_update_histories.py` makes random histories of one app (builder edits, deletes, factory changes, runs cut short, adopts), runs the real `update` and `adopt` on real folders, and after each step holds every check in `CHECKS` in `tests/generation/update_histories.py`. Seven are the checks of `core/specs/FactoryUpdate.tla`. Three are promises the model does not state: a dry run changes nothing, a run creates files only where the factory produces one and nothing outside the app, and a run that has to refuse writes nothing. `make verify` runs seeds 1 to 4, `make verify ALL=1` runs 1 to 50, and `make histories SEEDS=500` runs 500.
- `tests/generation/test_recovery.py` cuts `update` and `adopt` before every write and checks that the next run ends where an uncut run ends. It also changes files between the plan and the write.
- `tests/generation/test_scaffold.py` covers an unedited file that is replaced, an edited one that is kept, a link that leads out of the project, and an adopt that refuses and writes nothing.
- `make specs` model-checks `core/specs/FactoryUpdate.tla` and fails unless each of its mutants fails.

These are samples of the states a project can be in, not a proof.

## When to run it

Run `make verify` when your change touches one of these, and `make verify ALL=1` before you merge it:

| File | What it covers |
|---|---|
| `tooling/generate/manifest.py` | `update`, `adopt`, `_blocked`, `_hashes`, `_digest`, `_manifest`, `_write_manifest`, `_project_spec`, `_same_spec`, `KEEP_IF_PRESENT`, `MERGED`, `SPEC` |
| `templates/generated-app/` | a new generated path that `adopt` must keep or merge |
| `tests/generation/update_histories.py` | the checks themselves |

## Read a failure

A failure prints the shortest history found, one numbered step at a time, then the check it broke and what changed, and saves it under `dist/update-histories/`. Read it as steps: a builder edits a file, the factory changes its text, a run is cut before a write, and `update` runs again.

## Real bug or wrong check

1. Build the state by hand in a scratch folder. Run `python3 tooling/scaffold.py update --project <folder> --apply` or the `adopt` command.
2. If the file changes there too, the bug is in `tooling/generate/manifest.py`. Fix the code. Do not weaken the check.
3. If it does not, the history built the state wrong. Fix `World` in `update_histories.py`, and say why in the commit.

## When you change behavior on purpose

- A new shape a builder can leave on disk: add it to the histories in `update_histories.py`.
- A rule that must change: change it in `update_histories.py` and in `ARCHITECTURE.md` in the same commit. State the old rule and the new rule in the commit message.

## What it does not cover

- Two odd shapes on two different paths at the same time.
- A file that changes while `update` or `adopt` runs, apart from the one case in `test_recovery.py`.
- File permissions, hard links, and file systems that fold case.
- Windows. Links there are junctions, and the checks run on macOS and Linux only.
- `generate`. `test_scaffold.py` covers a little of it.
- A stop that skips cleanup, such as a power loss.
