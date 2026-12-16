import Foundation

/// The checks `core/specs/Sync.cfg` and `core/specs/SyncAccounts.cfg` name, under the names they use.
/// `tests/generation/test_sync_core.py` holds this list to the two configs.
enum Checks {
    static let sync = [
        "ClocksCoverSeenRevisions", "CountersFollowParents", "WriterClocksAreUnique", "DeleteRecordsStayInForce",
        "SavedRevisionsAreDurable", "CompleteRevisionsHaveParents", "ServerRevisionsHaveParents", "ContentPrecedesHead",
        "HeadChangesStayPending", "HeadsAreGreatest", "CaughtUpDevicesAgree", "RevisionRecordsAreImmutable",
        "DuplicateRevisionDeliveryIsHarmless", "PublishedDeletesPersist", "LateJoinLearnsDelete", "PendingWorkDrains",
        "PublishedRecordsArrive",
    ]
    static let accounts = [
        "AccountWorkStaysIsolated", "AcknowledgedWorkReachesZone", "SavedWorkSurvivesAccountChanges",
        "StaleRepliesAreDropped", "ActiveAccountPendingDrains",
    ]
}

extension World {
    private func fail(_ list: inout [Violation], _ check: String, _ detail: String) {
        list.append(Violation(check: check, detail: detail))
    }

    /// What a store holds on disk. The checks read past a lock so they can still check durability.
    func stored(_ device: Device, _ account: String?) -> SyncState? {
        let store = device.files.store(for: scope(account))
        let path = store.url.path
        let key = account ?? ""
        // Check every step, decoding through the real store whenever its identity or bytes change.
        if let known = device.decoded[key], known.path == path, known.installation == store.installation,
           known.bytes == device.disk.files[path] {
            return known.state
        }
        device.decoded[key] = nil
        let locked = device.disk.locked
        device.disk.locked = []
        defer { device.disk.locked = locked }
        guard case .file(let file) = store.load() else { return nil }
        if let bytes = device.disk.files[path] { device.decoded[key] = (path, store.installation, bytes, file.state) }
        return file.state
    }

    /// The device's open store, as it is in memory.
    func live(_ device: Device) -> SyncState? {
        device.coordinator.status == .ready ? device.coordinator.state : nil
    }

    func greatest(_ ids: some Sequence<SyncID>, in revisions: [SyncID: SyncRevision]) -> SyncID? {
        ids.compactMap { revisions[$0] }.max(by: SyncRevision.precedes)?.id
    }

    /// What every device's stores hold on disk, read once for a pass of checks.
    func disks() -> [String: [String: SyncState]] {
        var table: [String: [String: SyncState]] = [:]
        for (name, device) in devices {
            for key in device.opened {
                if let state = stored(device, key.isEmpty ? nil : key) { table[name, default: [:]][key] = state }
            }
        }
        return table
    }

    /// Every state invariant of the revision model, after one step. Returns what failed, under the model's names.
    func syncViolations() -> [Violation] {
        var found = violations
        let disk = disks()
        let everything: [SyncID: SyncRevision] = seeds.merging(created.mapValues(\.revision)) { first, _ in first }
        let accountOf: (SyncID) -> String = { [owner] in owner[$0] ?? "" }

        for (id, made) in created {
            if made.revision.counter <= made.heldClock {
                fail(&found, "ClocksCoverSeenRevisions", "\(id) has counter \(made.revision.counter), and its writer held \(made.heldClock)")
            }
            if let parent = made.revision.parent, let before = everything[parent], made.revision.counter <= before.counter {
                fail(&found, "CountersFollowParents", "\(id) has counter \(made.revision.counter), and its parent \(parent) has \(before.counter)")
            }
        }
        var uses: [String: SyncID] = [:]
        for (id, revision) in everything {
            let key = "\(revision.writer)#\(revision.counter)"
            if let other = uses[key], other != id { fail(&found, "WriterClocksAreUnique", "\(other) and \(id) share writer and counter \(key)") }
            uses[key] = id
        }

        let anyPending = devices.values.contains { live($0)?.pending.isEmpty == false }
        for name in order {
            guard let device = devices[name], let state = live(device) else { continue }
            let deletes = knownDeletes[name] ?? []
            for item in deletes where !state.deleted.contains(item) || state.heads[item] != nil {
                fail(&found, "DeleteRecordsStayInForce", "\(name) knows \(item) is deleted and does not hide it")
            }
            for (id, held) in state.revisions {
                if let made = everything[id], !made.isSameEdit(as: held) {
                    fail(&found, "RevisionRecordsAreImmutable", "\(name) holds \(id) as other than it was made")
                }
                if state.complete.contains(id), let parent = held.parent, !state.complete.contains(parent) {
                    fail(&found, "CompleteRevisionsHaveParents", "\(name) completed \(id) without \(parent)")
                }
            }
            if !state.complete.isSubset(of: Set(state.revisions.keys)) {
                fail(&found, "CompleteRevisionsHaveParents", "\(name) completed a revision it does not hold")
            }
            let items = Set(state.revisions.values.map(\.item))
            for item in items {
                let wanted = state.deleted.contains(item) ? nil
                    : greatest(state.revisions.values.filter { $0.item == item && state.complete.contains($0.id) }.map(\.id), in: state.revisions)
                if state.heads[item] != wanted {
                    fail(&found, "HeadsAreGreatest", "\(name) has head \(state.heads[item]?.text ?? "none") for \(item), and the greatest is \(wanted?.text ?? "none")")
                }
            }
        }
        for (key, zone) in server.zones {
            let held = Set(zone.revisions.map(\.id))
            for violation in zone.orderViolations {
                fail(&found, violation.contains("parent") ? "ServerRevisionsHaveParents" : "ContentPrecedesHead", violation)
            }
            for revision in zone.revisions {
                if let parent = revision.parent, !held.contains(parent) {
                    fail(&found, "ServerRevisionsHaveParents", "\(revision.id) is on the server and its parent is not")
                }
            }
            for (item, head) in zone.heads where !held.contains(head) {
                fail(&found, "ContentPrecedesHead", "The server head \(head) of \(item) is not on the server")
            }
            if !anyPending {
                for item in Set(zone.revisions.map(\.item)) {
                    let wanted = greatest(zone.revisions.filter { $0.item == item }.map(\.id), in: Dictionary(uniqueKeysWithValues: zone.revisions.map { ($0.id, $0) }))
                    if zone.heads[item] != wanted {
                        fail(&found, "HeadsAreGreatest", "After every queue drained, the server head of \(item) is \(zone.heads[item]?.text ?? "none"), and the greatest is \(wanted?.text ?? "none")")
                    }
                }
            }
            // A saved revision keeps a pending head update until the server head has reached it.
            for (id, made) in created where scope(accountOf(id).isEmpty ? nil : accountOf(id)) == key {
                let revision = made.revision
                let serverHead = zone.heads[revision.item].flatMap { zone.revision($0) }
                let reached = serverHead.map { !SyncRevision.precedes($0, revision) } ?? false
                let pending = devices.values.contains { live($0)?.pending.heads.contains(id) == true }
                if !reached && !pending {
                    fail(&found, "HeadChangesStayPending", "\(id) is ahead of the server head of \(revision.item) and nothing is pending for it")
                }
            }
        }
        for id in everything.keys {
            let key = scope(accountOf(id).isEmpty ? nil : accountOf(id))
            let onServer = server.zone(key).revision(id) != nil
            let onDisk = disk.values.contains { $0[key.account ?? ""]?.revisions[id] != nil }
            if !onServer && !onDisk { fail(&found, "SavedRevisionsAreDurable", "\(id) is nowhere: not on the server and not on any device") }
        }
        // Devices that have caught up agree.
        let caughtUp = order.compactMap { name -> (Device, SyncState)? in
            guard let device = devices[name], let state = live(device), let account = device.account, state.pending.isEmpty else { return nil }
            let zone = server.zone(scope(account))
            let held = Set(state.revisions.keys)
            guard zone.revisions.allSatisfy({ held.contains($0.id) }), state.complete == held,
                  zone.deleted.allSatisfy({ knownDeletes[name]?.contains($0) == true }) else { return nil }
            return (device, state)
        }
        for (first, second) in zip(caughtUp, caughtUp.dropFirst()) where first.0.account == second.0.account {
            if first.1.revisions.keys != second.1.revisions.keys || first.1.heads != second.1.heads || first.1.deleted != second.1.deleted {
                fail(&found, "CaughtUpDevicesAgree", "\(first.0.name) and \(second.0.name) have caught up and differ")
            }
        }
        return found
    }

    /// Quiet checks: the properties that need fair delivery. Call `settle()` first.
    func quietViolations() -> [Violation] {
        var found: [Violation] = []
        for name in order {
            guard let device = devices[name], let state = live(device), let account = device.account else { continue }
            let zone = server.zone(scope(account))
            if !state.pending.isEmpty { fail(&found, "PendingWorkDrains", "\(name) still has pending work") }
            if !zone.revisions.allSatisfy({ state.complete.contains($0.id) }) || !zone.deleted.allSatisfy(state.deleted.contains) {
                fail(&found, restoredDevices.contains(name) && !zone.deleted.isEmpty ? "LateJoinLearnsDelete" : "PublishedRecordsArrive",
                     "\(name) has not taken what the server holds")
            }
        }
        return found
    }

    /// The account model's invariants, after one step.
    func accountViolations() -> [Violation] {
        var found = violations
        let disk = disks()
        for name in order {
            guard let device = devices[name] else { continue }
            for key in device.opened {
                guard let state = disk[name]?[key] else { continue }
                for (id, _) in state.revisions {
                    let who = owner[id] ?? ""
                    // A cut between the writes of a move leaves a copy in the device's file, and the next move removes it.
                    let leftover = key.isEmpty && !who.isEmpty && disk[name]?[who]?.revisions[id] != nil
                    if who != key && !leftover { fail(&found, "AccountWorkStaysIsolated", "\(id) belongs to \(who.isEmpty ? "the device" : who) and is in the store of \(key.isEmpty ? "the device" : key)") }
                }
                for id in state.pending.revisions where (owner[id] ?? "") != key {
                    let who = owner[id] ?? ""
                    if key.isEmpty, !who.isEmpty, disk[name]?[who]?.revisions[id] != nil { continue }
                    fail(&found, "AccountWorkStaysIsolated", "\(id) is pending for \(key.isEmpty ? "the device" : key) and belongs to \(who.isEmpty ? "the device" : who)")
                }
            }
        }
        for (key, zone) in server.zones {
            for revision in zone.revisions where (owner[revision.id] ?? "") != (key.account ?? "") {
                fail(&found, "AccountWorkStaysIsolated", "\(revision.id) belongs to \(owner[revision.id] ?? "") and is in the zone of \(key.account ?? "")")
            }
        }
        for (id, made) in created {
            let who = owner[id] ?? ""
            guard let device = devices.values.first(where: { $0.opened.contains(who) }) else { continue }
            let state = disk[device.name]?[who]
            if state?.revisions[id] == nil { fail(&found, "SavedWorkSurvivesAccountChanges", "\(id) is not in the store of \(who.isEmpty ? "the device" : who)") }
            if !who.isEmpty, state?.pending.revisions.contains(id) == false, server.zone(scope(who)).revision(id) == nil {
                fail(&found, "AcknowledgedWorkReachesZone", "\(id) left the pending list of \(who) and is not in its zone")
            }
            _ = made
        }
        return found
    }

    /// The account model's liveness: the open account's pending work drains.
    func accountQuietViolations() -> [Violation] {
        var found: [Violation] = []
        for name in order {
            guard let device = devices[name], let state = live(device), device.account != nil else { continue }
            if !state.pending.isEmpty { fail(&found, "ActiveAccountPendingDrains", "\(name) still has pending work for \(device.account ?? "")") }
        }
        return found
    }
}
