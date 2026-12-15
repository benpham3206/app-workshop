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

    @Test func aDeliveryThatArrivesWhileItIsOffIsNotKept() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            try? FileManager.default.removeItem(at: folder)
            defaults.removePersistentDomain(forName: suite)
        }
        let delivery = CrashReports.Delivery(start: .now, kinds: ["Crash"], data: Data("{}".utf8))
        let reports = CrashReports(folder: folder, suite: suite) { _, _ in }

        await reports.receive([delivery], receivedAt: .now)
        #expect(!FileManager.default.fileExists(atPath: folder.path()), "nothing is kept before the first yes")
        await reports.set(true)
        await reports.set(false)
        await reports.receive([delivery], receivedAt: .now)
        #expect(!FileManager.default.fileExists(atPath: folder.path()), "nothing is kept after a no")
        #expect(reports.reports.isEmpty)
    }

    /// A kill during a save leaves the copy it was writing. A no and the next launch both remove it.
    @Test func aCopyThatAKilledSaveLeftIsRemoved() async throws {
        let setup = try KillSetup()
        defer { setup.clean() }
        let reports = CrashReports(folder: setup.folder, suite: setup.suite) { _, _ in }
        await reports.set(true)
        await reports.receive([.init(start: .now, kinds: ["Crash"], data: Data("{}".utf8))], receivedAt: .now)
        let saved = try #require(reports.reports.first)
        let left = setup.folder.appending(path: saved.url.lastPathComponent + ".part")
        try Data("{".utf8).write(to: left)

        let relaunched = CrashReports(folder: setup.folder, suite: setup.suite) { _, _ in }
        await relaunched.startAndWait()
        #expect(relaunched.reports == [saved], "the copy is not listed and the report stays")
        #expect(!FileManager.default.fileExists(atPath: left.path(percentEncoded: false)))

        try Data("{".utf8).write(to: left)
        await relaunched.set(false)
        #expect(!relaunched.deletionFailed)
        #expect(!FileManager.default.fileExists(atPath: setup.folder.path()))
    }

    /// A save writes only under the name a removal knows. Here that name is taken, so nothing is saved.
    @Test func aSaveWritesItsCopyUnderTheNameARemovalKnows() async throws {
        let setup = try KillSetup()
        defer { setup.clean() }
        let reports = CrashReports(folder: setup.folder, suite: setup.suite) { _, _ in }
        await reports.set(true)
        let start = Date.now
        let taken = setup.folder.appending(path: CrashReports.fileName(start: start, kinds: ["Crash"]) + ".part")
        try FileManager.default.createDirectory(at: taken, withIntermediateDirectories: true)
        await reports.receive([.init(start: start, kinds: ["Crash"], data: Data("{}".utf8))], receivedAt: .now)
        #expect(reports.reports.isEmpty)
    }

    @Test func aReportThatStartedBeforeTheLatestYesIsNotKept() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            try? FileManager.default.removeItem(at: folder)
            defaults.removePersistentDomain(forName: suite)
        }
        let reports = CrashReports(folder: folder, suite: suite) { _, _ in }
        await reports.set(true)
        let earlier = CrashReports.Delivery(start: .now.addingTimeInterval(-60), kinds: ["Hang"], data: Data("{}".utf8))
        let current = CrashReports.Delivery(start: .now, kinds: ["Crash"], data: Data("{}".utf8))

        // The receipt time is after the yes, so only the report's own start time can reject it.
        await reports.receive([earlier], receivedAt: .now)
        #expect(reports.reports.isEmpty)
        await reports.receive([current], receivedAt: .now)
        #expect(reports.reports.map(\.kinds) == ["Crash"])
    }

    @Test func relaunchKeepsTheReportsThePersonAskedToKeep() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            try? FileManager.default.removeItem(at: folder)
            defaults.removePersistentDomain(forName: suite)
        }
        let reports = CrashReports(folder: folder, suite: suite) { _, _ in }
        await reports.set(true)
        let start = Date.now
        await reports.receive(
            [.init(start: start, kinds: ["Crash"], data: Data("{}".utf8)), .init(start: start, kinds: ["Hang"], data: Data("{}".utf8))],
            receivedAt: .now)
        let deleted = try #require(reports.reports.first { $0.kinds == "Hang" })
        await reports.delete([deleted])

        let relaunched = CrashReports(folder: folder, suite: suite) { _, _ in }
        await relaunched.startAndWait()
        #expect(relaunched.isOn)
        #expect(relaunched.reports.map(\.kinds) == ["Crash"], "the kept report stays and the deleted one does not return")
        #expect(!FileManager.default.fileExists(atPath: deleted.url.path(percentEncoded: false)))
    }

    @Test func aKillAfterAnyWriteOfTurningItOffLeavesNoReportsOrAYesThatKeepsThem() async throws {
        let setup = try KillSetup()
        defer { setup.clean() }
        let reports = CrashReports(folder: setup.folder, suite: setup.suite) { _, _ in }
        await reports.set(true)
        await reports.receive([.init(start: .now, kinds: ["Crash"], data: Data("{}".utf8))], receivedAt: .now)
        try #require(reports.reports.count == 1)

        let kills = await setup.kills(during: { await reports.set(false) })
        try #require(kills.count >= 4, "the defaults reported each write")
        for (index, kill) in kills.enumerated() {
            try await setup.expectOneOfTwoOutcomes(after: kill, number: index)
        }
    }

    @Test func aKillAfterAnyWriteOfTurningItOnLeavesNoReportsOrAYesThatKeepsThem() async throws {
        let setup = try KillSetup()
        defer { setup.clean() }
        let reports = CrashReports(folder: setup.folder, suite: setup.suite) { _, _ in }
        await reports.set(true)
        await reports.set(false)

        let kills = await setup.kills(during: { await reports.set(true) })
        try #require(kills.count >= 3, "the defaults reported each write")
        for (index, kill) in kills.enumerated() {
            try await setup.expectOneOfTwoOutcomes(after: kill, number: index)
        }
    }

    @Test func aKillAfterAnyWriteOfADeleteRemovesTheReportAtRelaunch() async throws {
        let setup = try KillSetup()
        defer { setup.clean() }
        let reports = CrashReports(folder: setup.folder, suite: setup.suite) { _, _ in }
        await reports.set(true)
        let start = Date.now
        await reports.receive(
            [.init(start: start, kinds: ["Crash"], data: Data("{}".utf8)), .init(start: start, kinds: ["Hang"], data: Data("{}".utf8))],
            receivedAt: .now)
        let deleted = try #require(reports.reports.first { $0.kinds == "Hang" })

        let kills = await setup.kills(during: { await reports.delete([deleted]) })
        try #require(kills.count >= 2, "the defaults reported each write")
        // The first state is before the delete, so the person has not asked yet.
        for (index, kill) in kills.enumerated().dropFirst() {
            let relaunched = try await setup.relaunch(after: kill)
            #expect(relaunched.reports.map(\.kinds) == ["Crash"], "after write \(index) the deleted report returned or the kept one is gone")
        }
    }

    /// The footer says "You choose which reports to send." Nothing in this file sends a report except
    /// the share sheet's link on one listed report. A builder who adds another way out changes this test
    /// with the footer.
    @Test func aReportCanLeaveOnlyThroughTheShareLinkOnItsOwnRow() throws {
        let source = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "App/CrashReports.swift")
        let code = try String(contentsOf: source, encoding: .utf8)
        #expect(code.ranges(of: "ShareLink(").count == 1)
        let row = try #require(code.firstRange(of: "ForEach(reports.reports) { report in"))
        let end = try #require(code.firstRange(of: ".onDelete")?.lowerBound)
        try #require(row.upperBound <= end)
        #expect(code[row.upperBound..<end].contains("ShareLink(item: report.url"), "the link shares the one report its row lists")
        for way in [
            "URLSession", "NWConnection", "CKContainer", "NSUbiquitousKeyValueStore", "UIActivityViewController",
            "NSSharingService", "MFMailComposeViewController", "UIPasteboard", "NSPasteboard",
        ] {
            #expect(!code.contains(way), "\(way) would move a report without a tap")
        }
    }

    /// The app retries a failed removal on its own after 30 seconds. The wait is real, so this runs only
    /// when TEST_RUNNER_CRASH_REPORT_RETRY=1 is set in the environment of `make test`.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["CRASH_REPORT_RETRY"] == "1"), .timeLimit(.minutes(2)))
    func aFailedRemovalIsTriedAgainWithoutATap() async throws {
        let parent = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let folder = parent.appending(path: "Reports", directoryHint: .isDirectory)
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        let files = FileManager.default
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        defer {
            try? files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: parent.path())
            try? files.removeItem(at: parent)
            defaults.removePersistentDomain(forName: suite)
        }
        let reports = CrashReports(folder: folder, suite: suite) { _, _ in }
        await reports.set(true)
        try files.setAttributes([.posixPermissions: 0o555], ofItemAtPath: parent.path())
        await reports.set(false)
        try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: parent.path())
        try #require(reports.deletionFailed)

        let deadline = ContinuousClock.now + .seconds(45)
        while reports.deletionFailed, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(500))
        }
        #expect(!reports.deletionFailed)
        #expect(!files.fileExists(atPath: folder.path()))
    }
}

/// A test app that a kill can stop between any two writes. It copies the defaults and the folder after
/// each write to the defaults, then starts a new app from each copy, as a relaunch would.
@MainActor
private final class KillSetup {
    let parent = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    let suite = UUID().uuidString
    private var relaunchSuites: [String] = []

    var folder: URL { parent.appending(path: "Reports", directoryHint: .isDirectory) }

    init() throws {
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
    }

    func clean() {
        try? FileManager.default.removeItem(at: parent)
        for name in relaunchSuites + [suite] {
            UserDefaults(suiteName: name)?.removePersistentDomain(forName: name)
        }
    }

    /// The state before the change, then the state after each write the change makes.
    func kills(during change: () async -> Void) async -> [Kill] {
        let writes = Writes(suite: suite, folder: folder, copies: parent.appending(path: "Kills", directoryHint: .isDirectory))
        writes.record()
        let observer = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: nil) { _ in
            writes.record()
        }
        await change()
        NotificationCenter.default.removeObserver(observer)
        return writes.kills
    }

    /// A new app on the defaults and the folder a kill left, after its launch has finished.
    func relaunch(after kill: Kill) async throws -> CrashReports {
        let relaunchSuite = UUID().uuidString
        relaunchSuites.append(relaunchSuite)
        let defaults = try #require(UserDefaults(suiteName: relaunchSuite))
        defaults.set(kill.on, forKey: CrashReports.switchKey)
        if let since = kill.since { defaults.set(since, forKey: CrashReports.sinceKey) }
        defaults.set(kill.folderPending, forKey: "crashReports.deleteFolder")
        defaults.set(kill.filesPending, forKey: "crashReports.deleteFiles")
        let app = CrashReports(folder: kill.folder, suite: relaunchSuite) { _, _ in }
        await app.startAndWait()
        return app
    }

    /// After a kill and a relaunch the switch is off and nothing is on the device, or it is on and the
    /// next report is kept. A switch that is on and keeps nothing breaks the person's yes.
    func expectOneOfTwoOutcomes(after kill: Kill, number: Int) async throws {
        let app = try await relaunch(after: kill)
        if app.isOn {
            await app.receive([.init(start: .now, kinds: ["Diagnostics"], data: Data("{}".utf8))], receivedAt: .now)
            #expect(app.reports.contains { $0.kinds == "Diagnostics" }, "after write \(number) the switch is on and the next report is not kept")
        } else {
            #expect(app.reports.isEmpty, "after write \(number) the switch is off and a report is listed")
            #expect(!FileManager.default.fileExists(atPath: kill.folder.path()), "after write \(number) the switch is off and the folder remains")
        }
    }

    nonisolated struct Kill: Sendable {
        let on: Bool
        let since: Double?
        let folderPending: Bool
        let filesPending: [String]
        let folder: URL
    }

    /// Records a kill each time the keys change. Apple says the system posts the change notification on the
    /// thread that made the change (read 2026-12-14):
    /// https://developer.apple.com/documentation/foundation/userdefaults/didchangenotification
    /// The disk then holds what that write left, because the store has not gone on to its next step.
    nonisolated final class Writes: @unchecked Sendable {
        private let lock = NSLock()
        private let suite: String
        private let folder: URL
        private let copies: URL
        private(set) var kills: [Kill] = []

        init(suite: String, folder: URL, copies: URL) {
            self.suite = suite
            self.folder = folder
            self.copies = copies
        }

        func record() {
            lock.lock()
            defer { lock.unlock() }
            guard let defaults = UserDefaults(suiteName: suite) else { return }
            let files = FileManager.default
            let present = files.fileExists(atPath: folder.path())
            let kill = Kill(
                on: defaults.bool(forKey: CrashReports.switchKey),
                since: defaults.object(forKey: CrashReports.sinceKey) as? Double,
                folderPending: defaults.bool(forKey: "crashReports.deleteFolder"),
                filesPending: defaults.stringArray(forKey: "crashReports.deleteFiles") ?? [],
                folder: copies.appending(path: String(kills.count), directoryHint: .isDirectory))
            if let last = kills.last, last.on == kill.on, last.since == kill.since, last.folderPending == kill.folderPending,
                last.filesPending == kill.filesPending, present == files.fileExists(atPath: last.folder.path())
            {
                return
            }
            try? files.createDirectory(at: copies, withIntermediateDirectories: true)
            if present { try? files.copyItem(at: folder, to: kill.folder) }
            kills.append(kill)
        }
    }
}
#endif
