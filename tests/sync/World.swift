import Foundation

/// One thing that happens in a history. A case file and a random history use the same steps, and a step names
/// no Swift type, so the JavaScript runner reads the same file.
struct Step: Codable, Equatable {
    var `do`: String
    var device: String?
    var item: String?
    var revision: String?
    var content: JSONValue?
    /// send: stop after the last record of this kind, "revisions" or "heads". A batch always sends content first.
    var through: String?
    /// send and fetch: keep the reply on its way instead of delivering it.
    var hold: Bool?
    /// deliver: which held reply, counting from 0.
    var reply: Int?
    /// deliver-revisions: ids, in the order they arrive. A repeat is a repeat delivery.
    var revisions: [String]?
    /// A random history picks revisions by position in the zone, counting from 0 and wrapping.
    var picks: [Int]?
    var account: String?
    var name: String?
    var writer: String?
    /// send: the most records to send. fail-next: how many batches fail.
    var count: Int?
    /// The device stops before this write of the step, or after the step when it makes fewer, and starts again.
    var cut: Int?
    /// receive: a revision, given whole.
    var record: RawRevision?
    /// The error the step must end in.
    var fails: String?
    /// The answer the step must give.
    var result: String?
    /// refuse: why the service gives for not taking the record.
    var reason: String?
}

struct RawRevision: Codable, Equatable {
    var id: String
    var item: String
    var parent: String?
    var counter: Int64
    var writer: String
    var content: JSONValue?
}

struct Seed: Codable, Equatable {
    var account: String?
    var item: String
    var revision: String
    var content: JSONValue?
    var writer: String?
    var counter: Int64?
}

struct DeviceSetup: Codable, Equatable {
    /// The writer id of the first store the device opens.
    var writer: String
    /// The writer ids of the stores it opens after that, in the order it opens them.
    var writers: [String]?
    /// The account the device is signed in to at the start. Absent for a device with no account.
    var account: String?
    /// The clock the device starts at, for a case that needs it near the limit.
    var clock: Int64?
}

struct HarnessError: Error, CustomStringConvertible {
    var description: String
    init(_ description: String) { self.description = description }
}

/// Ids for a device's writers: the ones a case names, then ones made from the device's name.
nonisolated final class WriterSource: @unchecked Sendable {
    // The runner runs on one thread.
    var queue: [String]
    private var made = 0
    let prefix: String
    /// Whether a store was opened that no case named a writer for.
    private(set) var ranOut = false

    init(prefix: String, first: [String]) {
        self.prefix = prefix
        queue = first
    }

    func next() -> SyncID {
        if !queue.isEmpty, let id = SyncID(queue.removeFirst()) { return id }
        made += 1
        ranOut = true
        return SyncID("\(prefix)-\(made)")!
    }
}

final class Device {
    let name: String
    let disk = MemoryDisk()
    var decoded: [String: (path: String, installation: String, bytes: Data, state: SyncState)] = [:]
    let writers: WriterSource
    var files: SyncFiles
    var coordinator: SyncCoordinator
    /// The account the app has open, which the app keeps and the core does not. Nil is signed out.
    var account: String?
    var held: [SyncReply] = []
    var backups: [String: [String: Data]] = [:]
    /// Accounts whose store this device has opened. The empty string is the device's own store.
    var opened: Set<String> = []
    var restores = 0

    init(name: String, folder: URL, writers: [String], account: String?, scope: (String?) -> SyncScope, files held: [String: Data] = [:]) throws {
        self.name = name
        let source = WriterSource(prefix: name, first: writers)
        self.writers = source
        var files = SyncFiles(folder: folder, installation: "install-\(name)", newWriter: { source.next() })
        disk.files = held
        files.steps = disk.steps
        self.files = files
        self.account = account
        coordinator = try SyncCoordinator(files: files, scope: scope(account))
        opened = [account ?? ""]
    }
}

struct Created {
    var revision: SyncRevision
    /// The greatest counter among the revisions the device held when it saved this one.
    var heldClock: Int64
}

struct Violation: CustomStringConvertible {
    var check: String
    var detail: String
    var description: String { "\(check): \(detail)" }
}

/// Devices, one fake service, and what a check needs to remember about what happened.
final class World {
    let root: URL
    let server = FakeSyncServer()
    private(set) var devices: [String: Device] = [:]
    private(set) var order: [String] = []
    let environment = "development"
    let container = "container"
    /// A random history skips a step that cannot apply. A case fails on it.
    let lenient: Bool

    var created: [SyncID: Created] = [:]
    var seeds: [SyncID: SyncRevision] = [:]
    var seedAccount: [SyncID: String] = [:]
    /// Which store a revision belongs to: an account, or the empty string for the device.
    var owner: [SyncID: String] = [:]
    /// Items each device knows are deleted, from a delete it made or a delete record it was given.
    var knownDeletes: [String: Set<SyncID>] = [:]
    var restoredDevices: Set<String> = []
    var violations: [Violation] = []
    var previousDeletes: [SyncScope: [SyncID]] = [:]
    var stepErrors: [String] = []

    init(root: URL, devices setups: [(String, DeviceSetup)], seeds list: [Seed], lenient: Bool) throws {
        self.root = root
        self.lenient = lenient
        for seed in list {
            guard let item = SyncID(seed.item), let id = SyncID(seed.revision), let writer = SyncID(seed.writer ?? "origin") else {
                throw HarnessError("A seed holds an id that is not one.")
            }
            let revision = SyncRevision(id: id, item: item, parent: nil, counter: seed.counter ?? 1, writer: writer, content: seed.content ?? .null)
            seeds[id] = revision
            seedAccount[id] = seed.account ?? "x"
            server.seed(revision, in: scope(seed.account ?? "x"))
        }
        for (name, setup) in setups {
            let folder = root.appending(path: name, directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            // A device that starts signed in already holds the seeds of its account, as one that has fetched them.
            if let account = setup.account {
                let source = WriterSource(prefix: name, first: [setup.writer])
                var files = SyncFiles(folder: folder, installation: "install-\(name)", newWriter: { source.next() })
                let preload = MemoryDisk()
                files.steps = preload.steps
                var state = SyncState(writer: source.next())
                for revision in seeds.values.filter({ seedAccount[$0.id] == account }) { state.receive(revision) }
                if let clock = setup.clock { state.clock = clock }
                try files.store(for: scope(account)).save(state)
                let device = try Device(name: name, folder: folder, writers: setup.writers ?? [], account: account, scope: scope, files: preload.files)
                devices[name] = device
            } else {
                let device = try Device(name: name, folder: folder, writers: [setup.writer] + (setup.writers ?? []), account: nil, scope: scope)
                devices[name] = device
            }
            order.append(name)
            knownDeletes[name] = []
        }
        for revision in seeds.values { owner[revision.id] = seedAccount[revision.id] }
    }

    func scope(_ account: String?) -> SyncScope {
        SyncScope(environment: environment, container: container, account: account)
    }

    func device(_ step: Step) throws -> Device {
        guard let name = step.device, let found = devices[name] else { throw HarnessError("\(step.do) names no device that exists.") }
        return found
    }

    func id(_ text: String?, _ what: String) throws -> SyncID {
        guard let text, let id = SyncID(text) else { throw HarnessError("\(what) \(text ?? "(none)") is not an id.") }
        return id
    }

    func restart(_ device: Device) throws {
        device.held = []
        device.disk.killBefore = nil
        device.coordinator = try SyncCoordinator(files: device.files, scope: scope(device.account))
    }

    static func code(_ error: any Error) -> String {
        guard let error = error as? SyncError else { return "save-failed" }
        switch error {
        case .counterExhausted: return "counter-exhausted"
        case .itemDeleted: return "item-deleted"
        case .itemNotAvailable: return "item-not-available"
        case .unknownItem: return "unknown-item"
        case .duplicateRevision: return "duplicate-revision"
        case .notEditable: return "not-editable"
        case .noAccount: return "no-account"
        case .destinationUnreadable: return "destination-unreadable"
        case .accountScope: return "account-scope"
        }
    }

    /// Runs the work with a stop armed. A stop, or a step that asked for one, restarts the device from its disk.
    func guarded(_ device: Device, _ step: Step, _ work: () throws -> Void) throws {
        device.disk.killBefore = step.cut
        var failure: String?
        do {
            try work()
        } catch is MemoryDisk.Killed {
            try restart(device)
            return
        } catch {
            failure = Self.code(error)
        }
        device.disk.killBefore = nil
        if step.cut != nil { try restart(device) }
        if failure != step.fails {
            if failure != nil, lenient, step.fails == nil { return }
            stepErrors.append("\(step.do) on \(step.device ?? "?") ended in \(failure ?? "no error"), and the case says \(step.fails ?? "no error")")
        }
    }

    // MARK: Steps

    func run(_ step: Step) throws {
        switch step.do {
        case "save":
            let device = try device(step)
            let item = try id(step.item, "An item"), revision = try id(step.revision, "A revision")
            let held = device.coordinator.state.revisions.values.map(\.counter).max() ?? 0
            let key = device.account ?? ""
            try guarded(device, step) {
                let made = try device.coordinator.save(item: item, revision: revision, content: step.content ?? .null)
                created[made.id] = Created(revision: made, heldClock: held)
                owner[made.id] = key
            }
        case "delete":
            let device = try device(step)
            let item = try id(step.item, "An item")
            try guarded(device, step) {
                try device.coordinator.delete(item: item)
                knownDeletes[device.name, default: []].insert(item)
            }
        case "send": try send(step)
        case "fetch": try fetch(step)
        case "deliver":
            let device = try device(step)
            let index = step.reply ?? 0
            guard device.held.indices.contains(index) else {
                if lenient { return }
                throw HarnessError("deliver names a reply that is not on its way.")
            }
            let reply = device.held.remove(at: index)
            try deliver(device, reply, step)
        case "drop":
            let device = try device(step)
            let index = step.reply ?? 0
            guard device.held.indices.contains(index) else {
                if lenient { return }
                throw HarnessError("drop names a reply that is not on its way.")
            }
            device.held.remove(at: index)
        case "deliver-revisions": try deliverRevisions(step)
        case "deliver-delete":
            let device = try device(step)
            let item = try id(step.item, "An item")
            guard server.zone(device.coordinator.session.scope).deleted.contains(item) else {
                if lenient { return }
                throw HarnessError("deliver-delete names a delete record the service does not hold.")
            }
            try deliver(device, SyncReply(session: device.coordinator.session, body: .fetched(SyncChanges(deleted: [item]))), step)
        case "receive":
            let device = try device(step)
            guard let raw = step.record, let id = SyncID(raw.id), let item = SyncID(raw.item), let writer = SyncID(raw.writer) else {
                throw HarnessError("receive needs a record with ids.")
            }
            let revision = SyncRevision(id: id, item: item, parent: raw.parent.flatMap(SyncID.init), counter: raw.counter, writer: writer, content: raw.content ?? .null)
            var answer = ""
            try guarded(device, step) {
                try device.coordinator.commit { state in
                    switch state.receive(revision) {
                    case .stored: answer = "stored"
                    case .duplicate: answer = "duplicate"
                    case .refused(.counterOutOfRange): answer = "refused-counter-out-of-range"
                    case .refused(.differsFromHeld): answer = "refused-differs-from-held"
                    }
                }
            }
            if let result = step.result, result != answer { stepErrors.append("receive answered \(answer), and the case says \(result)") }
        case "restart":
            try restart(try device(step))
        case "backup":
            let device = try device(step)
            device.backups[step.name ?? "backup"] = device.disk.files
        case "restore":
            let device = try device(step)
            guard let backup = device.backups[step.name ?? "backup"] else {
                if lenient { return }
                throw HarnessError("restore names a backup that was not made.")
            }
            if lenient, !restorePrecondition(device) { return }
            device.disk.files = backup
            device.restores += 1
            device.files.installation = "install-\(device.name)-restored-\(device.restores)"
            if let writer = step.writer { device.writers.queue.append(writer) }
            restoredDevices.insert(device.name)
            try restart(device)
        case "sign-in", "sign-out":
            let device = try device(step)
            let account = step.do == "sign-in" ? step.account : nil
            let known = device.account
            if step.do == "sign-in", account == nil { throw HarnessError("sign-in names no account.") }
            if lenient, account == known { return }
            try guarded(device, step) {
                device.account = account
                try device.coordinator.change(to: scope(account))
                device.opened.insert(account ?? "")
            }
        case "refuse":
            guard let name = step.name else { throw HarnessError("refuse names no record.") }
            server.refusing[name] = step.reason ?? "The service will not take this record."
        case "allow":
            guard let name = step.name else { throw HarnessError("allow names no record.") }
            server.refusing[name] = nil
        case "retry-refused":
            let device = try device(step)
            let item = try step.item.map { try id($0, "An item") }
            try guarded(device, step) { try device.coordinator.retryRefused(item: item) }
        case "lock", "unlock":
            let device = try device(step)
            let path = device.files.store(for: scope(step.account)).url.path
            if step.do == "lock" { device.disk.locked.insert(path) } else { device.disk.locked.remove(path) }
        case "assign":
            let device = try device(step)
            try guarded(device, step) { try device.coordinator.assignSignedOutWork() }
            if let account = device.account { claimAdopted(by: account, on: device) }
        case "settle": try settle()
        case "fail-next": server.failNext = step.count ?? 1
        case "disk-full": try device(step).disk.refuseWrites = true
        case "disk-ok": try device(step).disk.refuseWrites = false
        default: throw HarnessError("Unknown step: \(step.do)")
        }
        recordDeleteOrder()
        if !lenient, let device = devices.values.first(where: { $0.writers.ranOut }) {
            stepErrors.append("\(device.name) opened a store, and the case names no writer id for it")
        }
    }

    /// The model lets a device be replaced only when everything it holds is on the server or nowhere else matters.
    func restorePrecondition(_ device: Device) -> Bool {
        guard device.coordinator.status == .ready, let account = device.account else { return false }
        let zone = server.zone(scope(account))
        let onServer = Set(zone.revisions.map(\.id))
        let state = device.coordinator.state
        return state.pending.isEmpty && Set(state.revisions.keys).isSubset(of: onServer)
    }

    /// Revisions an account store now holds belong to that account, whatever made them.
    func claimAdopted(by account: String, on device: Device) {
        guard case .file(let file) = device.files.store(for: scope(account)).load() else { return }
        for id in file.state.revisions.keys where owner[id] == "" { owner[id] = account }
    }

    func recordDeleteOrder() {
        for (key, zone) in server.zones {
            let before = Set(previousDeletes[key] ?? [])
            if !before.isSubset(of: Set(zone.deleted)) {
                violations.append(Violation(check: "PublishedDeletesPersist", detail: "\(key.account ?? "device") lost a delete record"))
            }
            previousDeletes[key] = zone.deleted
        }
    }

    func send(_ step: Step) throws {
        let device = try device(step)
        guard var request = device.coordinator.request(limit: step.count ?? SyncLimits.batchRecords) else { return }
        switch step.through {
        case "revisions": request.batch.records = request.batch.records.filter { if case .revision = $0 { true } else { false } }
        case "heads": request.batch.records = request.batch.records.filter { if case .deleted = $0 { false } else { true } }
        default: break
        }
        guard !request.batch.records.isEmpty else { return }
        let outcomes = server.process(request.batch, in: request.session.scope)
        let reply = SyncReply(session: request.session, body: .sent(request.batch, outcomes))
        if step.hold == true {
            device.held.append(reply)
        } else {
            try deliver(device, reply, step)
        }
    }

    func fetch(_ step: Step) throws {
        let device = try device(step)
        let session = device.coordinator.session
        guard session.scope.account != nil else { return }
        let reply = SyncReply(session: session, body: .fetched(server.changes(in: session.scope, after: device.coordinator.state.serviceState)))
        if step.hold == true {
            device.held.append(reply)
        } else {
            try deliver(device, reply, step)
        }
    }

    func deliverRevisions(_ step: Step) throws {
        let device = try device(step)
        let session = device.coordinator.session
        let zone = server.zone(session.scope)
        var found: [SyncRevision] = []
        for text in step.revisions ?? [] {
            guard let revision = zone.revision(try id(text, "A revision")) else { throw HarnessError("The service does not hold \(text).") }
            found.append(revision)
        }
        for pick in step.picks ?? [] where !zone.revisions.isEmpty { found.append(zone.revisions[pick % zone.revisions.count]) }
        guard !found.isEmpty else { return }
        let before = device.coordinator.state
        let repeating = device.coordinator.status == .ready && found.allSatisfy { before.revisions[$0.id] != nil }
        try deliver(device, SyncReply(session: session, body: .fetched(SyncChanges(revisions: found))), step)
        if repeating, device.coordinator.session == session, device.coordinator.state != before {
            violations.append(Violation(check: "DuplicateRevisionDeliveryIsHarmless", detail: "\(device.name) changed when it was given revisions it held"))
        }
    }

    /// Gives a device a reply. A reply from another session must change nothing, on disk or in memory.
    func deliver(_ device: Device, _ reply: SyncReply, _ step: Step) throws {
        let stale = reply.session != device.coordinator.session
        let (filesBefore, stateBefore) = (device.disk.files, device.coordinator.state)
        var applied: SyncCoordinator.Applied?
        try guarded(device, step) { applied = try device.coordinator.apply(reply) }
        if stale, device.disk.files != filesBefore || device.coordinator.state != stateBefore {
            violations.append(Violation(check: "StaleRepliesAreDropped", detail: "\(device.name) took a reply from an earlier session"))
        }
        if let result = step.result {
            let answer = applied.map { $0 == .dropped ? "dropped" : "applied" } ?? "none"
            if result != answer { stepErrors.append("deliver answered \(answer), and the case says \(result)") }
        }
        if case .fetched(let changes) = reply.body, applied != nil, applied != .dropped {
            knownDeletes[device.name, default: []].formUnion(changes.deleted)
        }
    }

    // MARK: Quiet

    /// Fair delivery until nothing moves: every held reply, every pending record, every published record. A
    /// service that does not fail, and no cuts.
    func settle() throws {
        server.failNext = 0
        for _ in 0..<12 {
            let before = snapshotAll()
            for name in order {
                guard let device = devices[name], device.coordinator.status == .ready else { continue }
                while !device.held.isEmpty { try deliver(device, device.held.removeFirst(), Step(do: "settle", device: name)) }
                guard device.account != nil else { continue }
                for _ in 0..<40 {
                    guard device.coordinator.request() != nil else { break }
                    try send(Step(do: "send", device: name))
                }
                try fetch(Step(do: "fetch", device: name))
            }
            if snapshotAll() == before { return }
        }
    }

    private func snapshotAll() -> [String: [String: Data]] {
        devices.mapValues { $0.disk.files }
    }
}
