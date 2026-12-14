import Foundation
import MetricKit
import SwiftUI

/// The switch, saved reports, and deletion status shown in Settings.
@Observable
final class CrashReports: NSObject, MXMetricManagerSubscriber {
    static let shared = CrashReports()
    nonisolated static let switchKey = "crashReports.on"
    nonisolated static let sinceKey = "crashReports.since"

    nonisolated struct Report: Identifiable, Hashable, Sendable {
        let url: URL
        let date: Date
        let kinds: String
        var id: URL { url }
    }

    nonisolated struct Delivery: Sendable {
        let start: Date
        let kinds: [String]
        let data: Data
    }

    private(set) var reports: [Report] = []
    private(set) var isOn = false
    private(set) var isChangingConsent = false
    private(set) var deletionFailed = false
    private let store: CrashReportStore
    private var revision = 0
    private var subscribed = false
    private var deletionRetry: Task<Void, Never>?

    init(folder: URL = .applicationSupportDirectory.appending(path: "Crash Reports", directoryHint: .isDirectory),
         suite: String? = nil) {
        self.store = CrashReportStore(folder: folder, suite: suite)
    }

    func start() async {
        apply(await store.start())
    }

    func set(_ on: Bool) async {
        guard !isChangingConsent else { return }
        isChangingConsent = true
        defer { isChangingConsent = false }
        apply(await store.set(on))
    }

    func delete(_ reports: [Report]) async {
        apply(await store.delete(reports))
    }

    func retryDeletion() async {
        apply(await store.retryDeletion())
    }

    nonisolated func didReceive(_ payloads: [MXDiagnosticPayload]) {
        let receivedAt = ContinuousClock.now
        let deliveries = payloads.map {
            Delivery(start: $0.timeStampBegin, kinds: Self.kinds(of: $0), data: $0.jsonRepresentation())
        }
        Task { await receive(deliveries, receivedAt: receivedAt) }
    }

    func receive(_ deliveries: [Delivery], receivedAt: ContinuousClock.Instant) async {
        apply(await store.save(deliveries, receivedAt: receivedAt))
    }

    private func apply(_ snapshot: CrashReportStore.Snapshot) {
        guard snapshot.revision > revision else { return }
        revision = snapshot.revision
        isOn = snapshot.isOn
        reports = snapshot.reports
        deletionFailed = snapshot.deletionFailed
        if isOn != subscribed {
            subscribed = isOn
            if isOn {
                MXMetricManager.shared.add(self)
            } else {
                MXMetricManager.shared.remove(self)
            }
        }
        if deletionFailed && deletionRetry == nil {
            deletionRetry = Task { [weak self] in
                do {
                    try await Task.sleep(for: .seconds(30))
                } catch {
                    return
                }
                self?.deletionRetry = nil
                await self?.retryDeletion()
            }
        } else if !deletionFailed {
            deletionRetry?.cancel()
            deletionRetry = nil
        }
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

/// Orders consent and file changes without blocking Settings on disk access.
private actor CrashReportStore {
    struct Snapshot: Sendable {
        let revision: Int
        let isOn: Bool
        let reports: [CrashReports.Report]
        let deletionFailed: Bool
    }

    private let folder: URL
    private let suite: String?
    private let files = FileManager.default
    private let folderDeletionKey = "crashReports.deleteFolder"
    private let fileDeletionKey = "crashReports.deleteFiles"
    private var consentBegan: ContinuousClock.Instant?
    private var revision = 0

    private var defaults: UserDefaults { UserDefaults(suiteName: suite) ?? .standard }

    init(folder: URL, suite: String?) {
        self.folder = folder
        self.suite = suite
    }

    func start() -> Snapshot {
        if defaults.bool(forKey: CrashReports.switchKey) {
            consentBegan = consentBegan ?? .now
        } else {
            defaults.set(true, forKey: folderDeletionKey)
        }
        return retryDeletion()
    }

    func set(_ on: Bool) -> Snapshot {
        if on {
            if consentBegan == nil {
                consentBegan = .now
                defaults.set(Date.now.timeIntervalSince1970, forKey: CrashReports.sinceKey)
            }
        } else {
            consentBegan = nil
            defaults.set(true, forKey: folderDeletionKey)
            defaults.removeObject(forKey: CrashReports.sinceKey)
        }
        defaults.set(on, forKey: CrashReports.switchKey)
        return retryDeletion()
    }

    func delete(_ reports: [CrashReports.Report]) -> Snapshot {
        let names = Set(defaults.stringArray(forKey: fileDeletionKey) ?? [])
        defaults.set(Array(names.union(reports.map { $0.url.lastPathComponent })), forKey: fileDeletionKey)
        return retryDeletion()
    }

    func retryDeletion() -> Snapshot {
        if defaults.bool(forKey: folderDeletionKey) {
            if remove(folder) {
                defaults.removeObject(forKey: folderDeletionKey)
                defaults.removeObject(forKey: fileDeletionKey)
            }
        } else {
            let names = defaults.stringArray(forKey: fileDeletionKey) ?? []
            let failed = names.filter { !remove(folder.appending(path: $0)) }
            defaults.set(failed, forKey: fileDeletionKey)
        }
        return snapshot()
    }

    func save(_ deliveries: [CrashReports.Delivery], receivedAt: ContinuousClock.Instant) -> Snapshot {
        for delivery in deliveries {
            // A batch received before the latest opt-in cannot enter the store, even if encoding finished after opt-in.
            guard let consentBegan, receivedAt >= consentBegan, defaults.bool(forKey: CrashReports.switchKey),
                  !defaults.bool(forKey: folderDeletionKey) else { break }
            let since = defaults.object(forKey: CrashReports.sinceKey) as? Double
            guard CrashReports.keeps(start: delivery.start, since: since) else { continue }
            let name = CrashReports.fileName(start: delivery.start, kinds: delivery.kinds)
            guard !(defaults.stringArray(forKey: fileDeletionKey) ?? []).contains(name) else { continue }
            do {
                try files.createDirectory(at: folder, withIntermediateDirectories: true)
                try delivery.data.write(to: folder.appending(path: name), options: .atomic)
            } catch {
                // A report the app could not write is absent from the list.
            }
        }
        return snapshot()
    }

    private func remove(_ url: URL) -> Bool {
        do {
            try files.removeItem(at: url)
            return true
        } catch let error as CocoaError where error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile {
            return true
        } catch {
            return false
        }
    }

    private func snapshot() -> Snapshot {
        revision += 1
        let isOn = defaults.bool(forKey: CrashReports.switchKey)
        let folderPending = defaults.bool(forKey: folderDeletionKey)
        let pending = Set(defaults.stringArray(forKey: fileDeletionKey) ?? [])
        var reports: [CrashReports.Report] = []
        if isOn && !folderPending {
            let urls = (try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            reports = urls.filter { !pending.contains($0.lastPathComponent) }
                .compactMap(CrashReports.report).sorted { $0.date > $1.date }
        }
        return Snapshot(revision: revision, isOn: isOn, reports: reports, deletionFailed: folderPending || !pending.isEmpty)
    }
}

/// The switch and saved reports are in About on iPhone and iPad and in Settings on Mac.
struct CrashReportsSection: View {
    private let reports = CrashReports.shared

    var body: some View {
        Section {
            Toggle("Save Crash Reports", isOn: Binding(
                get: { reports.isOn },
                set: { on in Task { await reports.set(on) } }
            ))
            .disabled(reports.isChangingConsent)
            if reports.deletionFailed {
                Text("Some crash reports could not be deleted. The app will try again.")
                Button("Retry Deletion") { Task { await reports.retryDeletion() } }
            }
            ForEach(reports.reports) { report in
                ShareLink(item: report.url, subject: Text("\(Product.name) crash report")) {
                    LabeledContent(report.kinds) {
                        Text(report.date, format: .dateTime.month().day().hour().minute())
                    }
                }
            }
            .onDelete { offsets in
                let selected = offsets.map { reports.reports[$0] }
                Task { await reports.delete(selected) }
            }
        } header: {
            Text("Crash Reports")
        } footer: {
            Text("Reports stay on this device. You choose which ones to send. Turning this off deletes saved reports.")
        }
    }
}
