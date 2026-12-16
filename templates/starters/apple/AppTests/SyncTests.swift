#if MODULE_SYNC_CLOUDKIT
import Foundation
import Testing

@testable import {{TEST_HOST_NAME}}

/// What the sync core needs from real files and a service that follows the model's server. The rules themselves run in
/// the factory's own tests, over `core/cases/sync.json`, on any machine that has a Swift compiler.
@Suite(.needsAnUnlockedScreen)
struct SyncTests {
    private let scope = SyncScope(environment: "development", container: "tests", account: "one")
    private let other = SyncScope(environment: "development", container: "tests", account: "two")
    private let note = SyncID("note")!

    /// A folder of its own, so a test never reads another test's file.
    private func files() -> SyncFiles {
        let folder = URL.temporaryDirectory.appending(path: "sync-\(UUID().uuidString)", directoryHint: .isDirectory)
        return SyncFiles(folder: folder, installation: "installation", newWriter: { SyncID("w-\(UUID().uuidString.lowercased())")! })
    }

    @Test func aSaveIsOnTheDiskWhenItReturns() throws {
        let files = files()
        var coordinator = try SyncCoordinator(files: files, scope: scope)
        let made = try coordinator.save(item: note, revision: SyncID("r1")!, content: .string("kept"))

        let reopened = try SyncCoordinator(files: files, scope: scope)
        #expect(reopened.state.revisions[made.id]?.content == .string("kept"))
        #expect(reopened.state.heads[note] == made.id)
        #expect(reopened.state.pending.revisions == [made.id])
        #expect(reopened.state.pending.heads == [made.id])
    }

    @Test func aFileFromANewerBuildIsLeftAloneAndStillRead() throws {
        let files = files()
        var coordinator = try SyncCoordinator(files: files, scope: scope)
        try coordinator.save(item: note, revision: SyncID("r1")!, content: .string("kept"))
        let url = files.store(for: scope).url
        var object = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        object["version"] = SyncStore.version + 1
        let newer = try JSONSerialization.data(withJSONObject: object, options: .sortedKeys)
        try newer.write(to: url)

        var reopened = try SyncCoordinator(files: files, scope: scope)
        #expect(reopened.status == .readOnly)
        #expect(reopened.state.heads[note] == SyncID("r1"))
        do {
            try reopened.save(item: note, revision: SyncID("r2")!, content: .string("refused"))
            Issue.record("A save changed a file from a newer build.")
        } catch SyncError.notEditable {
            // Nothing is written.
        }
        #expect(try Data(contentsOf: url) == newer)
    }

    @Test func twoDevicesThatSendAndFetchHoldTheSameHead() async throws {
        let server = FakeSyncServer()
        var first = try SyncCoordinator(files: files(), scope: scope)
        var second = try SyncCoordinator(files: files(), scope: scope)
        try first.save(item: note, revision: SyncID("r1")!, content: .string("from the first"))

        while let request = first.request() {
            _ = try first.apply(await server.send(request.batch, for: request.session))
        }
        _ = try second.apply(await server.fetch(for: second.session, since: second.state.serviceState))

        #expect(second.state.heads[note] == SyncID("r1"))
        #expect(first.state.pending.revisions.isEmpty)
        #expect(server.zone(scope).orderViolations.isEmpty)
    }
}

/// A flag a test turns on while a closure that runs elsewhere reads it.
nonisolated private final class Switch: @unchecked Sendable {
    var on = false
}

/// Lets a number of writes through, then fails every write until it is cleared.
nonisolated private final class Countdown: @unchecked Sendable {
    var after: Int?

    /// Whether this write must fail.
    func spend() -> Bool {
        guard let left = after else { return false }
        if left == 0 { return true }
        after = left - 1
        return false
    }
}
#endif
