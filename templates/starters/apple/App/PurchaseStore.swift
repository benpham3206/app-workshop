#if MODULE_COMMERCE_STOREKIT2
import Foundation
import os

/// What `Purchases` keeps between launches: the purchases the App Store last confirmed, and the moments the rules need to
/// tell how old that answer is. It is `Store.purchases`, one JSON file in Application Support.
///
/// It is a record of what the App Store said, not something the person made. Erase Everything deletes it, and the next launch
/// asks the App Store and writes it again, so erasing never takes away what someone bought. It stays out of backups, so a
/// restored backup cannot bring an old answer, or an older moment, back onto a device.
nonisolated struct PurchaseStore: Sendable {
    let file: URL
    var steps = VersionedFile.Steps()

    static let standard = PurchaseStore(file: Storage.standard.url(Store.purchases.file!))

    private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "app", category: "purchase-store")

    /// The form on disk.
    struct Saved: Codable, Equatable, Sendable {
        var version = Store.purchases.version
        /// Nil until the App Store has answered once.
        var trust: Trust?
        /// The verified purchases of the last answer, and any that arrived since.
        var purchases: [Purchase] = []
    }

    enum Loaded: Equatable {
        /// What was kept, or nothing on a first launch.
        case saved(Saved)
        /// A newer version of the app wrote it. The file is left as it is.
        case newer
        /// It cannot be read now, such as before the device is unlocked.
        case locked
    }

    private var versioned: VersionedFile {
        VersionedFile(
            url: file, version: Store.purchases.version, protection: Store.purchases.protection?.writingOptions ?? [],
            upgrades: [], steps: steps)
    }

    func load() -> Loaded {
        switch versioned.read({ try JSONDecoder().decode(Saved.self, from: $0) }) {
        case .missing:
            return .saved(Saved())
        case .value(let saved):
            return .saved(saved)
        case .newer:
            return .newer
        case .locked:
            return .locked
        case .broken(let error):
            // The file is set aside, and the App Store's next answer writes a new one.
            Self.log.error("Load purchases failed. \(error.localizedDescription, privacy: .private)")
            return .saved(Saved())
        }
    }

    /// Writes the record and keeps it out of backups. False when it could not be written.
    @discardableResult
    func save(_ saved: Saved) -> Bool {
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            try versioned.write(encoder.encode(saved))
            mark()
            return true
        } catch {
            Self.log.error("Save purchases failed. \(error.localizedDescription, privacy: .private)")
            return false
        }
    }

    /// Apple's page for `isExcludedFromBackupKey`, read 2026-12-15, says to set it "each time you save a file because some
    /// common file operations cause this property to reset to false". A mark that fails is logged and never stops a purchase.
    private func mark() {
        do {
            var file = file
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try file.setResourceValues(values)
        } catch {
            Self.log.error("Mark purchases out of backup failed. \(error.localizedDescription, privacy: .private)")
        }
    }

    /// Removes the record and every copy beside it. False when a file is still there.
    @discardableResult
    func erase() -> Bool {
        Storage.remove(versioned.all)
    }
}
#endif
