---------------------------- MODULE CrashReports ----------------------------
(* Checks the promise that a person's yes and no keep about crash reports.

   The code is templates/starters/apple/App/CrashReports.swift. README.md here ties each
   step below to a function in it, and each check to the Swift test that holds it.

   One run of a store function is a row of steps, one per write, so a crash can fall between
   any two writes. `pc` is the step the running app is at. "idle" means the app is running and
   no store function is in progress. A check that reads a state reads only idle states, because
   a state in the middle of a function is allowed to be half done. *)
EXTENDS Naturals, FiniteSets

CONSTANTS
  Mode,         \* "starter" is the code as it is. Every other mode breaks one rule for a mutant.
  Reports,      \* Report names. A name stands for a start time and the kinds it holds.
  MaxYes,       \* How many times the person may say yes.
  MaxArrivals,  \* How many deliveries MetricKit may make.
  MaxDeletes,   \* How many times the person may delete one report.
  MaxCrashes,   \* How many times the app may be killed.
  MaxFaults     \* How many times the disk may refuse a removal, a write, or an exclusion.

VARIABLES
  \* What defaults and the disk hold. A crash keeps all of it.
  on,           \* The switch key.
  since,        \* The key that holds the time of the latest yes. 0 when absent.
  fPend,        \* The key that says the whole folder must be removed.
  rPend,        \* The key that lists the report files to remove.
  folder,       \* The folder exists.
  fmark,        \* The folder is marked as excluded from backups.
  files,        \* The report files in the folder.
  fm,           \* The report files marked as excluded from backups.
  \* What the running app holds. A crash empties it.
  up,           \* The process is running.
  pc,           \* The step the store is at.
  began,        \* consentBegan: the yes this process counts from. 0 when nil.
  deletedAt,    \* deletedAt: for each report, how many deletes had started when the latest began.
  inflight,     \* A delivery MetricKit made that no save has started on.
  cur,          \* The delivery or the report the running store function is working on.
  subscribed,   \* MXMetricManager has the subscriber, so deliveries can arrive.
  timer,        \* "off", "sleeping" until the retry fires, or "fired" and never cleared.
  \* What the person did and what left the device.
  shared,       \* The reports that left the device.
  tap,          \* The report the person tapped in this step. "none" when no tap.
  \* History the code does not keep. Only the checks read it.
  yes,          \* How many times the person has said yes.
  delC,         \* For each report, how many deletes have started.
  delDone,      \* For each report, how many deletes have been written down.
  owed,         \* Reports the person asked to remove, or that came back in a delivery they never allowed.
  \* Bounds.
  arrivals, deletes, crashes, faults

keys == <<on, since, fPend, rPend>>
disk == <<folder, fmark, files, fm>>
history == <<yes, delC, delDone, owed>>
bounds == <<arrivals, deletes, crashes, faults>>
vars == <<keys, disk, up, pc, began, deletedAt, inflight, cur, subscribed, timer, shared, tap, history, bounds>>

None == "none"
\* A delivery: which report, the yes it arrived under, how many deletes of it had started, and
\* the era its start time falls in. A start time is a wall-clock value, so it can be any era so
\* far, including one later than now, as when the clock was set back.
NoDelivery == [r |-> None, e |-> 0, dc |-> 0, s |-> 0]
NoCounts == [r \in Reports |-> 0]
Quiet == up /\ pc = "idle"

\* What Settings lists: nothing while the switch is off or the whole folder is waiting to go.
Visible == IF on /\ ~fPend THEN files \ rPend ELSE {}

Init ==
  /\ on = FALSE /\ since = 0 /\ fPend = FALSE /\ rPend = {}
  /\ folder = FALSE /\ fmark = FALSE /\ files = {} /\ fm = {}
  /\ up = FALSE /\ pc = "down" /\ began = 0 /\ deletedAt = NoCounts
  /\ inflight = NoDelivery /\ cur = NoDelivery
  /\ subscribed = FALSE /\ timer = "off"
  /\ shared = {} /\ tap = None
  /\ yes = 0 /\ delC = NoCounts /\ delDone = NoCounts /\ owed = {}
  /\ arrivals = 0 /\ deletes = 0 /\ crashes = 0 /\ faults = 0

(* The app starts and is killed. A crash keeps the defaults and the disk, and empties the rest. *)

Launch ==
  /\ ~up
  /\ up' = TRUE /\ pc' = "st1"
  /\ UNCHANGED <<keys, disk, began, deletedAt, inflight, cur, subscribed, timer, shared, history, bounds>>

Crash ==
  /\ up /\ crashes < MaxCrashes
  /\ up' = FALSE /\ pc' = "down" /\ began' = 0 /\ deletedAt' = NoCounts
  /\ inflight' = NoDelivery /\ cur' = NoDelivery
  /\ subscribed' = FALSE /\ timer' = "off"
  /\ crashes' = crashes + 1
  /\ UNCHANGED <<keys, disk, shared, history, arrivals, deletes, faults>>

(* CrashReportStore.start *)

Start ==
  /\ up /\ pc = "st1"
  /\ IF on
     THEN /\ began' = yes
          /\ fPend' = IF Mode = "start-deletes-all" THEN TRUE ELSE fPend
     ELSE /\ UNCHANGED began
          /\ fPend' = IF Mode = "start-skips-removal" THEN fPend ELSE TRUE
  /\ pc' = "rt1"
  /\ UNCHANGED <<on, since, rPend, disk, up, deletedAt, inflight, cur, subscribed, timer, shared, history, bounds>>

(* CrashReportStore.set(true). The person taps the switch on. *)

SetOn ==
  /\ Quiet /\ ~on /\ yes < MaxYes
  /\ pc' = "sy1"
  /\ UNCHANGED <<keys, disk, up, began, deletedAt, inflight, cur, subscribed, timer, shared, history, bounds>>

\* The code records the start time first and the switch second. "yes-switch-first" swaps them.
YesFirst ==
  /\ up /\ pc = "sy1"
  /\ IF Mode = "yes-switch-first"
     THEN /\ on' = TRUE
          /\ UNCHANGED <<since, began, yes>>
     ELSE /\ began' = yes + 1 /\ yes' = yes + 1 /\ since' = yes + 1
          /\ UNCHANGED on
  /\ pc' = "sy2"
  /\ UNCHANGED <<fPend, rPend, disk, up, deletedAt, inflight, cur, subscribed, timer, shared, delC, delDone, owed, bounds>>

YesSecond ==
  /\ up /\ pc = "sy2"
  /\ IF Mode = "yes-switch-first"
     THEN /\ began' = yes + 1 /\ yes' = yes + 1 /\ since' = yes + 1
          /\ UNCHANGED on
     ELSE /\ on' = TRUE
          /\ UNCHANGED <<since, began, yes>>
  /\ pc' = "rt1"
  /\ UNCHANGED <<fPend, rPend, disk, up, deletedAt, inflight, cur, subscribed, timer, shared, delC, delDone, owed, bounds>>

(* CrashReportStore.set(false). The person taps the switch off. *)

SetOff ==
  /\ Quiet /\ on
  /\ pc' = "so1"
  /\ UNCHANGED <<keys, disk, up, began, deletedAt, inflight, cur, subscribed, timer, shared, history, bounds>>

\* The code writes the switch first, then the key that asks for the removal, then clears the
\* start time. The switch is the point where the no counts, so every report on the disk is
\* owed a removal from that write. "off-flag-first" is the order the starter had: the removal
\* key, the start time, and the switch last.
OffFirst ==
  /\ up /\ pc = "so1"
  /\ began' = 0 /\ deletedAt' = NoCounts
  /\ IF Mode = "off-flag-first"
     THEN /\ fPend' = TRUE /\ UNCHANGED <<on, since, owed>>
     ELSE /\ on' = FALSE /\ owed' = owed \cup files /\ UNCHANGED <<fPend, since>>
  /\ pc' = "so2"
  /\ UNCHANGED <<rPend, disk, up, inflight, cur, subscribed, timer, shared, yes, delC, delDone, bounds>>

OffSecond ==
  /\ up /\ pc = "so2"
  /\ IF Mode = "off-flag-first"
     THEN /\ since' = 0 /\ UNCHANGED <<on, fPend>>
     ELSE /\ fPend' = TRUE /\ UNCHANGED <<on, since>>
  /\ pc' = "so3"
  /\ UNCHANGED <<rPend, disk, up, began, deletedAt, inflight, cur, subscribed, timer, shared, history, bounds>>

OffThird ==
  /\ up /\ pc = "so3"
  /\ IF Mode = "off-flag-first"
     THEN /\ on' = FALSE /\ owed' = owed \cup files /\ UNCHANGED <<since, fPend>>
     ELSE /\ since' = 0 /\ UNCHANGED <<on, fPend, owed>>
  /\ pc' = "rt1"
  /\ UNCHANGED <<rPend, disk, up, began, deletedAt, inflight, cur, subscribed, timer, shared, yes, delC, delDone, bounds>>

(* CrashReportStore.delete. The person deletes one report. *)

Delete(r) ==
  /\ Quiet /\ r \in Visible /\ deletes < MaxDeletes
  /\ cur' = [NoDelivery EXCEPT !.r = r]
  /\ deletes' = deletes + 1
  /\ pc' = "dl1"
  /\ UNCHANGED <<keys, disk, up, began, deletedAt, inflight, subscribed, timer, shared, history, arrivals, crashes, faults>>

DeleteFirst ==
  /\ up /\ pc = "dl1"
  /\ delC' = [delC EXCEPT ![cur.r] = @ + 1]
  /\ deletedAt' = [deletedAt EXCEPT ![cur.r] = delC[cur.r] + 1]
  /\ pc' = "dl2"
  /\ UNCHANGED <<keys, disk, up, began, inflight, cur, subscribed, timer, shared, yes, delDone, owed, bounds>>

DeleteSecond ==
  /\ up /\ pc = "dl2"
  /\ rPend' = rPend \cup {cur.r}
  /\ delDone' = [delDone EXCEPT ![cur.r] = delC[cur.r]]
  /\ owed' = owed \cup {cur.r}
  /\ cur' = NoDelivery /\ pc' = "rt1"
  /\ UNCHANGED <<on, since, fPend, disk, up, began, deletedAt, inflight, subscribed, timer, shared, yes, delC, bounds>>

(* CrashReportStore.retryDeletion. start, set and delete each end here. *)

\* The folder branch removes the folder, then clears both keys. The report branch removes each
\* listed file, then keeps the names of the files that would not go. A failure removes nothing.
\* "retry-clears-keys" clears the keys and leaves the files.
Retry ==
  /\ up /\ pc = "rt1"
  /\ IF fPend
     THEN \/ /\ folder' = FALSE /\ fmark' = FALSE
             /\ files' = IF Mode = "retry-clears-keys" THEN files ELSE {}
             /\ fm' = IF Mode = "retry-clears-keys" THEN fm ELSE {}
             /\ fPend' = FALSE /\ rPend' = {}
             /\ UNCHANGED faults
          \/ /\ folder /\ faults < MaxFaults /\ faults' = faults + 1
             /\ UNCHANGED <<fPend, rPend, disk>>
     ELSE IF Mode = "retry-skips-files"
     THEN UNCHANGED <<fPend, rPend, disk, faults>>
     ELSE \E failed \in SUBSET (rPend \cap files) :
            LET removed == rPend \ failed
            IN /\ failed # {} => faults < MaxFaults
               /\ faults' = IF failed = {} THEN faults ELSE faults + 1
               /\ files' = IF Mode = "retry-clears-keys" THEN files ELSE files \ removed
               /\ fm' = IF Mode = "retry-clears-keys" THEN fm ELSE fm \ removed
               /\ rPend' = failed
               /\ UNCHANGED <<folder, fmark, fPend>>
  /\ pc' = "rt2"
  /\ UNCHANGED <<on, since, up, began, deletedAt, inflight, cur, subscribed, timer, shared, history, arrivals, deletes, crashes>>

\* protectExistingReports: with the switch on and no removal pending, mark the folder and every
\* report in it. A failure goes to discardUnprotectedReports.
Protect ==
  /\ up /\ pc = "rt2"
  /\ IF on /\ ~fPend /\ folder /\ Mode # "no-protect-on-launch"
     THEN \/ /\ fmark' = TRUE /\ fm' = files /\ pc' = "snap"
             /\ UNCHANGED faults
          \/ /\ faults < MaxFaults /\ faults' = faults + 1
             /\ pc' = "dc1"
             /\ UNCHANGED <<fmark, fm>>
     ELSE /\ pc' = "snap"
          /\ UNCHANGED <<fmark, fm, faults>>
  /\ UNCHANGED <<keys, folder, files, up, began, deletedAt, inflight, cur, subscribed, timer, shared, history, arrivals, deletes, crashes>>

\* discardUnprotectedReports: remove the folder, and keep the removal key when that fails.
DiscardFirst ==
  /\ up /\ pc = "dc1"
  /\ \/ /\ folder' = FALSE /\ fmark' = FALSE /\ files' = {} /\ fm' = {}
        /\ pc' = "snap"
        /\ UNCHANGED faults
     \/ /\ faults < MaxFaults /\ faults' = faults + 1
        /\ pc' = "dc2"
        /\ UNCHANGED disk
  /\ UNCHANGED <<keys, up, began, deletedAt, inflight, cur, subscribed, timer, shared, history, arrivals, deletes, crashes>>

DiscardSecond ==
  /\ up /\ pc = "dc2"
  /\ fPend' = TRUE
  /\ pc' = "snap"
  /\ UNCHANGED <<on, since, rPend, disk, up, began, deletedAt, inflight, cur, subscribed, timer, shared, history, bounds>>

(* The snapshot, and CrashReports.apply on the main actor. *)

Snap ==
  /\ up /\ pc = "snap"
  /\ subscribed' = on
  /\ timer' = IF fPend \/ rPend # {} THEN (IF timer = "off" THEN "sleeping" ELSE timer) ELSE "off"
  /\ pc' = "idle"
  /\ UNCHANGED <<keys, disk, up, began, deletedAt, inflight, cur, shared, history, bounds>>

\* The retry task starts 30 seconds after a failure. It clears its own handle, so a second
\* failure arms a second task. "retry-never-rearmed" leaves the handle in place.
TimerFires ==
  /\ Quiet /\ timer = "sleeping"
  /\ timer' = IF Mode = "retry-never-rearmed" THEN "fired" ELSE "off"
  /\ pc' = "rt1"
  /\ UNCHANGED <<keys, disk, up, began, deletedAt, inflight, cur, subscribed, shared, history, bounds>>

\* The person taps Retry Deletion, which Settings shows while a deletion has failed.
PersonRetries ==
  /\ Quiet /\ (fPend \/ rPend # {})
  /\ pc' = "rt1"
  /\ UNCHANGED <<keys, disk, up, began, deletedAt, inflight, cur, subscribed, timer, shared, history, bounds>>

(* A delivery and CrashReportStore.save *)

Arrive ==
  /\ up /\ subscribed /\ inflight = NoDelivery /\ arrivals < MaxArrivals
  /\ \E r \in Reports, s \in 0..(yes + 1) :
       inflight' = [r |-> r, e |-> yes, dc |-> delC[r], s |-> s]
  /\ arrivals' = arrivals + 1
  /\ UNCHANGED <<keys, disk, up, pc, began, deletedAt, cur, subscribed, timer, shared, history, deletes, crashes, faults>>

SaveBegins ==
  /\ Quiet /\ inflight # NoDelivery
  /\ cur' = inflight /\ inflight' = NoDelivery /\ pc' = "sv1"
  /\ UNCHANGED <<keys, disk, up, began, deletedAt, subscribed, timer, shared, history, bounds>>

\* The delivery arrived under this process's yes or a later one, and its start time is not before
\* the yes on file.
ReceivedAfterYes(d) == began > 0 /\ (Mode = "no-receipt-check" \/ d.e >= began)
StartedAfterYes(d) == Mode = "no-start-check" \/ (since > 0 /\ d.s >= since)
NotDeleted(d) == Mode = "no-delete-cutoff" \/ ~(deletedAt[d.r] > 0 /\ d.dc < deletedAt[d.r])
ConsentStands == on /\ (Mode = "ignore-pending-folder" \/ ~fPend)

Admit(d) ==
  /\ ReceivedAfterYes(d) /\ ConsentStands /\ StartedAfterYes(d) /\ NotDeleted(d)
  /\ d.r \notin rPend

\* What the person allowed: the delivery arrived after the latest yes, its report started on or
\* after it, and no delete of that report had started before it arrived.
Allowed(d) == d.e = yes /\ d.s >= yes /\ d.dc >= delDone[d.r]

\* The checks, then createDirectory and excludeFromBackup on the folder.
SaveFolder ==
  /\ up /\ pc = "sv1"
  /\ IF ~Admit(cur)
     THEN /\ pc' = "snap" /\ cur' = NoDelivery
          /\ UNCHANGED <<disk, faults>>
     ELSE \/ /\ folder' = TRUE /\ fmark' = (Mode # "write-before-mark")
            /\ pc' = "sv2"
            /\ UNCHANGED <<cur, files, fm, faults>>
          \/ /\ faults < MaxFaults /\ faults' = faults + 1
             /\ folder' = TRUE /\ fmark' = FALSE
             /\ pc' = "dc1"
             /\ UNCHANGED <<cur, files, fm>>
  /\ UNCHANGED <<keys, up, began, deletedAt, inflight, subscribed, timer, shared, history, arrivals, deletes, crashes>>

\* Data.write(options: .atomic). The new file replaces any file of the same name and has no mark.
SaveFile ==
  /\ up /\ pc = "sv2"
  /\ \/ /\ files' = files \cup {cur.r} /\ fm' = fm \ {cur.r}
        /\ owed' = IF Allowed(cur) THEN owed \ {cur.r} ELSE owed \cup {cur.r}
        /\ pc' = "sv3"
        /\ shared' = IF Mode = "auto-share" THEN shared \cup {cur.r} ELSE shared
        /\ UNCHANGED <<cur, faults>>
     \/ /\ faults < MaxFaults /\ faults' = faults + 1
        /\ pc' = "snap" /\ cur' = NoDelivery
        /\ UNCHANGED <<files, fm, owed, shared>>
  /\ UNCHANGED <<keys, folder, fmark, up, began, deletedAt, inflight, subscribed, timer, yes, delC, delDone, arrivals, deletes, crashes>>

\* excludeFromBackup on the folder and the new file. A failure goes to
\* discardUnprotectedReports. "keep-unprotected" keeps the report and says only that it failed.
SaveMark ==
  /\ up /\ pc = "sv3"
  /\ \/ /\ fmark' = TRUE /\ fm' = fm \cup {cur.r}
        /\ pc' = "snap"
        /\ UNCHANGED faults
     \/ /\ faults < MaxFaults /\ faults' = faults + 1
        /\ pc' = IF Mode = "keep-unprotected" THEN "snap" ELSE "dc1"
        /\ UNCHANGED <<fmark, fm>>
  /\ cur' = NoDelivery
  /\ UNCHANGED <<keys, folder, files, up, began, deletedAt, inflight, subscribed, timer, shared, history, arrivals, deletes, crashes>>

(* The person taps Share on one report. *)

Tap(r) ==
  /\ up /\ r \in Visible
  /\ shared' = IF Mode = "tap-shares-all" THEN shared \cup Visible ELSE shared \cup {r}
  /\ tap' = r
  /\ UNCHANGED <<keys, disk, up, pc, began, deletedAt, inflight, cur, subscribed, timer, history, bounds>>

Steps ==
  \/ Start \/ YesFirst \/ YesSecond \/ OffFirst \/ OffSecond \/ OffThird
  \/ DeleteFirst \/ DeleteSecond \/ Retry \/ Protect \/ DiscardFirst \/ DiscardSecond \/ Snap
  \/ SaveFolder \/ SaveFile \/ SaveMark

\* A step that is not a tap.
Untapped(A) == A /\ tap' = None

Next ==
  \/ \E r \in Reports : Tap(r)
  \/ Untapped(Launch \/ Crash \/ Steps \/ SetOn \/ SetOff \/ TimerFires \/ PersonRetries \/ Arrive \/ SaveBegins
              \/ \E r \in Reports : Delete(r))

\* Fair delivery gives a step that stays enabled a chance to run. The person's taps, a delivery,
\* and a crash are never forced.
Spec ==
  /\ Init /\ [][Next]_vars
  /\ WF_vars(Untapped(Launch)) /\ WF_vars(Untapped(Steps)) /\ WF_vars(Untapped(TimerFires))

(* What must hold *)

\* After the person says no and the removal has run, no report is on the device.
NoReportAfterNo == (Quiet /\ ~on /\ ~fPend) => files = {}

\* A report is written only while the person's yes stands: the switch is on, this process saw
\* the yes, and no removal is pending.
NothingIsWrittenAfterNo ==
  [][(pc = "sv2" /\ pc' = "sv3") => (on /\ ~fPend /\ began > 0)]_vars

\* A report is written only if it was received after the latest yes and started on or after it.
LateReportsAreNotKept ==
  [][(pc = "sv2" /\ pc' = "sv3") => (cur.e = yes /\ cur.s >= yes)]_vars

\* A copy of a deleted report that arrived before the delete is not written.
DeletedReportsStayGone ==
  [][(pc = "sv2" /\ pc' = "sv3") => cur.dc >= delDone[cur.r]]_vars

\* A report the person asked to remove, or one that came back without their yes, is gone
\* or has a removal waiting in the keys, so a relaunch carries it out.
RemovedStaysRemoved ==
  Quiet => \A r \in owed \cap files : fPend \/ r \in rPend

\* A report leaves the device only when the person taps it, and only that one.
ShareNeedsATap ==
  [][shared' # shared => (tap' # None /\ tap' \in Visible /\ shared' = shared \cup {tap'})]_vars

\* With no removal pending, every report is in a marked folder and is marked itself.
ProtectedOrRemoved ==
  (Quiet /\ ~fPend /\ files # {}) => (folder /\ fmark /\ files \subseteq fm)

\* The first byte of a report goes into a folder that is already marked.
WriteNeedsAMarkedFolder ==
  [][(pc = "sv2" /\ pc' = "sv3") => (folder /\ fmark)]_vars

\* A yes that is on can keep a report: the start time is recorded and this process counts from it.
YesStaysLive == (Quiet /\ on) => (since > 0 /\ began > 0)

\* A report the person wants leaves the disk, or stops counting as wanted, only in a step that
\* carries out a no, a delete, or a discard.
Wanted(r) == r \in files /\ on /\ ~fPend /\ r \notin rPend
WantedReportsSurvive ==
  [][\A r \in Reports :
       (Wanted(r) /\ ~Wanted(r)') => pc \in {"so1", "so2", "so3", "dl1", "dl2", "dc1", "dc2"}]_vars

\* A removal that failed is tried again, for the folder and for each deleted report.
RemovalsAreRetried ==
  /\ fPend ~> ~fPend
  /\ \A r \in Reports : (r \in rPend) ~> (r \notin rPend)
=============================================================================
