import Foundation
import MetricKit
import SwiftUI

/// Crash and hang reports, kept on this device until the person sends one.
///
/// Off until the person turns it on. While it is on, MetricKit hands the app the system's
/// diagnostics for this app, about once a day, and the app saves each one as a file. Nothing
/// leaves the device on its own: the person shares a report from the list, one at a time.
/// Turning it off deletes every saved report.
///
/// Apple lets an app leave data off its privacy label when the person chooses to send it each
/// time, the collection is infrequent, and it is not the app's main job. `docs/privacy/PLAN.md`
/// records that reading. A report that started before the person said yes is never saved.
@Observable
final class CrashReports: NSObject, MXMetricManagerSubscriber {
    static let shared = CrashReports()
    nonisolated static let switchKey = "crashReports.on"
    nonisolated static let sinceKey = "crashReports.since"

    struct Report: Identifiable, Hashable {
        let url: URL
        let date: Date
        let kinds: String
        var id: URL { url }
    }

    private(set) var reports: [Report] = []
    nonisolated let folder: URL
    /// The defaults suite by name. UserDefaults itself cannot cross to MetricKit's queue; a name can.
    nonisolated let suite: String?
    nonisolated var defaults: UserDefaults { UserDefaults(suiteName: suite) ?? .standard }

    init(folder: URL = .applicationSupportDirectory.appending(path: "Crash Reports", directoryHint: .isDirectory),
         suite: String? = nil) {
        self.folder = folder
        self.suite = suite
    }

    /// Called once at launch: resumes collecting if the person turned it on before.
    func start() {
        if defaults.bool(forKey: Self.switchKey) { MXMetricManager.shared.add(self) }
        reload()
    }

    /// The switch. On records the moment of consent; off forgets it and deletes every report.
    func set(_ on: Bool) {
        if on {
            if defaults.object(forKey: Self.sinceKey) == nil {
                defaults.set(Date.now.timeIntervalSince1970, forKey: Self.sinceKey)
            }
            MXMetricManager.shared.add(self)
        } else {
            MXMetricManager.shared.remove(self)
            defaults.removeObject(forKey: Self.sinceKey)
            try? FileManager.default.removeItem(at: folder)
        }
        reload()
    }

    func delete(_ report: Report) {
        try? FileManager.default.removeItem(at: report.url)
        reload()
    }

    /// MetricKit calls this on a queue of its own, so it touches only files and the defaults.
    nonisolated func didReceive(_ payloads: [MXDiagnosticPayload]) {
        let since = defaults.object(forKey: Self.sinceKey) as? Double
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for payload in payloads where Self.keeps(start: payload.timeStampBegin, since: since) {
            let name = Self.fileName(start: payload.timeStampBegin, kinds: Self.kinds(of: payload))
            try? payload.jsonRepresentation().write(to: folder.appending(path: name), options: .atomic)
        }
        Task { @MainActor in self.reload() }
    }

    private func reload() {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        reports = files.compactMap(Self.report).sorted { $0.date > $1.date }
    }

    // MARK: Pure rules, tested in AppTests

    /// Only a report that began after the person said yes is saved.
    nonisolated static func keeps(start: Date, since: Double?) -> Bool {
        guard let since else { return false }
        return start.timeIntervalSince1970 >= since
    }

    /// `1765638181 Crash, Hang.json`: the start time, then what the report holds. The list reads
    /// both back from the name, so the app never reads a file's dates from the file system.
    nonisolated static func fileName(start: Date, kinds: [String]) -> String {
        "\(Int(start.timeIntervalSince1970)) \(kinds.joined(separator: ", ")).json"
    }

    nonisolated static func report(at url: URL) -> Report? {
        let name = url.deletingPathExtension().lastPathComponent
        guard url.pathExtension == "json", let space = name.firstIndex(of: " "),
              let seconds = Double(name[..<space]) else { return nil }
        return Report(url: url, date: Date(timeIntervalSince1970: seconds), kinds: String(name[name.index(after: space)...]))
    }

    nonisolated static func kinds(of payload: MXDiagnosticPayload) -> [String] {
        var kinds: [String] = []
        if !(payload.crashDiagnostics ?? []).isEmpty { kinds.append("Crash") }
        if !(payload.hangDiagnostics ?? []).isEmpty { kinds.append("Hang") }
        if !(payload.cpuExceptionDiagnostics ?? []).isEmpty { kinds.append("CPU Use") }
        if !(payload.diskWriteExceptionDiagnostics ?? []).isEmpty { kinds.append("Disk Writes") }
        return kinds.isEmpty ? ["Diagnostics"] : kinds
    }
}

/// The switch and the saved reports, in About on iPhone and iPad and in Settings on Mac.
struct CrashReportsSection: View {
    @AppStorage(CrashReports.switchKey) private var isOn = false
    private let reports = CrashReports.shared

    var body: some View {
        Section {
            Toggle("Save Crash Reports", isOn: $isOn)
            ForEach(reports.reports) { report in
                ShareLink(item: report.url, subject: Text("\(Product.name) crash report")) {
                    LabeledContent(report.kinds) {
                        Text(report.date, format: .dateTime.month().day().hour().minute())
                    }
                }
            }
            .onDelete { offsets in
                offsets.map { reports.reports[$0] }.forEach(reports.delete)
            }
        } header: {
            Text("Crash Reports")
        } footer: {
            Text("Reports stay on this device. You choose which ones to send. Turning this off deletes them.")
        }
        .onChange(of: isOn) { _, on in reports.set(on) }
    }
}
