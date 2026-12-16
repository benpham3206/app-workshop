#if MODULE_SYNC_CLOUDKIT
import Foundation
import os

/// The token that names this installation: a small file in `Sync/`, beside the stores, marked out of backup.
///
/// A store file records the token of the installation that wrote it. A file that comes back from a backup finds no token,
/// or another one, because the mark kept the token out of the backup. The core then opens the file under a new writer,
/// so a restored copy never reuses a counter that the installation spent after the backup was made. It is not in the
/// Keychain, because an item there can come back with a backup of the same device.
///
/// Apple's page for `isExcludedFromBackupKey`, read 2026-12-15, says "Set this property each time you save a file because
/// some common file operations cause this property to reset to false.":
/// https://developer.apple.com/documentation/foundation/urlresourcekey/isexcludedfrombackupkey
/// A write in one step is such an operation, so the mark is set after the write. A stop between the write and the mark,
/// or a mark that fails, would leave a token that goes into every backup, so the mark is set again each time the token is
/// read. A mark that cannot be set is logged and never stops the store from opening.
nonisolated enum SyncToken {
    /// The file exists and cannot be read now, such as before the device is unlocked. A new token is never made over it.
    struct Unreadable: Error {}

    private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "app", category: "sync-token")

    /// Reads the token, or writes one, and marks it out of backup either way.
    static func load(
        in folder: URL, protection: Data.WritingOptions, steps: VersionedFile.Steps, exclude: (URL) throws -> Void,
        make: () -> String
    ) throws -> String {
        let file = folder.appending(path: Store.installationToken)
        do {
            let data = try steps.read(file)
            if let token = String(data: data, encoding: .utf8), SyncID(token) != nil {
                mark(file, with: exclude)
                return token
            }
            // Not a token. Writing a new one below makes this file's results open under a new writer, and loses nothing.
        } catch CocoaError.fileReadNoSuchFile {
            // The first launch with the option, or a restore: a backup leaves the token out.
        } catch {
            throw Unreadable()
        }
        let token = make()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try steps.write(Data(token.utf8), file, protection.union(.atomic))
        mark(file, with: exclude)
        return token
    }

    private static func mark(_ file: URL, with exclude: (URL) throws -> Void) {
        do {
            try exclude(file)
        } catch {
            log.error("Mark sync token out of backup failed. \(error.localizedDescription, privacy: .private)")
        }
    }

    /// Keeps a file out of backups. Call it after each write of the file.
    static func excludeFromBackup(_ file: URL) throws {
        var file = file
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try file.setResourceValues(values)
    }
}
#endif
