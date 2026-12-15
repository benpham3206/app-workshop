import Foundation

/// A small seeded generator, so a seed names one history on every machine.
struct SplitMix64 {
    var state: UInt64

    init(seed: Int) { state = UInt64(truncatingIfNeeded: seed) &* 0x9E37_79B9_7F4A_7C15 &+ 0x1234_5678_9ABC_DEF1 }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func below(_ count: Int) -> Int { Int(next() % UInt64(max(count, 1))) }
    mutating func chance(_ percent: Int) -> Bool { below(100) < percent }
}

/// One history: how it starts, and the steps. It carries what it needs, so removing a step leaves a history.
struct History {
    var seed: Int
    var model: String
    var devices: [String: DeviceSetup]
    var seeds: [Seed]
    var steps: [Step]
}

struct Failure {
    var violation: Violation
    var step: Int
}

enum RandomRun {
    /// Two or three devices on one account, with edits, deletes, repeat and reordered deliveries, cuts at a write,
    /// a restore under a new writer, and a service that fails whole batches.
    static func syncHistory(seed: Int) -> History {
        var random = SplitMix64(seed: seed)
        let names = ["a", "b", "c"].prefix(2 + random.below(2))
        var devices: [String: DeviceSetup] = [:]
        for name in names { devices[name] = DeviceSetup(writer: "w\(name)", account: "x") }
        var steps: [Step] = []
        var revisions = 0, writers = 0
        let items = ["i1", "i2"]
        for _ in 0..<(14 + random.below(30)) {
            let name = names[random.below(names.count)]
            var step = Step(do: "", device: name)
            switch random.below(100) {
            case 0..<26:
                revisions += 1
                step = Step(do: "save", device: name, item: items[random.chance(80) ? 0 : 1], revision: "r\(revisions)", content: .string("c\(revisions)"))
            case 26..<30:
                step = Step(do: "delete", device: name, item: items[random.chance(80) ? 0 : 1])
            case 30..<52:
                step = Step(do: "send", device: name, hold: random.chance(35))
                if random.chance(15) { step.through = ["revisions", "heads"][random.below(2)] }
                if random.chance(15) { step.count = 1 + random.below(3) }
            case 52..<62:
                step = Step(do: "deliver", device: name, reply: random.below(3))
            case 62..<70:
                step = Step(do: "fetch", device: name, hold: random.chance(30))
            case 70..<84:
                step = Step(do: "deliver-revisions", device: name, picks: (0..<(1 + random.below(3))).map { _ in random.below(1000) })
            case 84..<87:
                step = Step(do: "deliver-delete", device: name, item: items[random.chance(80) ? 0 : 1])
            case 87..<89:
                step = Step(do: "restart", device: name)
            case 89..<91:
                step = Step(do: "backup", device: name)
            case 91..<93:
                writers += 1
                step = Step(do: "restore", device: name, writer: "wr\(writers)")
            case 93..<95:
                step = Step(do: "drop", device: name, reply: random.below(3))
            default:
                step = Step(do: "fail-next", count: 1 + random.below(2))
            }
            if ["save", "delete", "send", "deliver", "fetch", "deliver-revisions"].contains(step.do), random.chance(10) { step.cut = random.below(3) }
            steps.append(step)
        }
        steps.append(Step(do: "settle"))
        return History(seed: seed, model: "Sync", devices: devices, seeds: [Seed(account: "x", item: "i1", revision: "seed", content: .string("first"))], steps: steps)
    }

    /// One device that signs in to two accounts and out again, with replies on their way when the account changes,
    /// and a cut at any write of a move.
    static func accountsHistory(seed: Int) -> History {
        var random = SplitMix64(seed: seed &+ 1_000_003)
        var steps: [Step] = []
        var current: String? = "a"
        var revisions = 0
        for _ in 0..<(12 + random.below(24)) {
            if random.chance(8) {
                // A move with a stop in it, and then another account's move: the work must end in one account only.
                let first = ["a", "b"][random.below(2)], second = first == "a" ? "b" : "a"
                if current != nil { steps.append(Step(do: "sign-out", device: "d")) }
                revisions += 1
                steps.append(Step(do: "save", device: "d", item: "doc-device", revision: "r\(revisions)", content: .string("c\(revisions)")))
                steps.append(Step(do: "sign-in", device: "d", account: first))
                steps.append(Step(do: "assign", device: "d", cut: random.below(3)))
                if random.chance(40) {
                    // The person edits the item again, signed out, before the other account is open.
                    revisions += 1
                    steps.append(Step(do: "sign-out", device: "d"))
                    steps.append(Step(do: "save", device: "d", item: "doc-device", revision: "r\(revisions)", content: .string("c\(revisions)")))
                }
                steps.append(Step(do: "sign-in", device: "d", account: second))
                steps.append(Step(do: "assign", device: "d", cut: random.chance(15) ? random.below(3) : nil))
                if random.chance(50) {
                    steps.append(Step(do: "sign-in", device: "d", account: first))
                    steps.append(Step(do: "assign", device: "d"))
                    current = first
                } else {
                    current = second
                }
                continue
            }
            var step: Step
            switch random.below(100) {
            case 0..<22:
                revisions += 1
                step = Step(do: "save", device: "d", item: "doc-\(current ?? "device")", revision: "r\(revisions)", content: .string("c\(revisions)"))
            case 22..<42:
                step = Step(do: "send", device: "d", hold: random.chance(55))
            case 42..<55:
                step = Step(do: "deliver", device: "d", reply: random.below(3))
            case 55..<65:
                step = Step(do: "fetch", device: "d", hold: random.chance(45))
            case 65..<80:
                let next = ["a", "b", "device"][random.below(3)]
                current = next == "device" ? nil : next
                step = next == "device" ? Step(do: "sign-out", device: "d") : Step(do: "sign-in", device: "d", account: next)
            case 80..<90:
                step = Step(do: "assign", device: "d")
            case 90..<93:
                step = Step(do: "restart", device: "d")
            default:
                step = Step(do: "drop", device: "d", reply: random.below(3))
            }
            if ["save", "send", "deliver", "fetch", "assign", "sign-in", "sign-out"].contains(step.do), random.chance(12) { step.cut = random.below(3) }
            steps.append(step)
        }
        steps.append(Step(do: "settle"))
        let seeds = [Seed(account: "a", item: "remote-a", revision: "remote-a", content: .string("from the zone")),
                     Seed(account: "b", item: "remote-b", revision: "remote-b", content: .string("from the zone"))]
        return History(seed: seed, model: "SyncAccounts", devices: ["d": DeviceSetup(writer: "wd", account: "a")], seeds: seeds, steps: steps)
    }

    /// Runs a history and returns the first check that failed. After every step, each check the model names
    /// must hold. After the last, the checks that need fair delivery hold once everything has settled.
    static func execute(_ history: History, root: URL) -> Failure? {
        do {
            let setups = history.devices.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
            let world = try World(root: root, devices: setups, seeds: history.seeds, lenient: true)
            let accounts = history.model == "SyncAccounts"
            for (index, step) in history.steps.enumerated() {
                try world.run(step)
                if let first = (accounts ? world.accountViolations() : world.syncViolations()).first { return Failure(violation: first, step: index + 1) }
            }
            if let first = (accounts ? world.accountQuietViolations() : world.quietViolations()).first {
                return Failure(violation: first, step: history.steps.count)
            }
            if let first = (accounts ? world.accountViolations() : world.syncViolations()).first { return Failure(violation: first, step: history.steps.count) }
            return nil
        } catch {
            return Failure(violation: Violation(check: "harness", detail: "\(error)"), step: 0)
        }
    }

    /// Takes steps out while the same check still fails, so a failure reads as a short history.
    static func shorten(_ history: History, check: String, root: URL) -> History {
        var current = history
        var changed = true
        while changed {
            changed = false
            var index = current.steps.count - 1
            while index >= 0 {
                var trial = current
                trial.steps.remove(at: index)
                if execute(trial, root: root.appending(path: "shrink-\(index)", directoryHint: .isDirectory))?.violation.check == check {
                    current = trial
                    changed = true
                }
                index -= 1
            }
        }
        return current
    }

    static func describe(_ step: Step) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(step)).flatMap { String(data: $0, encoding: .utf8) } ?? "?"
    }
}
