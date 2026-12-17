#if MODULE_SYNC_CLOUDKIT
import Foundation

@testable import {{TEST_HOST_NAME}}

/// A service that follows the server in `core/specs/Sync.tla`, for tests. It holds one zone for each account,
/// takes a batch whole or not at all, never lowers a head, never takes a delete away, and writes down every
/// time it is handed a record before the record it depends on. A real service cannot check that order, so a
/// test reads `orderViolations` to see whether the client kept it.
nonisolated final class FakeSyncServer: SyncService, @unchecked Sendable {
    /// What one zone holds.
    struct Zone: Equatable {
        /// Revisions in the order the zone took them.
        var revisions: [SyncRevision] = []
        var heads: [SyncID: SyncID] = [:]
        /// Items with a delete record, in the order the zone took them. A record never leaves.
        var deleted: [SyncID] = []
        /// A revision before its parent, or a head before its revision.
        var orderViolations: [String] = []

        func revision(_ id: SyncID) -> SyncRevision? { revisions.first { $0.id == id } }
    }

    private(set) var zones: [SyncScope: Zone] = [:]
    /// The next this many batches fail whole, as when the network drops.
    var failNext = 0
    /// Records the service will not take, by record name, with the reason it gives. A batch that holds one is refused
    /// whole, as a CloudKit zone with `atomicByZone` does: the record answers with its reason and every other record
    /// answers `retry`, since the service says to send it again.
    var refusing: [String: String] = [:]
    /// How many batches were sent, taken or not.
    private(set) var batches = 0

    func zone(_ scope: SyncScope) -> Zone { zones[scope] ?? Zone() }

    /// Puts a revision in a zone and makes it the head, as work from another device does.
    func seed(_ revision: SyncRevision, in scope: SyncScope) {
        var zone = zone(scope)
        zone.revisions.append(revision)
        zone.heads[revision.item] = revision.id
        zones[scope] = zone
    }

    /// Takes one batch for a scope. One outcome for each record.
    func process(_ batch: SyncBatch, in scope: SyncScope) -> [SyncOutcome] {
        batches += 1
        guard batch.records.count <= SyncLimits.batchRecords else {
            return batch.records.map { _ in .refused("A batch holds at most \(SyncLimits.batchRecords) records.") }
        }
        if failNext > 0 {
            failNext -= 1
            return batch.records.map { _ in .retry }
        }
        if batch.records.contains(where: { refusing[$0.id] != nil }) {
            return batch.records.map { record in refusing[record.id].map { .refused($0) } ?? .retry }
        }
        var zone = zone(scope)
        var outcomes: [SyncOutcome] = []
        for record in batch.records {
            switch record {
            case .revision(let revision):
                if let parent = revision.parent, zone.revision(parent) == nil {
                    zone.orderViolations.append("\(record.id) arrived before its parent \(parent)")
                }
                if zone.revision(revision.id) == nil { zone.revisions.append(revision) }
                outcomes.append(.saved)
            case .head(let item, let revision, _):
                guard let named = zone.revision(revision) else {
                    zone.orderViolations.append("\(record.id) arrived before its revision \(revision)")
                    outcomes.append(.retry)
                    continue
                }
                if let held = zone.heads[item].flatMap(zone.revision), SyncRevision.precedes(named, held) {
                    outcomes.append(.serverHolds)
                } else {
                    zone.heads[item] = revision
                    outcomes.append(.saved)
                }
            case .deleted(let item):
                if !zone.deleted.contains(item) { zone.deleted.append(item) }
                outcomes.append(.saved)
            }
        }
        zones[scope] = zone
        return outcomes
    }

    /// Everything the zone took after the cursor: how many revisions and how many deletes the client has seen.
    func changes(in scope: SyncScope, after cursor: Data?) -> SyncChanges {
        let zone = zone(scope)
        let seen = (cursor.flatMap { String(data: $0, encoding: .utf8) } ?? "0,0").split(separator: ",").compactMap { Int($0) }
        let (revisions, deletes) = seen.count == 2 ? (seen[0], seen[1]) : (0, 0)
        return SyncChanges(
            revisions: Array(zone.revisions.dropFirst(revisions)), deleted: Array(zone.deleted.dropFirst(deletes)),
            serviceState: Data("\(zone.revisions.count),\(zone.deleted.count)".utf8))
    }

    func send(_ batch: SyncBatch, for session: SyncSession) async -> SyncReply {
        guard session.scope.account != nil else { return SyncReply(session: session, body: .unavailable) }
        return SyncReply(session: session, body: .sent(batch, process(batch, in: session.scope)))
    }

    func fetch(for session: SyncSession, since serviceState: Data?) async -> SyncReply {
        guard session.scope.account != nil else { return SyncReply(session: session, body: .unavailable) }
        return SyncReply(session: session, body: .fetched(changes(in: session.scope, after: serviceState)))
    }
}
#endif
