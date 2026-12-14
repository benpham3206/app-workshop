---------------------------- MODULE SyncAccounts ----------------------------
EXTENDS Naturals

CONSTANT Mode

VARIABLES session, store, pending, zone, replies, saved, draftOwner

vars == <<session, store, pending, zone, replies, saved, draftOwner>>

Accounts == {"A", "B"}
Device == "device"
Draft == <<Device, "local-edit">>
MaxSessionChanges == 3

Init ==
  /\ session = [account |-> "A", id |-> 0]
  /\ store = [owner \in Accounts \cup {Device} |-> {}]
  /\ pending = [account \in Accounts |-> {}]
  /\ zone = [account \in Accounts |-> {<<account, "remote-edit">>}]
  /\ replies = {}
  /\ saved = {}
  /\ draftOwner = Device

Owner(work) == IF work = Draft THEN draftOwner ELSE work[1]

ChangeAccount(account) ==
  /\ account # session.account
  /\ session.id < MaxSessionChanges
  /\ session' = [account |-> account, id |-> session.id + 1]
  /\ UNCHANGED <<store, pending, zone, replies, saved, draftOwner>>

Save ==
  LET account == session.account
      work == IF account = Device THEN Draft ELSE <<account, "local-edit">>
  IN /\ work \notin saved
     /\ saved' = saved \cup {work}
     /\ store' = [store EXCEPT ![account] = @ \cup {work}]
     /\ pending' = IF account = Device THEN pending
                   ELSE [pending EXCEPT ![account] = @ \cup {work}]
     /\ UNCHANGED <<session, zone, replies, draftOwner>>

AssignDraft ==
  LET account == session.account
  IN /\ account \in Accounts
     /\ Draft \in store[Device]
     /\ draftOwner' = account
     /\ store' = [store EXCEPT ![Device] = @ \ {Draft}, ![account] = @ \cup {Draft}]
     /\ pending' = [pending EXCEPT ![account] = @ \cup {Draft}]
     /\ UNCHANGED <<session, zone, replies, saved>>

Reply(kind, work) == [session |-> session, kind |-> kind, work |-> work]

SendWork ==
  LET account == session.account
  IN /\ account \in Accounts
     /\ LET jobs == IF Mode = "shared-pending"
                    THEN UNION {pending[a] : a \in Accounts}
                    ELSE pending[account]
        IN \E work \in jobs :
             /\ Reply("sent", work) \notin replies
             /\ zone' = [zone EXCEPT ![account] = @ \cup {work}]
             /\ replies' = replies \cup {Reply("sent", work)}
     /\ UNCHANGED <<session, store, pending, saved, draftOwner>>

FetchWork ==
  LET account == session.account
  IN /\ account \in Accounts
     /\ \E work \in zone[account] \ store[account] :
          /\ Reply("fetched", work) \notin replies
          /\ replies' = replies \cup {Reply("fetched", work)}
     /\ UNCHANGED <<session, store, pending, zone, saved, draftOwner>>

ApplyReply(reply) ==
  /\ reply \in replies
  /\ replies' = replies \ {reply}
  /\ LET account == session.account
     IN IF reply.session # session
        THEN UNCHANGED <<store, pending>>
        ELSE IF reply.kind = "sent"
             THEN /\ pending' = [pending EXCEPT ![account] = @ \ {reply.work}]
                  /\ UNCHANGED store
             ELSE /\ store' = [store EXCEPT ![account] = @ \cup {reply.work}]
                  /\ UNCHANGED pending
  /\ UNCHANGED <<session, zone, saved, draftOwner>>

Service == SendWork \/ FetchWork \/ \E reply \in replies : ApplyReply(reply)

Next ==
  \/ \E account \in Accounts \cup {Device} : ChangeAccount(account)
  \/ Save
  \/ AssignDraft
  \/ Service

Spec == Init /\ [][Next]_vars /\ WF_vars(Service)

AccountWorkStaysIsolated ==
  /\ \A bucket \in Accounts \cup {Device} :
       \A work \in store[bucket] : Owner(work) = bucket
  /\ \A account \in Accounts :
       \A work \in pending[account] \cup zone[account] : Owner(work) = account

SavedWorkSurvivesAccountChanges ==
  \A work \in saved : work \in store[Owner(work)]

StaleRepliesAreDropped ==
  [][\A reply \in replies :
       reply.session # session /\ ApplyReply(reply) => UNCHANGED <<store, pending, zone>>]_vars

ActiveAccountPendingDrains ==
  \A account \in Accounts :
    (session.account = account /\ pending[account] # {})
      ~> (pending[account] = {} \/ session.account # account)

=============================================================================
