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

    @Test func turningItOffDeletesEverySavedReport() throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        let reports = CrashReports(folder: folder, suite: suite)
        reports.set(true)
        #expect(defaults.object(forKey: CrashReports.sinceKey) != nil)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: folder.appending(path: CrashReports.fileName(start: .now, kinds: ["Crash"])))
        reports.set(false)
        #expect(!FileManager.default.fileExists(atPath: folder.path()))
        #expect(defaults.object(forKey: CrashReports.sinceKey) == nil)
        #expect(reports.reports.isEmpty)
    }
}
