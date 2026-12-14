-------------------------------- MODULE Sync --------------------------------
EXTENDS Naturals, FiniteSets

\* Mode "sync" is the design. Every other mode breaks one rule for a mutant in mutants/.
CONSTANTS Mode, MaxEdits

VARIABLES saved, disk, cloud, stopped, cuts

vars == <<saved, disk, cloud, stopped, cuts>>

Devices == {1, 2}
RestoreDevice == 2
RestoredWriter == 3
MaxCuts == 1
Root == 1
NoRevision == 0
\* heldClock records the greatest counter the writer held when it saved. Only
\* ClocksCoverSeenRevisions reads it. A device does not store it.
RootRevision == [parent |-> NoRevision, counter |-> 0, writer |-> 0, heldClock |-> 0]
RevisionIds == DOMAIN saved
EditIds == RevisionIds \ {Root}

FreshDisk(writer) ==
  [writer |-> writer, revisions |-> {Root}, complete |-> {Root}, head |-> Root,
   deleteKnown |-> FALSE, deleted |-> FALSE, pendingDelete |-> FALSE,
   pendingRevisions |-> {}, pendingHeads |-> {}]

Init ==
  /\ saved = [r \in {Root} |-> RootRevision]
  /\ disk = [d \in Devices |-> FreshDisk(d)]
  /\ cloud = [revisions |-> {Root}, head |-> Root, deleted |-> FALSE]
  /\ stopped = {}
  /\ cuts = 0

Parent(r) == saved[r].parent
Counter(r) == saved[r].counter
Writer(r) == saved[r].writer

Before(left, right) ==
  \/ Counter(left) < Counter(right)
  \/ /\ Counter(left) = Counter(right)
     /\ \/ Writer(left) < Writer(right)
        \/ Writer(left) = Writer(right) /\ left < right

Greater(left, right) ==
  IF left = NoRevision THEN right
  ELSE IF Before(left, right) THEN right ELSE left

Greatest(ids) == CHOOSE r \in ids : \A other \in ids : ~Before(r, other)

GreatestCounter(ids) == CHOOSE c \in {Counter(r) : r \in ids} : \A r \in ids : Counter(r) <= c

WriterEditCount(d) == Cardinality({r \in disk[d].revisions : Writer(r) = disk[d].writer})

ParentHeld(d) == {r \in disk[d].revisions : r = Root \/ Parent(r) \in disk[d].revisions}

NextCounter(d) ==
  CASE Mode = "writer-count" -> WriterEditCount(d) + 1
    [] Mode = "complete-clock" -> Counter(Greatest(disk[d].complete)) + 1
    [] Mode = "orphan-clock" -> Counter(Greatest(ParentHeld(d))) + 1
    [] Mode = "others-clock" ->
         Counter(Greatest({r \in disk[d].revisions : Writer(r) # disk[d].writer})) + 1
    [] OTHER -> Counter(Greatest(disk[d].revisions)) + 1

NewRevisionId(d) ==
  IF Mode = "shared-ids"
  THEN MaxEdits + WriterEditCount(d) + 1
  ELSE disk[d].writer * MaxEdits + WriterEditCount(d) + 1

Online(d) == d \notin stopped

HasPending(d) ==
  \/ disk[d].pendingRevisions # {}
  \/ disk[d].pendingHeads # {}
  \/ disk[d].pendingDelete

Save(d) ==
  /\ Online(d)
  /\ Cardinality(EditIds) < MaxEdits
  /\ disk[d].head # NoRevision
  /\ LET r == NewRevisionId(d)
         revision == [parent |-> disk[d].head, counter |-> NextCounter(d),
                      writer |-> disk[d].writer,
                      heldClock |-> GreatestCounter(disk[d].revisions)]
     IN /\ saved' = [id \in RevisionIds \cup {r} |-> IF id = r THEN revision ELSE saved[id]]
        /\ disk' = [disk EXCEPT ![d].revisions = @ \cup {r},
                                ![d].complete = @ \cup {r},
                                ![d].head = r,
                                ![d].pendingRevisions = @ \cup {r},
                                ![d].pendingHeads = @ \cup {r}]
  /\ UNCHANGED <<cloud, stopped, cuts>>

Delete(d) ==
  /\ Online(d)
  /\ disk[d].head # NoRevision
  /\ disk' = [disk EXCEPT ![d].deleteKnown = TRUE, ![d].deleted = TRUE,
                          ![d].head = NoRevision, ![d].pendingDelete = TRUE]
  /\ UNCHANGED <<saved, cloud, stopped, cuts>>

UploadRevision(d, r) ==
  /\ Online(d)
  /\ r \in disk[d].pendingRevisions
  /\ Mode = "child-first" \/ Parent(r) \in cloud.revisions
  /\ cloud' = CASE Mode = "lost-upload" -> cloud
                [] Mode = "revive" -> [cloud EXCEPT !.revisions = @ \cup {r}, !.deleted = FALSE]
                [] OTHER -> [cloud EXCEPT !.revisions = @ \cup {r}]
  /\ disk' = [disk EXCEPT ![d].pendingRevisions = @ \ {r}]
  /\ UNCHANGED <<saved, stopped, cuts>>

UploadHead(d, r) ==
  /\ Online(d)
  /\ r \in disk[d].pendingHeads
  /\ Mode = "head-first" \/ r \notin disk[d].pendingRevisions
  /\ Mode # "losing-head-retries" \/ Before(cloud.head, r)
  /\ cloud' = [cloud EXCEPT !.head = Greater(@, r)]
  /\ disk' = [disk EXCEPT ![d].pendingHeads = @ \ {r}]
  /\ UNCHANGED <<saved, stopped, cuts>>

UploadDelete(d) ==
  /\ Online(d)
  /\ disk[d].pendingDelete
  /\ cloud' = [cloud EXCEPT !.deleted = TRUE]
  /\ disk' = [disk EXCEPT ![d].pendingDelete = FALSE]
  /\ UNCHANGED <<saved, stopped, cuts>>

ReceiveRevision(d, r) ==
  /\ Online(d)
  /\ r \in cloud.revisions
  /\ Mode # "deleted-stops-fetch" \/ ~disk[d].deleted
  /\ disk' = IF Mode = "redeliver-resets"
             THEN [disk EXCEPT ![d].revisions = @ \cup {r}, ![d].complete = @ \ {r}]
             ELSE [disk EXCEPT ![d].revisions = @ \cup {r}]
  /\ UNCHANGED <<saved, cloud, stopped, cuts>>

CompleteRevision(d, r) ==
  /\ Online(d)
  /\ r \in disk[d].revisions \ disk[d].complete
  /\ Mode = "complete-orphan" \/ Parent(r) \in disk[d].complete
  /\ disk' = [disk EXCEPT ![d].complete = @ \cup {r},
                          ![d].head = CASE disk[d].deleted -> NoRevision
                                        [] Mode = "last-wins" -> r
                                        [] OTHER -> Greater(@, r)]
  /\ UNCHANGED <<saved, cloud, stopped, cuts>>

ReceiveDelete(d) ==
  /\ Online(d)
  /\ cloud.deleted
  /\ ~disk[d].deleteKnown
  /\ Mode # "restored-ignores-delete" \/ disk[d].writer # RestoredWriter
  /\ LET keep == Mode # "forget-delete" \/ disk[d].writer # RestoredWriter
     IN disk' = [disk EXCEPT ![d].deleteKnown = TRUE, ![d].deleted = keep,
                              ![d].head = IF keep THEN NoRevision ELSE @]
  /\ UNCHANGED <<saved, cloud, stopped, cuts>>

CutAfterRevision(d, r) ==
  /\ Online(d)
  /\ cuts < MaxCuts
  /\ r \in disk[d].pendingHeads \ disk[d].pendingRevisions
  /\ stopped' = stopped \cup {d}
  /\ cuts' = cuts + 1
  /\ disk' = IF Mode = "head-marked-sent"
             THEN [disk EXCEPT ![d].pendingHeads = @ \ {r}]
             ELSE disk
  /\ UNCHANGED <<saved, cloud>>

Restart(d) ==
  /\ ~Online(d)
  /\ stopped' = stopped \ {d}
  /\ UNCHANGED <<saved, disk, cloud, cuts>>

Restore ==
  /\ Online(RestoreDevice)
  /\ disk[RestoreDevice].writer # RestoredWriter
  /\ \/ Mode = "early-restore"
     \/ /\ ~HasPending(RestoreDevice)
        /\ disk[RestoreDevice].revisions \subseteq cloud.revisions
  /\ disk' = [disk EXCEPT ![RestoreDevice] =
                FreshDisk(IF Mode = "reuse-writer" THEN @.writer ELSE RestoredWriter)]
  /\ UNCHANGED <<saved, cloud, stopped, cuts>>

Progress ==
  \E d \in Devices :
    \/ Restart(d)
    \/ UploadDelete(d)
    \/ ReceiveDelete(d)
    \/ \E r \in EditIds :
         \/ UploadRevision(d, r)
         \/ UploadHead(d, r)
         \/ r \notin disk[d].revisions /\ ReceiveRevision(d, r)
         \/ CompleteRevision(d, r)

Next ==
  \/ Progress
  \/ Restore
  \/ \E d \in Devices :
       \/ Save(d)
       \/ Delete(d)
       \/ \E r \in EditIds : CutAfterRevision(d, r)
       \/ \E r \in disk[d].revisions : ReceiveRevision(d, r)

Spec == Init /\ [][Next]_vars /\ WF_vars(Progress)

CaughtUp(d) ==
  /\ Online(d)
  /\ ~HasPending(d)
  /\ cloud.revisions \subseteq disk[d].revisions
  /\ disk[d].revisions = disk[d].complete
  /\ cloud.deleted => disk[d].deleteKnown

CaughtUpDevicesAgree ==
  \A d, other \in Devices :
    CaughtUp(d) /\ CaughtUp(other) =>
      /\ disk[d].revisions = disk[other].revisions
      /\ disk[d].head = disk[other].head
      /\ disk[d].deleted = disk[other].deleted

HeadsAreGreatest ==
  /\ \A d \in Devices :
       disk[d].head = IF disk[d].deleted THEN NoRevision ELSE Greatest(disk[d].complete)
  /\ (\A d \in Devices : ~HasPending(d)) => cloud.head = Greatest(cloud.revisions)

ClocksCoverSeenRevisions ==
  \A r \in EditIds : Counter(r) > saved[r].heldClock

CountersFollowParents ==
  \A r \in EditIds : Counter(r) > Counter(Parent(r))

WriterClocksAreUnique ==
  \A r, other \in EditIds :
    Writer(r) = Writer(other) /\ Counter(r) = Counter(other) => r = other

DeleteRecordsStayInForce ==
  \A d \in Devices : disk[d].deleteKnown => disk[d].deleted /\ disk[d].head = NoRevision

PublishedDeletesPersist == [][cloud.deleted => cloud'.deleted]_vars

LateJoinLearnsDelete ==
  (disk[RestoreDevice].writer = RestoredWriter /\ cloud.deleted) ~> disk[RestoreDevice].deleted

SavedRevisionsAreDurable ==
  RevisionIds \subseteq cloud.revisions \cup (UNION {disk[d].revisions : d \in Devices})

RevisionRecordsAreImmutable ==
  [][\A r \in RevisionIds : r \in RevisionIds' /\ saved'[r] = saved[r]]_vars

DuplicateRevisionDeliveryIsHarmless ==
  [][\A d \in Devices : \A r \in disk[d].revisions :
       ReceiveRevision(d, r) => UNCHANGED disk]_vars

CompleteRevisionsHaveParents ==
  \A d \in Devices :
    /\ disk[d].complete \subseteq disk[d].revisions
    /\ \A r \in disk[d].complete \ {Root} : Parent(r) \in disk[d].complete

ServerRevisionsHaveParents ==
  \A r \in cloud.revisions \ {Root} : Parent(r) \in cloud.revisions

ContentPrecedesHead == cloud.head \in cloud.revisions

HeadChangesStayPending ==
  \A r \in EditIds :
    \/ ~Before(cloud.head, r)
    \/ \E d \in Devices : r \in disk[d].pendingHeads

PendingWorkDrains == \A d \in Devices : HasPending(d) ~> ~HasPending(d)

MissingPublishedRecords(d) ==
  \/ ~(cloud.revisions \subseteq disk[d].complete)
  \/ cloud.deleted /\ ~disk[d].deleted

PublishedRecordsArrive ==
  \A d \in Devices : MissingPublishedRecords(d) ~> ~MissingPublishedRecords(d)

=============================================================================
