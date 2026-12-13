import Foundation
import os

/// Where the results are kept between launches: one JSON file in Application Support.
///
/// `FirstTask` saves after every change, so nobody presses Save, and a crash, a call, or a dead
/// battery loses nothing that was on screen. The write is atomic: a save that is cut short
/// leaves the last complete file. A file this build cannot read is set aside, never overwritten.
///
/// Replace this with SwiftData or CloudKit when the product needs queries or sync. The watch
/// app and the iPhone app each keep their own file.
struct EntryStore: Sendable {
    let file: URL

    static let standard = EntryStore(file: .applicationSupportDirectory.appending(path: "entries.json"))

    private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "app", category: "entry-store")

    /// The saved results, newest first. Empty on a first launch.
    func load() -> [Entry] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        do {
            return try JSONDecoder().decode([Entry].self, from: data)
        } catch {
            // The next save would replace the file, so keep what is there where a fix can reach it.
            let aside = file.deletingPathExtension().appendingPathExtension("unreadable.json")
            try? FileManager.default.removeItem(at: aside)
            try? FileManager.default.moveItem(at: file, to: aside)
            Self.log.error("saved results could not be read and were set aside: \(error.localizedDescription, privacy: .public)")
            return []
        }
    }

    func save(_ entries: [Entry]) {
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(entries).write(to: file, options: .atomic)
        } catch {
            Self.log.error("results could not be saved: \(error.localizedDescription, privacy: .public)")
        }
    }
}
