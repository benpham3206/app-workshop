#if MODULE_SYNC_CLOUDKIT
import Foundation

/// Where a store, a queue, and a session belong: one environment, one container, one account.
/// Work made with no account has no account here, and belongs to the device.
nonisolated struct SyncScope: Hashable, Codable, Sendable {
    /// CloudKit keeps development and production data apart, and so does the app.
    var environment: String
    var container: String
    var account: String?

    var signedOut: SyncScope { SyncScope(environment: environment, container: container, account: nil) }
}

/// One stretch in which one scope is open. A reply belongs to the session that asked, not to the account.
/// Two stretches with the same account have different numbers.
nonisolated struct SyncSession: Hashable, Sendable {
    var scope: SyncScope
    var number: Int
}

/// A record as the service holds it. Its name is stable, so sending it twice changes nothing.
nonisolated enum SyncRecord: Equatable, Sendable {
    case revision(SyncRevision)
    /// The greatest revision of an item that this device made, with every pending head it stands for.
    case head(item: SyncID, revision: SyncID, covers: [SyncID])
    case deleted(item: SyncID)

    /// The record name: at most 255 ASCII characters, as CloudKit asks.
    var id: String {
        switch self {
        case .revision(let revision): Self.name(revision: revision.id)
        case .head(let item, _, _): Self.name(headOf: item)
        case .deleted(let item): Self.name(deleted: item)
        }
    }

    static func name(revision: SyncID) -> String { "revision.\(revision)" }
    static func name(headOf item: SyncID) -> String { "head.\(item)" }
    static func name(deleted item: SyncID) -> String { "deleted.\(item)" }
}

/// Records to send in one request. A service takes the whole batch or none of it, so a revision can
/// travel with its parent and a head with its revision. Within a batch, content comes first.
nonisolated struct SyncBatch: Equatable, Sendable {
    var records: [SyncRecord]
}

/// What the service said about one record.
nonisolated enum SyncOutcome: Equatable, Sendable {
    /// The service holds it now, or already held it. Revisions never change, so a repeat is saved.
    case saved
    /// For a head: the service already holds a head at least as great, and kept it.
    case serverHolds
    /// A network error, a busy service, a full quota: send it again later.
    case retry
    /// The service will not take this record as it is. The core sets it aside with this reason and sends it again
    /// only after a new edit of its item or when the caller asks. Everything else in the queue goes on.
    case refused(String)
}

nonisolated struct SyncRefused: Equatable, Sendable {
    var record: String
    var reason: String
}

nonisolated struct SyncApplied: Equatable, Sendable {
    var sent = 0
    var kept = 0
    var refused: [SyncRefused] = []
}

/// What a fetch brought.
nonisolated struct SyncChanges: Equatable, Sendable {
    var revisions: [SyncRevision] = []
    var deleted: [SyncID] = []
    /// The service's state after this fetch, kept whole.
    var serviceState: Data?
}

/// A request goes out with the session that made it.
nonisolated struct SyncRequest: Equatable, Sendable {
    var session: SyncSession
    var batch: SyncBatch
}

/// A reply comes back with the session of its request. It can arrive late, twice, or after another account signed in.
nonisolated struct SyncReply: Equatable, Sendable {
    enum Body: Equatable, Sendable {
        case sent(SyncBatch, [SyncOutcome])
        case fetched(SyncChanges)
        /// No account, no network, or iCloud off. Nothing changes.
        case unavailable
    }

    var session: SyncSession
    var body: Body
}

/// What an adapter implements, and what a fake implements in the tests. CKSyncEngine's own events map onto it:
/// `nextRecordZoneChangeBatch` takes `SyncCoordinator.request()`, `sentRecordZoneChanges` becomes a `.sent` reply,
/// `fetchedRecordZoneChanges` a `.fetched` reply, `stateUpdate` fills `SyncChanges.serviceState`, and `accountChange`
/// calls `SyncCoordinator.change(to:)`. The adapter hands `SyncCoordinator.apply(_:)` each reply, and the coordinator
/// drops one that belongs to an earlier session.
nonisolated protocol SyncService: Sendable {
    /// Sends the batch for the session. One outcome for each record, in order.
    func send(_ batch: SyncBatch, for session: SyncSession) async -> SyncReply
    /// Fetches what changed in the session's zone since the service state it kept.
    func fetch(for session: SyncSession, since serviceState: Data?) async -> SyncReply
}
#endif
