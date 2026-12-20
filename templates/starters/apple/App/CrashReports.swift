import Darwin
import Foundation
import MetricKit
import SwiftUI

/// The switch, saved reports, and deletion status shown in Settings.
@Observable
final class CrashReports: NSObject, MXMetricManagerSubscriber {
    static let shared = CrashReports { subscriber, enabled in
        if enabled {
            MXMetricManager.shared.add(subscriber)
        } else {
            MXMetricManager.shared.remove(subscriber)
        }
    }
    nonisolated static let switchKey = Store.Key.crashReportsOn
    nonisolated static let sinceKey = Store.Key.crashReportsSince

    nonisolated struct Report: Identifiable, Hashable, Sendable {
        let url: URL
        let date: Date
        let kinds: String
        var id: URL { url }

        /// The kinds in the person's language as one list, such as "Crash and Hang". `kinds` stays the
        /// English words the file name holds.
        var summary: String {
            kinds.components(separatedBy: ", ").map(CrashReports.name(ofKind:)).formatted(.list(type: .and))
        }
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
    private(set) var backupExclusionFailed = false
    private let store: CrashReportStore
    private var revision = 0
    private let changeSubscription: (CrashReports, Bool) -> Void
    private var subscribed = false
    private var deletionRetry: Task<Void, Never>?

    init(
        folder: URL = Storage.standard.support.appending(path: Store.crashReports.folder!, directoryHint: .isDirectory),
        suite: String? = nil, changeSubscription: @escaping (CrashReports, Bool) -> Void
    ) {
        self.changeSubscription = changeSubscription
        self.store = CrashReportStore(folder: folder, suite: suite)
    }

    func start() {
        Task { await startAndWait() }
    }

    func startAndWait() async {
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

    /// For Erase Everything: turns saving off, deletes every saved report, and forgets the answer to
    /// the switch. False when a report could not be deleted; the app tries again, as it does when the
    /// switch turns off.
    func erase() async -> Bool {
        let snapshot = await store.erase()
        apply(snapshot)
        return !snapshot.deletionFailed
    }

    nonisolated func didReceive(_ payloads: [MXDiagnosticPayload]) {
        processDelivery {
            payloads.map {
                Delivery(start: $0.timeStampBegin, kinds: Self.kinds(of: $0), data: $0.jsonRepresentation())
            }
        }
    }

    @discardableResult
    nonisolated func processDelivery(_ encode: () -> [Delivery]) -> Task<Void, Never> {
        let receivedAt = ContinuousClock.now
        let deliveries = encode()
        return Task { await receive(deliveries, receivedAt: receivedAt) }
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
        backupExclusionFailed = snapshot.backupExclusionFailed
        if isOn != subscribed {
            subscribed = isOn
            changeSubscription(self, isOn)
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
            let seconds = Int(name[..<space])
        else { return nil }
        let kinds = String(name[name.index(after: space)...])
        let known = ["Crash", "Hang", "CPU Use", "Disk Writes", "Diagnostics"]
        guard kinds.components(separatedBy: ", ").allSatisfy(known.contains) else { return nil }
        return Report(url: url, date: Date(timeIntervalSince1970: Double(seconds)), kinds: kinds)
    }

    nonisolated static func name(ofKind kind: String) -> String {
        switch kind {
        case "Crash": String(localized: "Crash")
        case "Hang": String(localized: "Hang")
        case "CPU Use": String(localized: "CPU Use")
        case "Disk Writes": String(localized: "Disk Writes")
        case "Diagnostics": String(localized: "Diagnostics")
        default: kind
        }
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
        let backupExclusionFailed: Bool
    }

    private let folder: URL
    private let suite: String?
    private let files = FileManager.default
    /// Ends the name of the copy a save writes: `1765638181 Crash.json.part`.
    private static let copyExtension = "part"
    private let folderDeletionKey = Store.Key.crashReportsDeleteFolder
    private let fileDeletionKey = Store.Key.crashReportsDeleteFiles
    private var backupExclusionFailed = false
    private var deletedAt: [String: ContinuousClock.Instant] = [:]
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
            defaults.set(true, forKey: CrashReports.switchKey)
        } else {
            consentBegan = nil
            deletedAt.removeAll()
            backupExclusionFailed = false
            // The switch goes first, so a kill after any later write leaves a no. A kill after the start time
            // is cleared and before the switch would leave a yes that keeps nothing. start() asks for the
            // removal again at the next launch with the switch off.
            defaults.set(false, forKey: CrashReports.switchKey)
            defaults.set(true, forKey: folderDeletionKey)
            defaults.removeObject(forKey: CrashReports.sinceKey)
        }
        return retryDeletion()
    }

    func erase() -> Snapshot {
        let snapshot = set(false)
        // With no stored answer the switch is off, so nothing about the choice is left behind.
        if !snapshot.deletionFailed { defaults.removeObject(forKey: CrashReports.switchKey) }
        return snapshot
    }

    func delete(_ reports: [CrashReports.Report]) -> Snapshot {
        let cutoff = ContinuousClock.now
        for report in reports {
            deletedAt[report.url.lastPathComponent] = cutoff
        }
        let names = Set(defaults.stringArray(forKey: fileDeletionKey) ?? [])
        defaults.set(Array(names.union(reports.map { $0.url.lastPathComponent })), forKey: fileDeletionKey)
        return retryDeletion()
    }

    func retryDeletion() -> Snapshot {
        if defaults.bool(forKey: folderDeletionKey) {
            if removeReportsFolder() {
                defaults.removeObject(forKey: folderDeletionKey)
                defaults.removeObject(forKey: fileDeletionKey)
            }
        } else {
            let names = defaults.stringArray(forKey: fileDeletionKey) ?? []
            let failed = names.filter { !removeReport(named: $0) }
            defaults.set(failed, forKey: fileDeletionKey)
        }
        if defaults.bool(forKey: CrashReports.switchKey), !defaults.bool(forKey: folderDeletionKey) {
            protectExistingReports()
        }
        return snapshot()
    }

    func save(_ deliveries: [CrashReports.Delivery], receivedAt: ContinuousClock.Instant) -> Snapshot {
        for delivery in deliveries {
            // A batch received before the latest opt-in cannot enter the store, even if encoding finished after opt-in.
            guard let consentBegan, receivedAt >= consentBegan, defaults.bool(forKey: CrashReports.switchKey),
                !defaults.bool(forKey: folderDeletionKey)
            else { break }
            let since = defaults.object(forKey: CrashReports.sinceKey) as? Double
            guard CrashReports.keeps(start: delivery.start, since: since) else { continue }
            let name = CrashReports.fileName(start: delivery.start, kinds: delivery.kinds)
            if let cutoff = deletedAt[name], receivedAt <= cutoff { continue }
            guard !(defaults.stringArray(forKey: fileDeletionKey) ?? []).contains(name) else { continue }
            let url = folder.appending(path: name)
            do {
                try files.createDirectory(at: folder, withIntermediateDirectories: true)
                try excludeFromBackup(folder, isDirectory: true)
            } catch {
                discardUnprotectedReports()
                break
            }
            guard write(delivery.data, to: url) else { continue }
            do {
                try excludeFromBackup(folder, isDirectory: true)
                try excludeFromBackup(url, isDirectory: false)
                backupExclusionFailed = false
            } catch {
                discardUnprotectedReports()
                break
            }
        }
        return snapshot()
    }

    /// Writes a copy beside the report, then renames it, so a save that is cut short leaves no half report.
    /// Data's own atomic write picks a name for its copy that a removal would not know, and a kill leaves it.
    private func write(_ data: Data, to url: URL) -> Bool {
        let copy = url.appendingPathExtension(Self.copyExtension)
        unlink(copy.path)
        do {
            try data.write(to: copy, options: Store.crashReports.protection!.writingOptions.union(.withoutOverwriting))
        } catch {
            unlink(copy.path)
            return false
        }
        guard rename(copy.path, url.path) == 0 else {
            unlink(copy.path)
            return false
        }
        return true
    }

    private func protectExistingReports() {
        do {
            try excludeFromBackup(folder, isDirectory: true)
            let urls = try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            for url in urls {
                if url.pathExtension == Self.copyExtension {
                    _ = removeReport(named: url.lastPathComponent)  // No save is running, so a kill left it.
                } else if CrashReports.report(at: url) != nil {
                    try excludeFromBackup(url, isDirectory: false)
                }
            }
            backupExclusionFailed = false
        } catch let error as CocoaError where error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile {
            // There is no existing report folder to protect.
        } catch {
            discardUnprotectedReports()
        }
    }

    // Apple says common file operations reset this value, so set it again after each save.
    // https://developer.apple.com/documentation/foundation/urlresourcekey/isexcludedfrombackupkey
    // Checked 2026-12-14.
    private func excludeFromBackup(_ url: URL, isDirectory: Bool) throws {
        let kind = try url.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey])
        guard kind.isSymbolicLink == false, (isDirectory ? kind.isDirectory : kind.isRegularFile) == true else {
            throw CocoaError(.fileWriteUnknown)
        }
        var writable = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try writable.setResourceValues(values)
        guard try isMarkedExcluded(url) else {
            throw CocoaError(.fileWriteUnknown)
        }
    }

    // Confirms the exclusion reached the item. A sandboxed Mac app that reads the value through
    // Foundation asks Time Machine's service, and without the service the read can hang. GitHub's
    // macOS runners switch it off (read 2026-12-14):
    // https://github.com/actions/runner-images/blob/main/images/macos/scripts/build/configure-system.sh
    // So on Mac this reads the attribute the value is stored in. Apple's pages name no attribute.
    // macOS 27.0.1 and 27.3 wrote this one on 2026-12-14. If a later release writes another, this
    // returns false, and the app discards the reports and keeps none unprotected.
    private func isMarkedExcluded(_ url: URL) throws -> Bool {
        #if os(macOS)
        url.withUnsafeFileSystemRepresentation { path in
            getxattr(path, "com.apple.metadata:com_apple_backup_excludeItem", nil, 0, 0, XATTR_NOFOLLOW) >= 0
        }
        #else
        var fresh = url
        fresh.removeAllCachedResourceValues()
        return try fresh.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true
        #endif
    }

    private func discardUnprotectedReports() {
        backupExclusionFailed = true
        if !removeReportsFolder() {
            defaults.set(true, forKey: folderDeletionKey)
        }
    }

    // Open the directory without following a link. A retry must use the same directory
    // even if another process replaces its path before the removal.
    private func removeReport(named name: String) -> Bool {
        let directory = open(folder.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard directory >= 0 else { return errno == ENOENT }
        defer { close(directory) }
        return removeReport(named: name, in: directory)
    }

    private func removeReport(named name: String, in directory: Int32) -> Bool {
        let copy = "." + Self.copyExtension
        let report = name.hasSuffix(copy) ? String(name.dropLast(copy.count)) : name
        guard !name.contains("/"), !name.utf8.contains(0),
            CrashReports.report(at: folder.appending(component: report)) != nil
        else { return false }
        return unlinkat(directory, name, 0) == 0 || errno == ENOENT
    }

    private func removeReportsFolder() -> Bool {
        do {
            let directory = open(folder.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
            guard directory >= 0 else { return errno == ENOENT }
            defer { close(directory) }
            let names = try files.contentsOfDirectory(atPath: folder.path)
            let failed = names.filter { !removeReport(named: $0, in: directory) }
            guard failed.isEmpty else { return false }
            return rmdir(folder.path) == 0 || errno == ENOENT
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
        return Snapshot(
            revision: revision, isOn: isOn, reports: reports,
            deletionFailed: folderPending || !pending.isEmpty, backupExclusionFailed: backupExclusionFailed)
    }
}

/// The switch and saved reports are in About on iPhone and iPad and in Settings on Mac.
struct CrashReportsSection: View {
    private let reports = CrashReports.shared

    var body: some View {
        Section {
            Toggle(
                "Save Crash Reports",
                isOn: Binding(
                    get: { reports.isOn },
                    set: { on in Task { await reports.set(on) } }
                )
            )
            .disabled(reports.isChangingConsent)
            if reports.deletionFailed {
                Text("Some crash reports could not be deleted. The app will try again.")
                ActionButton("Retry Deletion") {
                    await reports.retryDeletion()
                    return reports.deletionFailed
                        ? .failed(String(localized: "Some crash reports could not be deleted. The app will try again.")) : .done
                }
            }
            if reports.backupExclusionFailed {
                Text("The app could not exclude crash reports from backup and could not keep them.")
            }
            ForEach(reports.reports) { report in
                ShareLink(item: report.url, subject: Text("\(Product.name) crash report")) {
                    LabeledContent(report.summary) {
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
            Text(
                "The app saves reports on this device and asks the system to exclude them from backups. You choose which reports to send. Turning this off deletes saved reports."
            )
        }
    }
}
