# Saved update histories

Each `.json` file here is one history of one app: a start, then steps. The code in `tooling/generate/manifest.py` keeps every check over each one. Each also breaks one check when the fault it names is planted in a copy of that file, so it shows that the check can fail. `tests/generation/test_update_histories.py` replays both ways. `make histories` writes these files again, so do not edit them by hand.

A history holds data only, so another implementation of `update` can replay it.

## Fields

| Field | What it holds |
| --- | --- |
| `format`, `version` | `factory-update-history`, 1 |
| `seed` | The seed of the Python generator that the history was reduced from |
| `fault` | The planted fault in `tests/generation/update_histories.py`. Another implementation ignores it. |
| `check` | The check that the fault breaks |
| `start` | `app`, `product`, and for an existing app, `files` |
| `steps` | The steps, in order |

`product` is a whole `product.json` object. With `"app": "generated"`, the factory generates the app from it and records it. With `"app": "existing"`, the folder holds only `files`, a map from path to text, and `adopt` uses `product` as its selection.

## Steps

| `step` | Other fields | What the replayer does |
| --- | --- | --- |
| `builder_edits`, `builder_adds` | `path`, `text` | Writes `text` to `path` as UTF-8. |
| `builder_deletes` | `path` | Removes the file if it is there. |
| `builder_takes_factory_text` | `path` | Writes what the factory produces for `path` now. Does nothing when it produces nothing there. |
| `builder_edits_product` | `product` | Writes it to `product.json` as JSON with a two-space indent, non-ASCII characters unescaped, and a final newline. |
| `factory_changes` | `path`, `version` | From now on the factory produces the UTF-8 bytes of `<path> at factory version <version>` and a newline for `path`. A `version` of `null` means it produces nothing there. |
| `update` | `apply`, `cut` if the run is stopped | Runs `update`, as a dry run when `apply` is false. |
| `adopt` | `cut` if the run is stopped | Runs `adopt`. |

## A cut run

`cut` holds `write` and `moment`. `write` counts the files the run opens for writing inside the app, from 1. A write through a temporary file counts once. `before` stops the run as that write starts. `during` first leaves the file that was opened holding the bytes `{ half`, then stops. The run stops as it does on an exception, so its cleanup handlers run. A number past the last write cuts nothing.

A write number lands on the same file only when the writes come in this order.

- `update --apply` writes the manifest with its log, then each new file, then each changed file, then the manifest. When no file needs writing, it writes the manifest once. Files go in path order, compared folder by folder.
- `adopt` writes `AGENTS.md` first when the app has one without the factory's section, then the manifest with its log, then each new file, then the manifest. Files go in the order of their whole path as text.

## What a JavaScript replayer needs

1. A factory whose output it controls, producing the paths that the history names. A factory that writes a different set of files cuts at a different file. The history is still legal and every check still applies, but it may not reach the same failure.
2. A way to stop its own `update` and `adopt` at a numbered write.
3. Who owns each path. A builder step makes it the builder's, and a run that writes it makes it the factory's. A builder's file goes back to the factory when it holds exactly what the factory produces and the manifest records or logs that hash, except `product.json` and the files `adopt` kept or merged.
4. The checks in `CHECKS` in `tests/generation/update_histories.py`, under the same names, run after every step. The record and the log that they read are `files` and `pending` in the manifest, each a SHA-256 hex digest per path.
