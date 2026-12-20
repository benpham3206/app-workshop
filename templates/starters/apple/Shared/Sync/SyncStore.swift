#if MODULE_SYNC_CLOUDKIT
import CryptoKit
import Foundation

/// What a file holds: one scope's state, and the installation that wrote it.
nonisolated struct SyncFile: Equatable, Sendable {
    var scope: SyncScope
    /// A token the app keeps where a backup does not carry it. A file with another token came from a backup.
    var installation: String
    var state: SyncState
}

/// A name the file form can carry. Used for the keys the build knows, so every other key is kept.
private nonisolated struct AnyKey: CodingKey {
    var stringValue: String
    var intValue: Int? { nil }
    init(_ name: String) { stringValue = name }
    init?(stringValue: String) { self.init(stringValue) }
    init?(intValue: Int) { nil }
}

extension SyncRevision: Codable {
    private static let known: Set<String> = ["id", "item", "parent", "counter", "writer", "content", "complete"]

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: AnyKey.self)
        id = try container.decode(SyncID.self, forKey: AnyKey("id"))
        item = try container.decode(SyncID.self, forKey: AnyKey("item"))
        parent = try container.decodeIfPresent(SyncID.self, forKey: AnyKey("parent"))
        counter = try container.decode(Int64.self, forKey: AnyKey("counter"))
        writer = try container.decode(SyncID.self, forKey: AnyKey("writer"))
        content = try container.decodeIfPresent(JSONValue.self, forKey: AnyKey("content")) ?? .null
        unknown = [:]
        for key in container.allKeys where !Self.known.contains(key.stringValue) {
            unknown[key.stringValue] = try container.decode(JSONValue.self, forKey: key)
        }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: AnyKey.self)
        for (name, value) in unknown where !Self.known.contains(name) { try container.encode(value, forKey: AnyKey(name)) }
        try container.encode(id, forKey: AnyKey("id"))
        try container.encode(item, forKey: AnyKey("item"))
        try container.encodeIfPresent(parent, forKey: AnyKey("parent"))
        try container.encode(counter, forKey: AnyKey("counter"))
        try container.encode(writer, forKey: AnyKey("writer"))
        try container.encode(content, forKey: AnyKey("content"))
    }
}

extension SyncFile: Codable {
    private static let known: Set<String> = [
        "version", "scope", "installation", "writer", "clock", "revisions", "complete", "heads", "deleted", "pending",
        "handedTo", "serviceState",
    ]

    /// The form on disk today. Raise `SyncStore.version` when a key changes its meaning.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: AnyKey.self)
        scope = try container.decode(SyncScope.self, forKey: AnyKey("scope"))
        installation = try container.decode(String.self, forKey: AnyKey("installation"))
        let writer = try container.decode(SyncID.self, forKey: AnyKey("writer"))
        let stored = try container.decode([SyncRevision].self, forKey: AnyKey("revisions"))
        let completeIDs = try container.decode([SyncID].self, forKey: AnyKey("complete"))
        let heads = try container.decode([String: SyncID].self, forKey: AnyKey("heads")).reduce(into: [SyncID: SyncID]()) { table, pair in
            if let item = SyncID(pair.key) { table[item] = pair.value }
        }
        let pending = try container.decode(SyncPending.self, forKey: AnyKey("pending"))
        let held = Set(stored.map(\.id))
        let complete = Set(completeIDs)
        guard complete.isSubset(of: held), heads.values.allSatisfy(complete.contains),
            pending.revisions.allSatisfy(held.contains), pending.heads.allSatisfy(held.contains)
        else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "The file names a revision it does not hold."))
        }
        var unknown: [String: JSONValue] = [:]
        for key in container.allKeys where !Self.known.contains(key.stringValue) {
            unknown[key.stringValue] = try container.decode(JSONValue.self, forKey: key)
        }
        let clock = max(try container.decode(Int64.self, forKey: AnyKey("clock")), stored.map(\.counter).max() ?? 0)
        state = SyncState(
            writer: writer, clock: clock, revisions: stored, complete: complete, heads: heads,
            deleted: Set(try container.decode([SyncID].self, forKey: AnyKey("deleted"))), pending: pending,
            handedTo: try container.decodeIfPresent([String].self, forKey: AnyKey("handedTo")) ?? [],
            serviceState: try container.decodeIfPresent(Data.self, forKey: AnyKey("serviceState")), unknown: unknown)
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: AnyKey.self)
        for (name, value) in state.unknown where !Self.known.contains(name) { try container.encode(value, forKey: AnyKey(name)) }
        try container.encode(SyncStore.version, forKey: AnyKey("version"))
        try container.encode(scope, forKey: AnyKey("scope"))
        try container.encode(installation, forKey: AnyKey("installation"))
        try container.encode(state.writer, forKey: AnyKey("writer"))
        try container.encode(state.clock, forKey: AnyKey("clock"))
        try container.encode(state.revisions.values.sorted(by: SyncRevision.precedes), forKey: AnyKey("revisions"))
        try container.encode(state.complete.sorted(), forKey: AnyKey("complete"))
        try container.encode(Dictionary(uniqueKeysWithValues: state.heads.map { ($0.key.text, $0.value) }), forKey: AnyKey("heads"))
        try container.encode(state.deleted.sorted(), forKey: AnyKey("deleted"))
        try container.encode(state.pending, forKey: AnyKey("pending"))
        if !state.handedTo.isEmpty { try container.encode(state.handedTo, forKey: AnyKey("handedTo")) }
        try container.encodeIfPresent(state.serviceState, forKey: AnyKey("serviceState"))
    }
}

/// One scope's file. One write saves an edit, the head it makes, and the pending work to send them, so a stop
/// before or after leaves the old file or the new one, whole. `VersionedFile` holds the rest: an older form is
/// upgraded, a newer build's file stays byte for byte, and one that cannot be parsed is set aside.
nonisolated struct SyncStore: Sendable {
    /// The version of the file form. Raise it when a key changes its meaning, and add the step from the old one.
    static let version = 1

    let url: URL
    let scope: SyncScope
    let installation: String
    /// A background fetch writes while the device is locked, so the class is the one that opens after the first unlock.
    var protection: Data.WritingOptions = .completeFileProtectionUntilFirstUserAuthentication
    var steps = VersionedFile.Steps()

    enum Loaded: Equatable {
        case missing
        case file(SyncFile)
        /// A newer build wrote it. What this build can read is here, for reading only. The file stays as it is.
        case newer(SyncFile?)
        /// It cannot be read now, such as before the device is unlocked.
        case locked
        /// It was not this scope's file, or not this format, and has been set aside.
        case broken(String)
    }

    /// The file name for a scope: a hash of its three parts, so an account name never appears in a path.
    static func fileName(for scope: SyncScope) -> String {
        let parts = [scope.environment, scope.container, scope.account ?? ""]
        let text = parts.map { "\($0.utf8.count):\($0)" }.joined(separator: "|") + (scope.account == nil ? "|device" : "|account")
        return "sync-" + SHA256.hash(data: Data(text.utf8)).map { ($0 < 16 ? "0" : "") + String($0, radix: 16) }.joined() + ".json"
    }

    private var versioned: VersionedFile {
        VersionedFile(url: url, version: Self.version, protection: protection, upgrades: [], steps: steps)
    }

    private func decode(_ data: Data) throws -> SyncFile {
        let file = try JSONDecoder().decode(SyncFile.self, from: data)
        guard file.scope == scope else { throw CocoaError(.propertyListReadCorrupt) }
        return file
    }

    func load() -> Loaded {
        switch versioned.read(decode) {
        case .missing: .missing
        case .value(let file): .file(file)
        case .locked: .locked
        case .broken(let error): .broken(error.localizedDescription)
        case .newer:
            .newer((try? steps.read(url)).flatMap { try? decode($0) })
        }
    }

    /// Writes the whole state in one step. A failure comes back to the caller, and the file stays as it was.
    func save(_ state: SyncState) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        try versioned.write(encoder.encode(SyncFile(scope: scope, installation: installation, state: state)))
    }

    /// Removes the file and the copies beside it. False when one is still there.
    @discardableResult
    func erase() -> Bool {
        var removed = true
        for file in versioned.all {
            do {
                try FileManager.default.removeItem(at: file)
            } catch CocoaError.fileNoSuchFile {
                // Nothing was saved there.
            } catch {
                removed = false
            }
        }
        return removed
    }
}

/// Where the stores are and what they share: a folder, this installation's token, and a source of writer ids.
nonisolated struct SyncFiles: Sendable {
    var folder: URL
    var installation: String
    /// A fresh writer id for a new store, or for one that came back from a backup.
    var newWriter: @Sendable () -> SyncID
    var protection: Data.WritingOptions = .completeFileProtectionUntilFirstUserAuthentication
    var steps = VersionedFile.Steps()

    func store(for scope: SyncScope) -> SyncStore {
        SyncStore(
            url: folder.appending(path: SyncStore.fileName(for: scope)), scope: scope, installation: installation,
            protection: protection, steps: steps)
    }
}
#endif
