import Foundation
import os

/// What `FirstTask` keeps its results in. `EntryStore` is one JSON file, and an app with the sync option keeps them in
/// `SyncedResults` instead and moves the old file in once.
protocol ResultsStore {
    func load() -> EntryStore.Loaded
    /// Saves what the screen changed. `old` is the results as this store last accepted them, and `new` is the results
    /// on screen now, so what the person removed is exactly what `old` holds and `new` does not. Never work a removal out
    /// from what is stored: a result can reach the store from elsewhere between two saves, and that would remove it.
    ///
    /// False when nothing could be written. The caller then offers the same `old` with the next change, so what could
    /// not be saved goes in with it.
    @discardableResult func save(from old: [Entry], to new: [Entry]) -> Bool
    /// Removes the results and every copy beside them. False when something is still there.
    func erase() -> Bool
}

/// The store this app keeps its results in, and the one a measuring launch uses.
enum AppResults {
    static var standard: any ResultsStore {
        #if MODULE_SYNC_CLOUDKIT
        SyncedResults.standard
        #else
        EntryStore.standard
        #endif
    }
}

/// Where the results are kept between launches: `Store.results`, one JSON file in Application Support.
///
/// `FirstTask` saves after every change, so nobody presses Save, and a crash, a call, or a dead
/// battery loses nothing that was on screen. `VersionedFile` holds the rules that keep the file
/// through an update: it is upgraded in place, a newer version's file is left alone, and a file
/// that cannot be parsed is set aside.
///
/// When a field of `Entry` changes, raise `Store.results.version` and add the step from the old form.
///
/// Replace this with SwiftData or CloudKit when the product needs queries or sync. The watch
/// app and the iPhone app each keep their own file.
struct EntryStore: Sendable, ResultsStore {
    let file: URL
    var steps = VersionedFile.Steps()

    static let standard = EntryStore(file: Storage.standard.url(Store.results.file!))

    private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "app", category: "entry-store")

    enum Loaded: Equatable {
        /// The results, newest first. Empty on a first launch.
        case entries([Entry])
        /// A newer version of the app saved them. The file is left as it is.
        case newer
        /// They cannot be read now, such as before the device is unlocked.
        case locked
    }

    /// The form on disk today. Through 0.2.1 the file held the array alone: version 1.
    private struct Current: Codable {
        var version = Store.results.version
        var entries: [Entry]
    }

    /// Version 2 holds version 1's array, byte for byte, beside its version number.
    nonisolated static func versionTwo(_ old: Data) throws -> Data {
        Data(#"{"version":2,"entries":"#.utf8) + old + Data("}".utf8)
    }

    private var versioned: VersionedFile {
        VersionedFile(
            url: file, version: Store.results.version, protection: Store.results.protection?.writingOptions ?? [],
            upgrades: [Self.versionTwo], steps: steps)
    }

    func load() -> Loaded {
        switch versioned.read({ try JSONDecoder().decode(Current.self, from: $0).entries }) {
        case .missing:
            return .entries([])
        case .value(let entries):
            return .entries(entries)
        case .newer:
            return .newer
        case .locked:
            return .locked
        case .broken(let error):
            Self.log.error("Load entries failed. \(error.localizedDescription, privacy: .private)")
            return .entries([])
        }
    }

    @discardableResult
    func save(_ entries: [Entry]) -> Bool {
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            try versioned.write(encoder.encode(Current(entries: entries)))
            return true
        } catch {
            Self.log.error("Save entries failed. \(error.localizedDescription, privacy: .private)")
            return false
        }
    }

    /// The file holds the whole list, so `old` is not needed.
    @discardableResult
    func save(from old: [Entry], to new: [Entry]) -> Bool {
        save(new)
    }

    /// Removes the results and every copy beside them. False when a file is still there.
    @discardableResult
    func erase() -> Bool {
        Storage.remove(versioned.all)
    }
}
