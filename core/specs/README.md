# Specs

Each `.tla` file here is a model of one protocol, checked by TLC. Run them with `make specs`.

A spec earns its place when the order of events matters and a test cannot try every order. Each spec has mutants in `mutants/`: the same model with one rule broken. `make specs` fails unless every mutant fails a check, so a pass cannot be empty.

## FactoryUpdate

Checks that `scaffold.py update --apply` never writes over a builder's file and always recovers from a run that was cut short. The code is `tooling/generate/manifest.py`.

The model has two files, a builder who edits and deletes between runs, a factory whose output changes between runs, and a run that can stop before any write.

| Check | Meaning |
|---|---|
| `KeepsBuilderFiles` | A run never changes a file the builder edited and never removes a file. |
| `FactoryFilesAreKnown` | The manifest always knows a file the factory wrote, even after a cut. |
| `CleanIsCurrent` | After a full run, every file the builder has not touched holds the factory's output. |
| `CleanIsRecorded` | After a full run, the manifest is right about every file that matches the factory. |
| `SecondRunIsEmpty` | A second run straight after a full run has nothing to do. |
| `ManifestReadable` | Between runs the manifest can be read, so the next run can start. |
| `RunsEnd` | A run that is not cut ends. |

What the model found in the code as it was:

1. **A cut during the manifest write left half a manifest.** No later run could read it, and `adopt` refused because a manifest existed. The manifest and every file are now written to a temporary file and moved into place.
2. **A cut after a file was replaced, followed by a factory change, turned that file into a conflict for good.** The manifest still held the old hash, so the next run took the factory's own file for a builder edit. A run now logs what it is about to write under `pending` before it writes, and the next run trusts a file that matches the log.

`tests/generation/test_recovery.py` cuts the real code before every write and checks the same recovery. It also covers `adopt`, which the model does not.

What the model does not cover: `adopt` and `generate`, links and folders at a generated path (`test_builder_files.py` covers those), a change the builder makes while the tool runs, and the builder's `product.json`.

| Mutant | What it breaks | The check that catches it |
|---|---|---|
| `FactoryUpdate.no-log.cfg` | Whole-file writes, but no log. | `FactoryFilesAreKnown` |
| `FactoryUpdate.in-place.cfg` | Files and the manifest written in place, as before. | `ManifestReadable` |

## Tools

TLC needs Java and `tla2tools.jar` from the [tlaplus releases](https://github.com/tlaplus/tlaplus/releases). `check.sh` looks for the jar at `~/.cache/tla/jar/tla2tools.jar` and for Java at `~/.cache/tla/jre`, then on the path. Set `TLA_JAR` or `TLA_JAVA` to point elsewhere. The jar is not in this repository.
