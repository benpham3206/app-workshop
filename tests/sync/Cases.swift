import Foundation

struct CaseFile: Codable {
    var format: String
    var version: Int
    var cases: [Case]
}

struct Case: Codable {
    var id: String
    var rule: String
    /// The model that states the rule: "Sync" or "SyncAccounts".
    var model: String
    var checks: [String]
    var devices: [String: DeviceSetup]
    var seeds: [Seed]
    var steps: [Step]
    var expect: JSONValue
}

extension World {
    func stateJSON(_ state: SyncState) -> JSONValue {
        var items: [String: JSONValue] = [:]
        for (item, head) in state.heads {
            items[item.text] = .object(["head": .string(head.text), "content": state.revisions[head]?.content ?? .null])
        }
        var revisions: [String: JSONValue] = [:]
        for (id, revision) in state.revisions {
            revisions[id.text] = .object([
                "item": .string(revision.item.text), "parent": revision.parent.map { .string($0.text) } ?? .null,
                "counter": .integer(revision.counter), "writer": .string(revision.writer.text),
                "complete": .bool(state.complete.contains(id)),
            ])
        }
        func list(_ ids: [SyncID]) -> JSONValue { .array(ids.map { .string($0.text) }) }
        var pending: [String: JSONValue] = ["revisions": list(state.pending.revisions), "heads": list(state.pending.heads), "deletes": list(state.pending.deletes)]
        // These two show only when they hold something, so a case that has none of them says nothing about them.
        if !state.pending.refused.isEmpty { pending["refused"] = .object(state.pending.refused.mapValues { .string($0) }) }
        var store: [String: JSONValue] = [
            "writer": .string(state.writer.text), "clock": .integer(state.clock), "items": .object(items),
            "revisions": .object(revisions), "deleted": .array(state.deleted.sorted().map { .string($0.text) }), "pending": .object(pending),
        ]
        if !state.handedTo.isEmpty { store["handedTo"] = .array(state.handedTo.map { .string($0) }) }
        return .object(store)
    }

    /// The full state a case ends in: what each device would read from its disk after a restart, and what the service holds.
    func snapshot() -> JSONValue {
        var deviceTable: [String: JSONValue] = [:]
        for name in order {
            guard let device = devices[name] else { continue }
            var stores: [String: JSONValue] = [:]
            for key in device.opened {
                if let state = stored(device, key.isEmpty ? nil : key) { stores[key.isEmpty ? "device" : key] = stateJSON(state) }
            }
            deviceTable[name] = .object([
                "account": device.account.map { .string($0) } ?? .null, "stores": .object(stores),
                "inflight": .integer(Int64(device.held.count)),
            ])
        }
        var zones: [String: JSONValue] = [:]
        for (key, zone) in server.zones {
            var revisions: [String: JSONValue] = [:]
            for revision in zone.revisions {
                revisions[revision.id.text] = .object([
                    "item": .string(revision.item.text), "parent": revision.parent.map { .string($0.text) } ?? .null,
                    "counter": .integer(revision.counter), "writer": .string(revision.writer.text),
                ])
            }
            zones[key.account ?? "device"] = .object([
                "revisions": .object(revisions),
                "heads": .object(zone.heads.reduce(into: [String: JSONValue]()) { $0[$1.key.text] = .string($1.value.text) }),
                "deleted": .array(zone.deleted.sorted().map { .string($0.text) }),
            ])
        }
        return .object(["devices": .object(deviceTable), "server": .object(zones)])
    }
}

/// The first place two values differ, as a path and the two values. Nil when they are equal.
func firstDifference(_ left: JSONValue, _ right: JSONValue, path: String = "") -> String? {
    switch (left, right) {
    case (.object(let a), .object(let b)):
        for key in Set(a.keys).union(b.keys).sorted() {
            switch (a[key], b[key]) {
            case (let x?, let y?): if let found = firstDifference(x, y, path: path + "/" + key) { return found }
            case (let x?, nil): return "\(path)/\(key) is \(compact(x)), and the case has no \(key)"
            case (nil, let y?): return "\(path)/\(key) is missing, and the case has \(compact(y))"
            default: break
            }
        }
        return nil
    case (.array(let a), .array(let b)) where a.count == b.count:
        for (index, pair) in zip(a, b).enumerated() {
            if let found = firstDifference(pair.0, pair.1, path: "\(path)[\(index)]") { return found }
        }
        return nil
    default:
        return left == right ? nil : "\(path) is \(compact(left)), and the case says \(compact(right))"
    }
}

func compact(_ value: JSONValue) -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    return (try? encoder.encode(value)).flatMap { String(data: $0, encoding: .utf8) } ?? "?"
}

enum Cases {
    static func load(_ url: URL) throws -> CaseFile {
        try JSONDecoder().decode(CaseFile.self, from: Data(contentsOf: url))
    }

    /// Runs one case. Returns nil when it passes, or what went wrong.
    static func run(_ item: Case, root: URL) -> String? {
        do {
            let setups = item.devices.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
            let world = try World(root: root.appending(path: item.id, directoryHint: .isDirectory), devices: setups, seeds: item.seeds, lenient: false)
            let accounts = item.model == "SyncAccounts"
            for (index, step) in item.steps.enumerated() {
                try world.run(step)
                if let error = world.stepErrors.first { return "step \(index + 1), \(step.do): \(error)" }
                let broken = accounts ? world.accountViolations() : world.syncViolations()
                if let first = broken.first { return "after step \(index + 1), \(step.do): \(first)" }
            }
            if item.steps.last?.do == "settle" {
                let quiet = accounts ? world.accountQuietViolations() : world.quietViolations()
                if let first = quiet.first { return "after settling: \(first)" }
            }
            if let difference = firstDifference(world.snapshot(), item.expect) { return "the end state differs: \(difference)" }
            return nil
        } catch {
            return "\(error)"
        }
    }
}
