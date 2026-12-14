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

        let reports = CrashReports(folder: folder, suite: suite)
        await reports.set(true)
        try files.setAttributes([.posixPermissions: 0o555], ofItemAtPath: parent.path())
        await reports.set(false)
        let failedToDelete = files.fileExists(atPath: folder.path())
        try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: parent.path())
        try #require(failedToDelete)
        #expect(reports.deletionFailed)
        #expect(!reports.isOn)

        let relaunched = CrashReports(folder: folder, suite: suite)
        await relaunched.start()
        #expect(!files.fileExists(atPath: folder.path()))
        #expect(!relaunched.deletionFailed)
    }

    @Test func aDeliveryFromAnEarlierConsentCannotReturnAfterOptOut() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        let reports = CrashReports(folder: folder, suite: suite)
        defer {
            try? FileManager.default.removeItem(at: folder)
            defaults.removePersistentDomain(forName: suite)
        }

        await reports.set(true)
        let receivedBeforeOptOut = ContinuousClock.now
        await reports.set(false)
        #expect(!reports.deletionFailed)
        await reports.set(true)
        let delivery = CrashReports.Delivery(start: .now, kinds: ["Crash"], data: Data("{}".utf8))
        await reports.receive([delivery], receivedAt: receivedBeforeOptOut)
        #expect(!FileManager.default.fileExists(atPath: folder.path()))
        #expect(reports.reports.isEmpty)

        await reports.receive([delivery], receivedAt: .now)
        #expect(reports.reports.count == 1)
    }

    @Test func turningItOffDeletesEverySavedReport() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        let reports = CrashReports(folder: folder, suite: suite)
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
