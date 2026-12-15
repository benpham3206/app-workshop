#if !os(watchOS)
import Foundation
import Testing
@testable import {{TEST_HOST_NAME}}

/// Consent and storage rules for crash reports. MetricKit itself is not called.
struct CrashReportsTests {
    @Test func nothingIsKeptBeforeThePersonSaysYes() {
        let yes = Date(timeIntervalSince1970: 1_000)
        #expect(!CrashReports.keeps(start: yes, since: nil))
        #expect(!CrashReports.keeps(start: yes.addingTimeInterval(-1), since: yes.timeIntervalSince1970))
        #expect(CrashReports.keeps(start: yes, since: yes.timeIntervalSince1970))
    }

    @Test func aFileNameReadsBackAsItsDateAndKinds() throws {
        let start = Date(timeIntervalSince1970: 1_765_638_181)
        let url = URL(filePath: "/tmp").appending(path: CrashReports.fileName(start: start, kinds: ["Crash", "Hang"]))
        let report = try #require(CrashReports.report(at: url))
        #expect(report.date == start)
        #expect(report.kinds == "Crash, Hang")
        #expect(CrashReports.report(at: URL(filePath: "/tmp/notes.txt")) == nil)
    }

    @Test func relaunchRetriesAnOptOutThatCouldNotRemoveItsFolder() async throws {
        let parent = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let folder = parent.appending(path: "Reports", directoryHint: .isDirectory)
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        let files = FileManager.default
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        defer {
            try? files.removeItem(at: parent)
            defaults.removePersistentDomain(forName: suite)
        }

        let reports = CrashReports(folder: folder, suite: suite) { _, _ in }
        await reports.set(true)
        try files.setAttributes([.posixPermissions: 0o555], ofItemAtPath: parent.path())
        await reports.set(false)
        let failedToDelete = files.fileExists(atPath: folder.path())
        try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: parent.path())
        try #require(failedToDelete)
        #expect(reports.deletionFailed)
        #expect(!reports.isOn)

        let relaunched = CrashReports(folder: folder, suite: suite) { _, _ in }
        await relaunched.startAndWait()
        #expect(!files.fileExists(atPath: folder.path()))
        #expect(!relaunched.deletionFailed)
    }

    @Test func aDeliveryFromAnEarlierConsentCannotReturnAfterOptOut() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        var subscriptions: [Bool] = []
        let reports = CrashReports(folder: folder, suite: suite) { _, enabled in subscriptions.append(enabled) }
        defer {
            try? FileManager.default.removeItem(at: folder)
            defaults.removePersistentDomain(forName: suite)
        }

        await reports.set(true)
        let encoding = AsyncStream<Void>.makeStream()
        let resume = DispatchSemaphore(value: 0)
        let pending = Task.detached {
            let save = reports.processDelivery {
                encoding.continuation.yield(())
                encoding.continuation.finish()
                if resume.wait(timeout: .now() + 10) != .success {
                    Issue.record("Consent did not change while encoding paused.")
                }
                // A current start date leaves the receipt time as the only reason to reject this report.
                return [.init(start: .now, kinds: ["Crash"], data: Data("{}".utf8))]
            }
            await save.value
        }
        for await _ in encoding.stream {
            await reports.set(false)
            #expect(!reports.deletionFailed)
            await reports.set(true)
            resume.signal()
        }
        await pending.value
        #expect(subscriptions == [true, false, true])
        #expect(!FileManager.default.fileExists(atPath: folder.path()))
        #expect(reports.reports.isEmpty)

        await reports.processDelivery {
            [.init(start: .now, kinds: ["Crash"], data: Data("{}".utf8))]
        }.value
        #expect(reports.reports.count == 1)
    }

    @Test func aDelayedCopyCannotRestoreADeletedReport() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            try? FileManager.default.removeItem(at: folder)
            defaults.removePersistentDomain(forName: suite)
        }
        let reports = CrashReports(folder: folder, suite: suite) { _, _ in }
        await reports.set(true)
        let first = CrashReports.Delivery(start: .now, kinds: ["Crash"], data: Data("{}".utf8))
        let other = CrashReports.Delivery(start: first.start, kinds: ["Hang"], data: first.data)
        await reports.receive([first], receivedAt: .now)
        let saved = try #require(reports.reports.first)
        let receipt = ContinuousClock.now
        await reports.delete([saved])
        try #require(!reports.deletionFailed)
        try #require(!FileManager.default.fileExists(atPath: saved.url.path(percentEncoded: false)))
        await reports.receive([first, other], receivedAt: receipt)
        #expect(reports.reports.map(\.kinds) == ["Hang"])
        #expect(!FileManager.default.fileExists(atPath: saved.url.path(percentEncoded: false)))
        await reports.receive([first], receivedAt: .now)
        #expect(reports.reports.count == 2)
    }

    @Test func aRetryCannotDeleteThroughALinkOrAStoredPath() async throws {
        let parent = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let folder = parent.appending(path: "Reports", directoryHint: .isDirectory)
        let other = parent.appending(path: "Other", directoryHint: .isDirectory)
        let files = FileManager.default
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            try? files.removeItem(at: parent)
            defaults.removePersistentDomain(forName: suite)
        }
        try files.createDirectory(at: other, withIntermediateDirectories: true)
        let name = "1765638181 Crash.json"
        let outside = other.appending(path: name)
        let content = Data("Keep this".utf8)
        try content.write(to: outside)
        try files.createSymbolicLink(at: folder, withDestinationURL: other)
        let reports = CrashReports(folder: folder, suite: suite) { _, _ in }
        defaults.set([name], forKey: "crashReports.deleteFiles")
        await reports.retryDeletion()
        #expect(reports.deletionFailed)
        #expect(try Data(contentsOf: outside) == content)
        try files.removeItem(at: folder)
        try files.createDirectory(at: folder, withIntermediateDirectories: false)
        let note = folder.appending(path: "notes.txt")
        try content.write(to: note)
        defaults.set(["../Other/" + name, "notes.txt"], forKey: "crashReports.deleteFiles")
        await reports.retryDeletion()
        #expect(reports.deletionFailed)
        #expect(try Data(contentsOf: outside) == content)
        #expect(try Data(contentsOf: note) == content)
        await reports.set(false)
        #expect(reports.deletionFailed)
        #expect(try Data(contentsOf: note) == content)
    }

    @Test func crashReportsAreExcludedFromBackupAfterRelaunchAndReplacement() async throws {
        let parent = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let folder = parent.appending(path: "Crash Reports", directoryHint: .isDirectory)
        let ownWork = parent.appending(path: "My Work.txt")
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        let files = FileManager.default
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        defer {
            try? files.removeItem(at: parent)
            defaults.removePersistentDomain(forName: suite)
        }
        try Data("A note".utf8).write(to: ownWork)

        let reports = CrashReports(folder: folder, suite: suite) { _, _ in }
        await reports.set(true)
        let start = Date.now
        let name = CrashReports.fileName(start: start, kinds: ["Crash"])
        let path = folder.appending(path: name)
        try Data("{}".utf8).write(to: path)

        let relaunched = CrashReports(folder: folder, suite: suite) { _, _ in }
        await relaunched.startAndWait()
        #expect(try isExcluded(folder))
        #expect(try isExcluded(path))

        let replacement = Data("{\"new\":true}".utf8)
        await relaunched.receive([.init(start: start, kinds: ["Crash"], data: replacement)], receivedAt: .now)
        #expect(try Data(contentsOf: path) == replacement)
        #expect(try isExcluded(folder))
        #expect(try isExcluded(path))
        #expect(try !isExcluded(ownWork))
    }

    /// On Mac this looks at the item's own attribute. Foundation's answer comes from Time Machine's
    /// service, which GitHub's macOS runners switch off.
    private func isExcluded(_ url: URL) throws -> Bool {
        #if os(macOS)
        getxattr(url.path(percentEncoded: false), "com.apple.metadata:com_apple_backup_excludeItem", nil, 0, 0, XATTR_NOFOLLOW) >= 0
        #else
        let fresh = URL(filePath: url.path(percentEncoded: false))
        return try fresh.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true
        #endif
    }

    @Test func aFolderThatCannotBeExcludedDoesNotReceiveReports() async throws {
        let parent = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let ownWork = parent.appending(path: "My Work", directoryHint: .isDirectory)
        let folder = parent.appending(path: "Crash Reports", directoryHint: .isDirectory)
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        let files = FileManager.default
        try files.createDirectory(at: ownWork, withIntermediateDirectories: true)
        defer {
            try? files.removeItem(at: parent)
            defaults.removePersistentDomain(forName: suite)
        }

        let reports = CrashReports(folder: folder, suite: suite) { _, _ in }
        await reports.set(true)
        try files.createSymbolicLink(at: folder, withDestinationURL: ownWork)
        await reports.receive([.init(start: .now, kinds: ["Crash"], data: Data("{}".utf8))], receivedAt: .now)

        #expect(reports.backupExclusionFailed)
        #expect(reports.reports.isEmpty)
        #expect(try files.contentsOfDirectory(at: ownWork, includingPropertiesForKeys: nil).isEmpty)
        #expect(try !isExcluded(ownWork))
    }

    @Test func turningItOffDeletesEverySavedReport() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        let reports = CrashReports(folder: folder, suite: suite) { _, _ in }
        await reports.set(true)
        #expect(defaults.object(forKey: CrashReports.sinceKey) != nil)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: folder.appending(path: CrashReports.fileName(start: .now, kinds: ["Crash"])))
        await reports.set(false)
        #expect(!FileManager.default.fileExists(atPath: folder.path()))
        #expect(defaults.object(forKey: CrashReports.sinceKey) == nil)
        #expect(reports.reports.isEmpty)
    }
}
#endif
