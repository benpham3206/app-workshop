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

    @Test func aFailedSaveIsReportedAndChangesNothing() throws {
        let full = Switch()
        var files = files()
        let write = files.steps.write
        files.steps.write = { data, url, options in
            if full.on { throw CocoaError(.fileWriteOutOfSpace) }
            try write(data, url, options)
        }
        var coordinator = try SyncCoordinator(files: files, scope: scope)

        full.on = true
        do {
            try coordinator.save(item: note, revision: SyncID("r1")!, content: .string("lost"))
            Issue.record("The save did not report that the disk refused it.")
        } catch is CocoaError {
            // The caller hears about it.
        }
        #expect(coordinator.state.revisions.isEmpty)
        #expect(coordinator.state.pending.revisions.isEmpty)

        full.on = false
        #expect(try SyncCoordinator(files: files, scope: scope).state.revisions.isEmpty)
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

    @Test func aFieldThisBuildDoesNotKnowSurvivesTheNextSave() throws {
        let files = files()
        var coordinator = try SyncCoordinator(files: files, scope: scope)
        try coordinator.save(item: note, revision: SyncID("r1")!, content: .string("kept"))
        let url = files.store(for: scope).url
        var object = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        object["future"] = ["name": "later"]
        try JSONSerialization.data(withJSONObject: object, options: .sortedKeys).write(to: url)

        var reopened = try SyncCoordinator(files: files, scope: scope)
        try reopened.save(item: note, revision: SyncID("r2")!, content: .string("next"))
        let written = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        #expect((written["future"] as? [String: Any])?["name"] as? String == "later")
    }

    @Test func eachAccountHasItsOwnFileAndKeepsItsWork() throws {
        let files = files()
        #expect(SyncStore.fileName(for: scope) != SyncStore.fileName(for: other))
        #expect(!SyncStore.fileName(for: scope).contains("one"))

        var coordinator = try SyncCoordinator(files: files, scope: scope)
        try coordinator.save(item: note, revision: SyncID("r1")!, content: .string("first account"))
        try coordinator.change(to: other)
        #expect(coordinator.state.revisions.isEmpty)
        try coordinator.save(item: SyncID("other")!, revision: SyncID("r2")!, content: .string("second account"))
        try coordinator.change(to: scope)
        #expect(coordinator.state.revisions.keys.contains(SyncID("r1")!))
        #expect(!coordinator.state.revisions.keys.contains(SyncID("r2")!))
    }

    /// A stop in the move of signed-out work, on real files: the work ends in one account's file and in no other.
    @Test func aMoveThatStopsBeforeTheDeviceFileIsEmptiedLeavesTheWorkInOneAccount() throws {
        let arrive = Countdown()
        var files = files()
        let write = files.steps.write
        files.steps.write = { data, url, options in
            if arrive.spend() { throw CocoaError(.fileWriteOutOfSpace) }
            try write(data, url, options)
        }
        let device = scope.signedOut
        var coordinator = try SyncCoordinator(files: files, scope: device)
        try coordinator.save(item: note, revision: SyncID("r1")!, content: .string("made signed out"))
        try coordinator.change(to: scope)

        // The device's file names the account, the account's file takes the work, and the third write fails.
        arrive.after = 2
        do {
            try coordinator.assignSignedOutWork()
            Issue.record("The move did not report that the disk refused it.")
        } catch is CocoaError {
            // The caller hears about it.
        }
        arrive.after = nil

        var reopened = try SyncCoordinator(files: files, scope: other)
        let moved = try reopened.assignSignedOutWork()

        #expect(moved == 0)
        #expect(reopened.state.revisions.isEmpty)
        #expect(try SyncCoordinator(files: files, scope: scope).state.revisions.keys.contains(SyncID("r1")!))
        #expect(try SyncCoordinator(files: files, scope: device).state.revisions.isEmpty)
    }

    /// The file the move has to read cannot be read yet, so the move waits and says why.
    @Test func aMoveWaitsWhileTheNamedAccountsFileCannotBeRead() throws {
        let closed = Switch()
        var files = files()
        let read = files.steps.read
        let named = files.store(for: scope).url
        files.steps.read = { url in
            if closed.on, url == named { throw CocoaError(.fileReadNoPermission) }
            return try read(url)
        }
        let arrive = Countdown()
        let write = files.steps.write
        files.steps.write = { data, url, options in
            if arrive.spend() { throw CocoaError(.fileWriteOutOfSpace) }
            try write(data, url, options)
        }
        var coordinator = try SyncCoordinator(files: files, scope: scope.signedOut)
        try coordinator.save(item: note, revision: SyncID("r1")!, content: .string("made signed out"))
        try coordinator.change(to: scope)
        arrive.after = 2
        _ = try? coordinator.assignSignedOutWork()
        arrive.after = nil

        var reopened = try SyncCoordinator(files: files, scope: other)
        closed.on = true
        do {
            try reopened.assignSignedOutWork()
            Issue.record("The move went on without reading the file of the account the work was handed to.")
        } catch SyncError.destinationUnreadable {
            // It says why, and nothing changed.
        }
        #expect(try SyncCoordinator(files: files, scope: scope.signedOut).state.revisions.keys.contains(SyncID("r1")!))

        closed.on = false
        #expect(try reopened.assignSignedOutWork() == 0)
        #expect(try SyncCoordinator(files: files, scope: scope.signedOut).state.revisions.isEmpty)
    }

    /// A record the service refuses is set aside with its reason, saved with the rest, and left out of every batch
    /// after it, whatever the next launch does.
    @Test func aRefusedRecordIsSetAsideSavedAndLeftOutOfLaterBatches() throws {
        let files = files()
        var coordinator = try SyncCoordinator(files: files, scope: scope)
        try coordinator.save(item: note, revision: SyncID("r1")!, content: .string("too large"))
        try coordinator.save(item: SyncID("other")!, revision: SyncID("r2")!, content: .string("fine"))
        let request = try #require(coordinator.request())
        let outcomes: [SyncOutcome] = request.batch.records.map { $0.id == "revision.r1" ? .refused("The record is too large.") : .saved }
        try coordinator.apply(SyncReply(session: request.session, body: .sent(request.batch, outcomes)))

        #expect(coordinator.setAsideCount == 1)
        let reopened = try SyncCoordinator(files: files, scope: scope)
        #expect(reopened.state.setAside == [SyncRefused(record: "revision.r1", reason: "The record is too large.")])
        #expect(reopened.state.pending.revisions == [SyncID("r1")!])
        #expect(reopened.request() == nil)
    }

    @Test func aReplyFromAnEarlierSessionIsDropped() async throws {
        let server = FakeSyncServer()
        var coordinator = try SyncCoordinator(files: files(), scope: scope)
        try coordinator.save(item: note, revision: SyncID("r1")!, content: .string("kept"))
        let request = try #require(coordinator.request())
        let reply = await server.send(request.batch, for: request.session)

        try coordinator.change(to: other)
        #expect(try coordinator.apply(reply) == .dropped)
        #expect(coordinator.state.revisions.isEmpty)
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

    @Test func idsCompareByBytesAndNotByLocale() {
        #expect(SyncID("w10")! < SyncID("w9")!)
        #expect(SyncID("W9") == nil)
    }

    @Test func aCounterStopsAtTheLargestExactNumber() throws {
        var state = SyncState(writer: SyncID("w1")!)
        state.clock = SyncLimits.maxCounter - 1
        _ = try state.save(item: note, revision: SyncID("r1")!, content: .null)
        do {
            _ = try state.save(item: note, revision: SyncID("r2")!, content: .null)
            Issue.record("A counter went past 2^53 - 1.")
        } catch SyncError.counterExhausted {
            // JavaScript cannot count past it exactly.
        }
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
