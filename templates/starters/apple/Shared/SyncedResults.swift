#if MODULE_SYNC_CLOUDKIT
import Foundation
import os

/// The results of the first task, kept in the sync store: the device's own scope in `Sync/`, with no account. An app that
/// chose the sync option keeps them here, and `EntryStore` is what it reads once, to move the results in.
///
/// This is the first use of the sync core, and it sends nothing. The core's files name no account and no service, and a
/// delete here removes the words (`SyncState.discard`), because nothing was ever sent from this scope.
///
/// **The move.** At the first launch, every result of `entries.json` goes into the store in one write, and only then do
/// `entries.json` and its copy go. A stop at any point repeats the move: a result is skipped when the store holds its id,
/// live or deleted, so nothing is copied twice and nothing the person deleted comes back. A file from a newer version, or one
/// that cannot be read now, stays where it is, and the screen says what it says without sync. A broken file is set aside by
/// `EntryStore`, and its copy is kept.
///
/// **A save that fails** is not lost. The caller offers the same `old` list with the next change, so what could not be
/// written goes in with that change, in one write.
///
/// **What a result looks like.** The item id is the result's UUID in lower case, and the content is an object with `type`
/// `result`, `title`, and `created`. `created` is the number of seconds since 2001-01-01T00:00:00Z. That is the `Double` a
/// Swift `Date` holds, so it round trips unchanged, and JavaScript reads the same number as `978307200000 + created * 1000`
/// milliseconds. Keys another build wrote into the content stay when this build edits the result.
///
/// **Order.** Newest first by `created`, then by id, whatever order the results arrived in.
final class SyncedResults: ResultsStore {
    /// The device's own scope. A fixed name, so a build for development and one for production read the same results.
    /// The adapter that adds accounts decides how the work made here moves to one.
    static let scope = SyncScope(environment: "device", container: "results", account: nil)

    static let standard = SyncedResults()

    /// What a test replaces, to stop or refuse any step.
    struct Steps {
        var files = VersionedFile.Steps()
        /// Removes files and folders. False when one is still there.
        var remove: ([URL]) -> Bool = Storage.remove
        /// Keeps a file out of backups.
        var exclude: (URL) throws -> Void = SyncToken.excludeFromBackup
    }

    private struct Unavailable: Error {}

    private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "app", category: "entry-store")

    private let storage: Storage
    private let steps: Steps
    private let newWriter: @Sendable () -> SyncID
    private let newRevision: () -> SyncID
    private let newToken: () -> String
    private var coordinator: SyncCoordinator?
    /// The results `entries.json` holds that the store does not hold yet.
    private var unmoved: [Entry]?
    /// Whether `entries.json` or its copy is still there, to remove when a write works.
    private var oldFileRemains = false

    init(
        storage: Storage = .standard, steps: Steps = Steps(),
        newWriter: @escaping @Sendable () -> SyncID = { SyncID("w-" + UUID().uuidString.lowercased())! },
        newRevision: @escaping () -> SyncID = { SyncID(UUID().uuidString.lowercased())! },
        newToken: @escaping () -> String = { UUID().uuidString.lowercased() }
    ) {
        self.storage = storage
        self.steps = steps
        self.newWriter = newWriter
        self.newRevision = newRevision
        self.newToken = newToken
    }

    private var folder: URL { storage.url(Store.sync.folder!) }

    private var protection: Data.WritingOptions { Store.sync.protection?.writingOptions ?? [] }

    /// The old file, read with the same steps as the store.
    private var old: EntryStore {
        var old = EntryStore(file: storage.url(Store.results.file!))
        old.steps = steps.files
        return old
    }

    private var oldNames: [URL] {
        [Store.results.file!, VersionedFile.nextName(Store.results.file!)].map(storage.url)
    }

    // MARK: ResultsStore

    func load() -> EntryStore.Loaded {
        switch old.load() {
        case .newer: return .newer
        case .locked: return .locked
        case .entries(let held):
            oldFileRemains = oldNames.contains { FileManager.default.fileExists(atPath: $0.path(percentEncoded: false)) }
            unmoved = oldFileRemains ? held : nil
        }
        switch open() {
        case .newer: return .newer
        case .locked: return .locked
        case .failed: return .entries(onDisk())
        case .ready: break
        }
        do {
            try write(from: [], to: [])
        } catch {
            Self.log.error("Move entries failed. \(error.localizedDescription, privacy: .private)")
            return .entries(onDisk())
        }
        return .entries(coordinator.map { Self.results(in: $0.state) } ?? [])
    }

    /// What the files hold, for a launch where the store cannot be opened or written to now, such as a full disk that
    /// refuses a new token: the store's results and those of the old file that it lacks, read with no write. The
    /// screen shows them, so a person with results never sees an empty list, and the next change is owed until a write
    /// works.
    private func onDisk() -> [Entry] {
        Self.readout(storage: storage, steps: steps.files).entries ?? unmoved ?? []
    }

    func save(from old: [Entry], to new: [Entry]) -> Bool {
        do {
            guard open() == .ready else { throw Unavailable() }
            try write(from: old, to: new)
            return true
        } catch {
            Self.log.error("Save entries failed. \(error.localizedDescription, privacy: .private)")
            return false
        }
    }

    func erase() -> Bool {
        // The next result starts a store under a new token and a new writer.
        coordinator = nil
        unmoved = nil
        oldFileRemains = false
        return steps.remove(Store.results.files.map(storage.url) + [folder])
    }

    // MARK: Opening

    private enum Opened { case ready, newer, locked, failed }

    private func open() -> Opened {
        if coordinator != nil { return .ready }
        do {
            let token = try SyncToken.load(
                in: folder, protection: protection, steps: steps.files, exclude: steps.exclude, make: newToken)
            let files = SyncFiles(
                folder: folder, installation: token, newWriter: newWriter, protection: protection, steps: steps.files)
            var opened = try SyncCoordinator(files: files, scope: Self.scope)
            // A file that could not be parsed was set aside, and the scope starts again. Open the new one.
            if case .setAside = opened.status { try opened.reopen() }
            switch opened.status {
            case .ready:
                coordinator = opened
                return .ready
            case .readOnly: return .newer
            case .locked: return .locked
            case .setAside: return .failed
            }
        } catch is SyncToken.Unreadable {
            return .locked
        } catch {
            Self.log.error("Open entries failed. \(error.localizedDescription, privacy: .private)")
            return .failed
        }
    }

    // MARK: Writing

    /// Brings the store up to date in one write: the results of the old file it does not hold, then what the screen
    /// removed, added, or changed between `old` and `new`. Throws when nothing was written.
    private func write(from old: [Entry], to new: [Entry]) throws {
        guard var opened = coordinator else { throw Unavailable() }
        let held = opened.state
        let moving = (unmoved ?? []).filter { !held.knows(Self.item($0)) }
        let before = Dictionary(old.map { (Self.item($0), $0) }, uniquingKeysWith: { _, last in last })
        let after = Dictionary(new.map { (Self.item($0), $0) }, uniquingKeysWith: { _, last in last })
        let moved = Set(moving.map(Self.item))
        // What the screen removed is what `old` holds and `new` does not. Nothing is worked out from the store.
        let removed = before.keys.filter { after[$0] == nil && (held.knows($0) || moved.contains($0)) }.sorted()
        let changed = new.filter { before[Self.item($0)] != $0 }
        if !moving.isEmpty || !removed.isEmpty || !changed.isEmpty {
            try opened.commit { state in
                for entry in moving {
                    try state.save(item: Self.item(entry), revision: newRevision(), content: Self.content(of: entry, over: nil))
                }
                for item in removed { try state.discard(item: item, in: Self.scope) }
                for entry in changed {
                    let item = Self.item(entry)
                    try state.save(item: item, revision: newRevision(), content: Self.content(of: entry, over: state.head(of: item)?.content))
                }
            }
            coordinator = opened
        }
        unmoved = nil
        retireOldFile()
    }

    /// Removes `entries.json` and its copy once the store holds what they held. A copy set aside because it could not be
    /// read stays, with what the person might still recover from it.
    private func retireOldFile() {
        guard oldFileRemains else { return }
        oldFileRemains = !steps.remove(oldNames)
    }

    // MARK: What a result looks like in a revision

    /// The item id of a result: its UUID in lower case, which is an id of the core.
    static func item(_ entry: Entry) -> SyncID { SyncID(entry.id.uuidString.lowercased())! }

    static func content(of entry: Entry, over held: JSONValue?) -> JSONValue {
        var object: [String: JSONValue] = [:]
        if case .object(let kept)? = held { object = kept }
        object["type"] = .string("result")
        object["title"] = .string(entry.title)
        let seconds = entry.created.timeIntervalSinceReferenceDate
        object["created"] = seconds.rounded() == seconds && abs(seconds) < 9e15 ? .integer(Int64(seconds)) : .number(seconds)
        return .object(object)
    }

    /// The result a head holds, or nil for an item that is not a result of this form. Such an item stays in the file.
    static func result(item: SyncID, content: JSONValue) -> Entry? {
        guard let id = UUID(uuidString: item.text), case .object(let fields) = content, case .string("result")? = fields["type"],
            case .string(let title)? = fields["title"]
        else { return nil }
        let seconds: Double
        switch fields["created"] {
        case .integer(let value)?: seconds = Double(value)
        case .number(let value)?: seconds = value
        default: return nil
        }
        return Entry(id: id, title: title, created: Date(timeIntervalSinceReferenceDate: seconds))
    }

    /// The results in a state, newest first by `created` and then by id, so the order never depends on how they arrived.
    static func results(in state: SyncState) -> [Entry] {
        ordered(
            state.heads.compactMap { item, revision in
                state.revisions[revision].flatMap { result(item: item, content: $0.content) }
            })
    }

    static func ordered(_ entries: [Entry]) -> [Entry] {
        // Spelled out: the same sort written as one chained expression took 1.9 s to type-check (Xcode 27.3).
        let keyed: [(entry: Entry, item: SyncID)] = entries.map { ($0, item($0)) }
        return keyed.sorted { (left, right) -> Bool in
            guard left.entry.created == right.entry.created else { return left.entry.created > right.entry.created }
            return left.item < right.item
        }.map(\.entry)
    }

    // MARK: Reading without writing

    /// What an export reads. Nothing here creates a store or moves a result.
    struct Readout {
        /// Nil when no file this build can read holds results.
        var entries: [Entry]?
        /// Files this build cannot turn into results, by name from Application Support, and why.
        var unread: [(name: String, why: String)] = []
        var isLocked = false
    }

    /// The results as an export holds them: the store's, and any the old file holds that the store does not, which a move
    /// would add. A file this build cannot read is named in `unread`.
    static func readout(storage: Storage, steps: VersionedFile.Steps = VersionedFile.Steps()) -> Readout {
        var found = Readout()
        var oldFile = EntryStore(file: storage.url(Store.results.file!))
        oldFile.steps = steps
        var held: [Entry]?
        switch oldFile.load() {
        case .entries(let entries): held = entries
        case .newer: found.unread.append((Store.results.file!, "A newer version of the app saved it."))
        case .locked: found.isLocked = true
        }
        let folder = Store.sync.folder!
        let name = SyncStore.fileName(for: scope)
        var store = SyncStore(url: storage.url(folder + "/" + name), scope: scope, installation: "")
        store.steps = steps
        var known: SyncState?
        var storeIsNewer = false
        switch store.load() {
        case .file(let file): known = file.state
        case .newer:
            storeIsNewer = true
            found.unread.append((folder + "/" + name, "A newer version of the app saved it."))
        case .locked: found.isLocked = true
        case .missing, .broken: break  // A file set aside is listed with the rest of the folder.
        }
        // A newer store may hold results this build cannot see, so an old file that is not there says nothing about them.
        let oldFileIsThere = [Store.results.file!, VersionedFile.nextName(Store.results.file!)].contains {
            FileManager.default.fileExists(atPath: storage.url($0).path(percentEncoded: false))
        }
        if known != nil || (held != nil && (!storeIsNewer || oldFileIsThere)) {
            // What a move would add: the old file's results that the store does not hold, live or deleted.
            let fromOld = (held ?? []).filter { !(known?.knows(item($0)) ?? false) }
            found.entries = ordered((known.map(results(in:)) ?? []) + fromOld)
        }
        let listed = Set(found.unread.map(\.name))
        let names = (try? FileManager.default.contentsOfDirectory(atPath: storage.url(folder).path(percentEncoded: false))) ?? []
        for file in names.sorted() where file != Store.installationToken && !(file == name && known != nil) && !listed.contains(folder + "/" + file) {
            found.unread.append((folder + "/" + file, "The app could not read it."))
        }
        return found
    }
}
#endif
