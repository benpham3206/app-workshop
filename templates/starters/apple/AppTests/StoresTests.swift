import Foundation
import Testing
import os

@testable import {{TEST_HOST_NAME}}

/// Saved results outlive an update: each shipped version opens, a newer one is left alone, and an
/// upgrade stopped at any step loses nothing.
@Suite(.needsAnUnlockedScreen)
struct StoresTests {
    /// Version 1, byte for byte as app-workshop 0.2.1 wrote it.
    static let versionOne = Data(
        #"[{"created":800000060,"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","title":"It works."},{"created":800000000,"title":"東京湾 \"second\" result","id":"3F2504E0-4F89-11D3-9A0C-0305E82C3301"}]"#
            .utf8)
    /// Version 2, as this build writes the same two results. When this stops matching, the form has
    /// changed: raise `Store.results.version`, add the step, and add the new fixture beside this one.
    static let versionTwo = Data(
        #"{"entries":[{"created":800000060,"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","title":"It works."},{"created":800000000,"id":"3F2504E0-4F89-11D3-9A0C-0305E82C3301","title":"東京湾 \"second\" result"}],"version":2}"#
            .utf8)

    static let entries = [
        Entry(
            id: UUID(uuidString: "6F9619FF-8B86-D011-B42D-00C04FC964FF")!, title: "It works.",
            created: Date(timeIntervalSinceReferenceDate: 800_000_060)),
        Entry(
            id: UUID(uuidString: "3F2504E0-4F89-11D3-9A0C-0305E82C3301")!, title: "東京湾 \"second\" result",
            created: Date(timeIntervalSinceReferenceDate: 800_000_000)),
    ]

    /// A store in a folder of its own that already holds `data`.
    private func store(holding data: Data) throws -> EntryStore {
        let folder = URL.temporaryDirectory.appending(path: "stores-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: "entries.json")
        try data.write(to: file)
        return EntryStore(file: file)
    }

    private func version(on disk: EntryStore) throws -> Int {
        try VersionedFile.version(of: Data(contentsOf: disk.file))
    }

    @Test func aFileVersionOneWroteOpensWithEveryResult() throws {
        let store = try store(holding: Self.versionOne)

        let task = FirstTask(store: store)

        #expect(task.entries == Self.entries)
        #expect(task.stored == .readable)
        #expect(try version(on: store) == 2)
        #expect(store.load() == .entries(Self.entries))
    }

    @Test func versionTwoOpensAndIsStillHowThisBuildWrites() throws {
        let store = try store(holding: Self.versionTwo)
        #expect(store.load() == .entries(Self.entries))

        store.save(Self.entries)

        #expect(try Data(contentsOf: store.file) == Self.versionTwo)
        #expect(Store.results.version == 2)
    }

    @Test func aNewerVersionsFileIsKeptByteForByte() async throws {
        let newer = Data(#"{"version":3,"entries":[{"title":"kept","colour":"red"}],"folders":[]}"#.utf8)
        let store = try store(holding: newer)

        let task = FirstTask(store: store) { "new" }
        #expect(task.stored == .newer)
        #expect(!task.canStart)
        await task.start().value
        #expect(task.entries.isEmpty)
        store.save(Self.entries)

        #expect(try Data(contentsOf: store.file) == newer)
        #expect(try FileManager.default.contentsOfDirectory(atPath: store.file.deletingLastPathComponent().path(percentEncoded: false)) == ["entries.json"])
    }

    @Test func resultsThatCannotBeReadYetAreNeverWrittenOver() async throws {
        let store = try store(holding: Self.versionTwo)
        let locked = OSAllocatedUnfairLock(initialState: true)
        let real = VersionedFile.Steps()
        var closed = store
        closed.steps.read = { url in
            if locked.withLock({ $0 }) { throw CocoaError(.fileReadNoPermission) }
            return try real.read(url)
        }

        let task = FirstTask(store: closed) { "new" }
        #expect(task.stored == .locked)
        #expect(!task.canStart)
        await task.start().value
        #expect(task.entries.isEmpty)
        #expect(try Data(contentsOf: store.file) == Self.versionTwo)

        locked.withLock { $0 = false }
        task.reload()

        #expect(task.stored == .readable)
        #expect(task.entries == Self.entries)
    }

    /// Where an upgrade can be cut off: around its write, its read back, and its rename.
    nonisolated enum Cut: CaseIterable {
        case beforeWrite, duringWrite, afterWrite, beforeReadBack, wrongReadBack, beforeRename, afterRename
    }

    private nonisolated struct Stopped: Error {}

    private func steps(stoppedAt cut: Cut) -> VersionedFile.Steps {
        let real = VersionedFile.Steps()
        let next = VersionedFile.nextName("entries.json")
        var steps = real
        switch cut {
        case .beforeWrite, .duringWrite, .afterWrite:
            steps.write = { data, url, options in
                guard url.lastPathComponent == next else { return try real.write(data, url, options) }
                if cut == .duringWrite { try real.write(data.prefix(data.count / 2), url, options) }
                if cut == .afterWrite { try real.write(data, url, options) }
                throw Stopped()
            }
        case .beforeReadBack, .wrongReadBack:
            steps.read = { url in
                guard url.lastPathComponent == next else { return try real.read(url) }
                if cut == .wrongReadBack { return Data("half a fi".utf8) }
                throw Stopped()
            }
        case .beforeRename, .afterRename:
            steps.rename = { from, to in
                if cut == .afterRename { try real.rename(from, to) }
                throw Stopped()
            }
        }
        return steps
    }

    @Test(arguments: Cut.allCases) func anUpgradeStoppedAtAnyStepLosesNothing(_ cut: Cut) throws {
        let store = try store(holding: Self.versionOne)
        var stopped = store
        stopped.steps = steps(stoppedAt: cut)

        // The run that was cut off still shows every result, and so does the next launch.
        #expect(stopped.load() == .entries(Self.entries))
        let after = try Data(contentsOf: store.file)
        #expect(after == Self.versionOne || cut == .afterRename)
        #expect(store.load() == .entries(Self.entries))
        #expect(try version(on: store) == 2)
    }

    // MARK: A file that cannot be read keeps the one before it

    /// Writes `bytes` where the results go, as a file the app cannot parse, and opens the store so it is set aside.
    private func breakTheFile(_ store: EntryStore, with bytes: String) throws {
        try Data(bytes.utf8).write(to: store.file)
        _ = store.load()
    }

    private func aside(_ store: EntryStore, _ copy: Int) -> URL {
        store.file.deletingLastPathComponent().appending(path: VersionedFile.asideName(store.file.lastPathComponent, copy: copy))
    }

    @Test func aSecondUnreadableFileIsKeptBesideTheFirstAndNeverReplacesIt() throws {
        let store = try store(holding: Data("one".utf8))
        _ = store.load()
        try breakTheFile(store, with: "two")
        try breakTheFile(store, with: "three")

        #expect(try Data(contentsOf: aside(store, 1)) == Data("one".utf8))
        #expect(try Data(contentsOf: aside(store, 2)) == Data("two".utf8))
        #expect(try Data(contentsOf: aside(store, 3)) == Data("three".utf8))
        #expect(!FileManager.default.fileExists(atPath: store.file.path(percentEncoded: false)))
    }

    @Test func theFirstCopyKeepsTheNameItAlwaysHad() {
        #expect(VersionedFile.asideName("entries.json") == "entries.unreadable.json")
        #expect(VersionedFile.asideName("entries.json", copy: 1) == "entries.unreadable.json")
        #expect(VersionedFile.asideName("entries.json", copy: 2) == "entries.unreadable-2.json")
    }

    @Test func theCopiesStopAtTheLimitAndOnlyTheNewestIsReplacedPastIt() throws {
        let store = try store(holding: Data("1".utf8))
        _ = store.load()
        for number in 2...(VersionedFile.asideLimit + 3) { try breakTheFile(store, with: "\(number)") }

        let kept = try FileManager.default.contentsOfDirectory(atPath: store.file.deletingLastPathComponent().path(percentEncoded: false))
        #expect(kept.filter { $0.contains("unreadable") }.count == VersionedFile.asideLimit)
        // The oldest copies stay, so a break that repeats at every launch cannot push the first one out.
        for copy in 1..<VersionedFile.asideLimit {
            #expect(try Data(contentsOf: aside(store, copy)) == Data("\(copy)".utf8))
        }
        #expect(try Data(contentsOf: aside(store, VersionedFile.asideLimit)) == Data("\(VersionedFile.asideLimit + 3)".utf8))
    }

    @Test func everyCopyIsNamedByTheStoreSoErasingAndExportingReachEachOne() {
        let names = Store.results.files
        for copy in 1...VersionedFile.asideLimit {
            #expect(names.contains(VersionedFile.asideName("entries.json", copy: copy)), "copy \(copy)")
        }
        #expect(names.contains(VersionedFile.nextName("entries.json")))
        #expect(names.contains("entries.json"))
    }

    // MARK: A newer file is protected by reading first, not by what a write finds

    /// A store whose reads fail while `closed` holds, as when the device is locked, and whose writes land.
    private func store(holding data: Data, closed: OSAllocatedUnfairLock<Bool>) throws -> EntryStore {
        var store = try store(holding: data)
        let real = store.steps
        store.steps.read = { url in
            if closed.withLock({ $0 }) { throw CocoaError(.fileReadNoPermission) }
            return try real.read(url)
        }
        return store
    }

    @Test func aResultThatArrivesWhileTheDeviceIsLockedIsStillWritten() async throws {
        let closed = OSAllocatedUnfairLock(initialState: false)
        let store = try store(holding: Self.versionTwo, closed: closed)
        let task = FirstTask(store: store) { "late" }
        #expect(task.stored == .readable)

        closed.withLock { $0 = true }  // The device locks: reading is closed and writing is open.
        await task.start().value

        closed.withLock { $0 = false }
        #expect(store.load() == .entries(task.entries))
        #expect(task.entries.map(\.title).first == "late")
    }

    @Test func aNewerFileThatCannotBeReadAtLaunchIsNotWrittenOverByTheTask() async throws {
        let newer = Data(#"{"version":9,"entries":[{"title":"kept"}]}"#.utf8)
        let closed = OSAllocatedUnfairLock(initialState: true)
        let store = try store(holding: newer, closed: closed)
        let task = FirstTask(store: store) { "new" }
        #expect(task.stored == .locked)

        await task.start().value
        task.cancel()
        closed.withLock { $0 = false }

        #expect(try Data(contentsOf: store.file) == newer)
        task.reload()
        #expect(task.stored == .newer)
        await task.start().value
        #expect(try Data(contentsOf: store.file) == newer)
    }

    @Test func aWriteOverANewerFileThatCanBeReadIsRefused() throws {
        let newer = Data(#"{"version":9,"entries":[]}"#.utf8)
        let store = try store(holding: newer)

        store.save(StoresTests.entries)

        #expect(try Data(contentsOf: store.file) == newer)
    }
}
