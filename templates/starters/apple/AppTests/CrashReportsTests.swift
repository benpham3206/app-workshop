#if !os(watchOS)
import Foundation
import Testing
@testable import {{TEST_HOST_NAME}}

/// Consent and storage rules for crash reports. MetricKit itself is not called.
struct CrashReportsTests {

    /// Nothing is kept before the first yes, after a no, or from a report that started before the latest yes.
    @Test func aReportIsKeptOnlyWhileTheSwitchIsOnAndOnlyIfItStartedAfterTheYes() async throws {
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

        await reports.set(true)
        await reports.receive([delivery], receivedAt: .now)
        #expect(reports.reports.isEmpty, "the report started before this yes, so it is not kept")
        await reports.receive([.init(start: .now, kinds: ["Crash"], data: Data("{}".utf8))], receivedAt: .now)
        #expect(reports.reports.map(\.kinds) == ["Crash"])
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
