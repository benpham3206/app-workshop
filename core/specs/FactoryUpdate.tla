---------------------------- MODULE FactoryUpdate ----------------------------
(* Checks that `scaffold.py update --apply` never writes over a builder's file
   and always recovers from a run that was cut short.

   The code is tooling/generate/manifest.py. A file's content stands for its
   hash: "v1", "v2" and "v3" are factory outputs, "edit" is the builder's
   text, "torn" is a half-written file and "absent" is no file. *)
EXTENDS Naturals, FiniteSets

CONSTANTS
  Files,      \* The generated paths.
  Mode,       \* "logged" is the code. "atomic" and "plain" are how it used to be.
  MaxCuts,    \* How many runs may be cut short.
  MaxEdits,   \* How many times the builder may edit or delete a file.
  MaxChanges  \* How many times the factory's output may change.

VARIABLES
  content,    \* What is on disk for each file.
  recorded,   \* The hash the manifest holds for each file.
  pending,    \* The hash the manifest says a run is about to write. "none" when idle.
  manifest,   \* "ok" or "torn".
  fresh,      \* What the factory produces for each file now. "none" when it produces nothing.
  owner,      \* Who last wrote each file: "factory" or "builder".
  pc,         \* "idle", "copying" or "closing".
  todo,       \* Files this run still has to copy.
  half,       \* The file being copied, in "plain" mode. "none" otherwise.
  next,       \* The hashes this run will record when it ends.
  clean,      \* TRUE when the last run ended and nothing has happened since.
  cuts, edits, changes

vars == <<content, recorded, pending, manifest, fresh, owner, pc, todo, half, next,
          clean, cuts, edits, changes>>

Versions == {"v1", "v2", "v3"}
None == [f \in Files |-> "none"]

\* The hash the factory is known to have written. A file that an earlier, cut-short run
\* replaced matches the log and not the record.
Known(f) == IF Mode = "logged" /\ content[f] = pending[f] THEN pending[f] ELSE recorded[f]

\* The rule in `update`, for one file. The builder's product.json is not modelled.
Class(f) ==
  CASE fresh[f] = "none" -> "retired"
    [] content[f] = "absent" -> "add"
    [] content[f] = fresh[f] -> "same"
    [] content[f] = Known(f) -> "update"
    [] OTHER -> "conflict"

Init ==
  /\ fresh = [f \in Files |-> "v1"]
  /\ content = fresh
  /\ recorded = fresh
  /\ pending = None
  /\ manifest = "ok"
  /\ owner = [f \in Files |-> "factory"]
  /\ pc = "idle"
  /\ todo = {}
  /\ half = "none"
  /\ next = fresh
  /\ clean = TRUE
  /\ cuts = 0 /\ edits = 0 /\ changes = 0

(* The builder and the factory act only between runs. *)

BuilderEdits(f) ==
  /\ pc = "idle" /\ edits < MaxEdits /\ content[f] # "absent"
  /\ content' = [content EXCEPT ![f] = "edit"]
  /\ owner' = [owner EXCEPT ![f] = "builder"]
  /\ edits' = edits + 1 /\ clean' = FALSE
  /\ UNCHANGED <<recorded, pending, manifest, fresh, pc, todo, half, next, cuts, changes>>

BuilderDeletes(f) ==
  /\ pc = "idle" /\ edits < MaxEdits /\ content[f] # "absent"
  /\ content' = [content EXCEPT ![f] = "absent"]
  /\ owner' = [owner EXCEPT ![f] = "builder"]
  /\ edits' = edits + 1 /\ clean' = FALSE
  /\ UNCHANGED <<recorded, pending, manifest, fresh, pc, todo, half, next, cuts, changes>>

FactoryChanges(f) ==
  /\ pc = "idle" /\ changes < MaxChanges
  /\ \E v \in (Versions \cup {"none"}) \ {fresh[f]} : fresh' = [fresh EXCEPT ![f] = v]
  /\ changes' = changes + 1 /\ clean' = FALSE
  /\ UNCHANGED <<content, recorded, pending, manifest, owner, pc, todo, half, next, cuts, edits>>

(* One run of update --apply *)

Start ==
  /\ pc = "idle" /\ manifest = "ok"
  /\ LET work == {f \in Files : Class(f) \in {"add", "update"}}
     IN /\ todo' = work
        /\ next' = [f \in Files |->
                      IF Class(f) \in {"add", "update", "same"} THEN fresh[f] ELSE Known(f)]
        \* The log: before it writes any file, the run records every file that already
        \* matches the factory and names every file it is about to write.
        /\ pending' = IF Mode = "logged" THEN [f \in Files |-> IF f \in work THEN fresh[f] ELSE "none"]
                      ELSE pending
        /\ recorded' = IF Mode = "logged"
                       THEN [f \in Files |-> IF Class(f) = "same" THEN fresh[f] ELSE Known(f)]
                       ELSE recorded
  /\ pc' = "copying" /\ clean' = FALSE
  /\ UNCHANGED <<content, manifest, fresh, owner, half, cuts, edits, changes>>

\* "plain" copies in place, so a cut can leave half a file.
CopyBegins(f) ==
  /\ pc = "copying" /\ Mode = "plain" /\ half = "none" /\ f \in todo
  /\ content' = [content EXCEPT ![f] = "torn"]
  /\ owner' = [owner EXCEPT ![f] = "factory"]
  /\ half' = f
  /\ UNCHANGED <<recorded, pending, manifest, fresh, pc, todo, next, clean, cuts, edits, changes>>

Copy(f) ==
  /\ pc = "copying" /\ f \in todo
  /\ IF Mode = "plain" THEN half = f ELSE half = "none"
  /\ content' = [content EXCEPT ![f] = fresh[f]]
  /\ owner' = [owner EXCEPT ![f] = "factory"]
  /\ todo' = todo \ {f}
  /\ half' = "none"
  /\ UNCHANGED <<recorded, pending, manifest, fresh, pc, next, clean, cuts, edits, changes>>

\* "plain" writes the manifest in place, so a cut can leave half a manifest.
ManifestBegins ==
  /\ pc = "copying" /\ todo = {} /\ Mode = "plain"
  /\ manifest' = "torn"
  /\ pc' = "closing"
  /\ UNCHANGED <<content, recorded, pending, fresh, owner, todo, half, next, clean, cuts, edits, changes>>

Finish ==
  /\ IF Mode = "plain" THEN pc = "closing" ELSE pc = "copying" /\ todo = {}
  /\ recorded' = next
  /\ pending' = None
  /\ manifest' = "ok"
  /\ pc' = "idle" /\ clean' = TRUE
  /\ UNCHANGED <<content, fresh, owner, todo, half, next, cuts, edits, changes>>

\* The run stops where it is: a crash, a full disk, or Control-C.
Cut ==
  /\ pc # "idle" /\ cuts < MaxCuts
  /\ pc' = "idle" /\ todo' = {} /\ half' = "none"
  /\ cuts' = cuts + 1
  /\ UNCHANGED <<content, recorded, pending, manifest, fresh, owner, next, clean, edits, changes>>

Run == Start \/ ManifestBegins \/ Finish \/ \E f \in Files : CopyBegins(f) \/ Copy(f)

Next ==
  \/ Run \/ Cut
  \/ \E f \in Files : BuilderEdits(f) \/ BuilderDeletes(f) \/ FactoryChanges(f)

Spec == Init /\ [][Next]_vars /\ WF_vars(Run)

(* What must hold *)

\* A run never changes a file the builder edited, and never removes a file.
KeepsBuilderFiles ==
  [][Run \/ Cut =>
       \A f \in Files :
         /\ content[f] = "edit" => content'[f] = "edit"
         /\ content[f] # "absent" => content'[f] # "absent"]_vars

\* The manifest always knows a file the factory wrote, even after a run is cut short.
\* This is what lets the next run replace it.
FactoryFilesAreKnown ==
  \A f \in Files :
    owner[f] = "factory" /\ content[f] # "absent" => content[f] \in {recorded[f], pending[f]}

\* After a full run, every file the builder has not touched holds the factory's output.
CleanIsCurrent ==
  clean => \A f \in Files : owner[f] = "factory" /\ fresh[f] # "none" => content[f] = fresh[f]

\* After a full run, the manifest tells the truth about every file that matches the factory.
CleanIsRecorded ==
  clean => \A f \in Files : fresh[f] # "none" /\ content[f] = fresh[f] => recorded[f] = fresh[f]

\* A second run straight after a full run has nothing to do.
SecondRunIsEmpty == clean => \A f \in Files : Class(f) \notin {"add", "update"}

\* Between runs the manifest can be read, so the next run can start.
ManifestReadable == pc = "idle" => manifest = "ok"

\* A run that is not cut short ends.
RunsEnd == (pc # "idle") ~> (pc = "idle")
=============================================================================
