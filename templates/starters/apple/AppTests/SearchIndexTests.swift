#if MODULE_APP_INTENTS
import Foundation
import Testing
import os

@testable import {{TEST_HOST_NAME}}

/// The system's copy of the results follows the app's: nothing is offered until the switch is on, and a deleted
/// result, the switch going off, and Erase Everything each empty what they should.
///
/// The stand-in below holds what it was told to hold and keeps every call, so each test can ask what the index
/// contains after each step. It is not Spotlight: Apple says "Spotlight indexing depends on device behavior that
/// doesn't always match Simulator", so what Spotlight lists, and when it drops a removed result, is for a device.
/// A folder that lives in memory, so a test of what the app saves does not depend on the machine's file protection.
/// A file written with `completeFileProtectionUnlessOpen` could not be read back on the Mac this was written on.
nonisolated final class MemoryDisk: @unchecked Sendable {
    private let lock = NSLock()
    private var files: [URL: Data] = [:]

    func data(_ url: URL) -> Data? { lock.withLock { files[url] } }

    func set(_ data: Data, at url: URL) { lock.withLock { files[url] = data } }

    /// The names of the files it holds.
    var names: [String] { lock.withLock { files.keys.map(\.lastPathComponent).sorted() } }

    /// The steps `VersionedFile` takes, done in memory.
    var steps: VersionedFile.Steps {
        VersionedFile.Steps(
            write: { data, url, _ in self.set(data, at: url) },
            read: { url in
                guard let data = self.data(url) else { throw CocoaError(.fileReadNoSuchFile) }
                return data
            },
            rename: { from, to in
                try self.lock.withLock {
                    guard let data = self.files.removeValue(forKey: from) else { throw POSIXError(.ENOENT) }
                    self.files[to] = data
                }
            })
    }

    /// A results store that keeps its file here.
    func store() -> EntryStore {
        EntryStore(file: URL.temporaryDirectory.appending(path: "memory-\(UUID().uuidString)/entries.json"), steps: steps)
    }
}

struct SearchIndexTests {
    struct Unconfirmed: Error {}

    /// An index that remembers what it holds and what it was asked, and can refuse or wait on request.
    final class RecordingIndex: SearchIndexing {
        enum Call: Equatable {
            case add([Entry.ID])
            case remove([Entry.ID])
            case removeAll
        }

        private(set) var calls: [Call] = []
        private(set) var held: Set<Entry.ID> = []
        var isAvailable = true
        /// While true, every request throws, as when the system does not confirm.
        var refuses = false

        func add(_ entries: [Entry]) async throws {
            calls.append(.add(entries.map(\.id)))
            if refuses { throw Unconfirmed() }
            held.formUnion(entries.map(\.id))
        }

        func remove(_ ids: [Entry.ID]) async throws {
            calls.append(.remove(ids))
            if refuses { throw Unconfirmed() }
            held.subtract(ids)
        }

        func removeAll() async throws {
            calls.append(.removeAll)
            if refuses { throw Unconfirmed() }
            held = []
        }

        static let turns = 100_000

        var adds: [Call] { calls.filter { if case .add = $0 { true } else { false } } }
    }

    /// The wait before a retry, which runs when the test fires it.
    final class Clock {
        private var waiting: [CheckedContinuation<Void, Never>] = []
        var isWaiting: Bool { !waiting.isEmpty }

        func wait(_ delay: Duration) async {
            // A test that never fires still ends: after ten seconds of real time the wait is over.
            Task {
                try? await Task.sleep(for: .seconds(10))
                fire()
            }
            await withCheckedContinuation { waiting.append($0) }
        }

        func fire() {
            let ready = waiting
            waiting = []
            for continuation in ready { continuation.resume() }
        }

        /// Gives the app's own tasks turns until a retry is waiting, and gives up after a fixed number of them.
        func untilWaiting() async {
            var turns = 0
            while !isWaiting, turns < RecordingIndex.turns, !Task.isCancelled {
                turns += 1
                await Task.yield()
            }
        }
    }

    /// A task, a stand-in index, and storage of its own, joined the way `AppMain` joins the real ones.
    struct Rig {
        let storage: Storage
        let reports: CrashReports
        let system = RecordingIndex()
        let clock = Clock()
        let task: FirstTask
        let index: ResultsIndex
        let saved: [Entry]

        init(entries: [Entry]? = nil, task: FirstTask? = nil, storage: Storage? = nil, switchedOn: Bool = false) throws {
            let support = URL.temporaryDirectory.appending(path: "search-index-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
            let suite = "search-index-\(UUID().uuidString)"
            self.storage = storage ?? Storage(support: support, suite: suite)
            reports = CrashReports(folder: support.appending(path: Store.crashReports.folder!), suite: suite) { _, _ in }
            saved = entries ?? [Entry(title: "Alpha"), Entry(title: "Beta")]
            self.task = task ?? FirstTask(sampleEntries: saved) { "Gamma" }
            if switchedOn { self.storage.defaults.set(true, forKey: Store.Key.searchIndexOn) }
            let clock = clock
            index = ResultsIndex(index: system, storage: self.storage, retryDelay: .seconds(30)) { await clock.wait($0) }
        }

        /// Starts following, as launch does, and lets the first pass finish.
        func launch() async {
            index.follow(task)
            await index.settled()
        }

        /// What Erase Everything is given: the stand-ins and this rig's own folder, never the app's real files.
        var holdings: Holdings { Holdings(task: task, storage: storage, crashReports: reports, searchIndex: index) }

        var ids: Set<Entry.ID> { Set(task.entries.map(\.id)) }
        var isUnconfirmed: Bool { storage.defaults.bool(forKey: Store.Key.searchIndexUnconfirmed) }
    }

    @Test func eraseEverythingEmptiesTheIndexAndForgetsTheSwitch() async throws {
        let rig = try Rig()
        await rig.launch()
        rig.index.set(true)
        await rig.index.idle()
        #expect(!rig.system.held.isEmpty)

        let eraser = Eraser()
        await eraser.erase(rig.holdings)

        #expect(eraser.phase == .idle)
        #expect(rig.system.held.isEmpty)
        #expect(rig.task.entries.isEmpty)
        #expect(!rig.index.isOn)
        for key in Store.searchIndex.keys { #expect(rig.storage.defaults.object(forKey: key) == nil) }
    }

    // MARK: The chart
}
#endif
