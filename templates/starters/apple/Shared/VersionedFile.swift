import Darwin
import Foundation
import os

/// One saved JSON file that carries a version number.
///
/// An older file is upgraded one version at a time, by a pure function for each step. The upgraded
/// copy is written beside it, read back, and only then renamed over it, so a cut at any point
/// leaves the old file or the new one, whole. A file a newer version of the app wrote is left as it
/// is. A file that cannot be parsed is set aside, where a fix can still reach it, and each one set aside keeps a
/// name of its own up to `asideLimit`.
nonisolated struct VersionedFile: Sendable {
    /// The three disk operations, so a test can stop between any two of them.
    struct Steps: Sendable {
        var write: @Sendable (Data, URL, Data.WritingOptions) throws -> Void = { try $0.write(to: $1, options: $2) }
        var read: @Sendable (URL) throws -> Data = { try Data(contentsOf: $0) }
        /// Replaces whatever is at the second place with the first, all at once.
        var rename: @Sendable (URL, URL) throws -> Void = { from, to in
            guard Darwin.rename(from.path, to.path) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
        }
    }

    enum Contents<Value> {
        case missing
        case value(Value)
        /// A newer version of the app wrote it. It stays byte for byte.
        case newer
        /// It cannot be read now, such as before the device is unlocked. It stays as it is.
        case locked
        /// It was not in this format and has been set aside.
        case broken(any Error)
    }

    /// Thrown by `write` when the file on disk is from a newer version of the app.
    struct NewerFile: Error {}

    let url: URL
    let version: Int
    let protection: Data.WritingOptions
    /// `upgrades[0]` turns version 1 into version 2, `upgrades[1]` turns 2 into 3, and so on.
    let upgrades: [@Sendable (Data) throws -> Data]
    var steps = Steps()

    /// How many unreadable copies of one file are kept. Each copy is as large as the file, and a build that breaks the
    /// file at every launch would add one per launch without a limit. Five holds several real breaks, such as a bad
    /// update and a bad restore, and bounds what they cost. Past it the newest slot is replaced, so the first four
    /// stay, and so does the original from before such a loop began.
    static let asideLimit = 5

    /// The copy an upgrade writes before it replaces the file.
    static func nextName(_ name: String) -> String {
        (name as NSString).deletingPathExtension + ".next.json"
    }

    /// Where the `copy`th file that cannot be parsed goes, counting from 1. The first keeps the name it has always had.
    static func asideName(_ name: String, copy: Int = 1) -> String {
        let stem = (name as NSString).deletingPathExtension
        return copy <= 1 ? stem + ".unreadable.json" : stem + ".unreadable-\(copy).json"
    }

    /// Every name a copy of `name` can have, the unreadable ones in the order they are filled.
    static func asideNames(_ name: String) -> [String] {
        (1...asideLimit).map { asideName(name, copy: $0) }
    }

    private func beside(_ name: String) -> URL {
        url.deletingLastPathComponent().appending(path: name)
    }

    /// The file and every copy beside it.
    var all: [URL] {
        let name = url.lastPathComponent
        return ([name, Self.nextName(name)] + Self.asideNames(name)).map(beside)
    }

    /// A bare array, or an object with no version, is version 1.
    static func version(of data: Data) throws -> Int {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any], let value = object["version"]
        else { return 1 }
        guard let version = value as? Int, version >= 1 else { throw CocoaError(.propertyListReadCorrupt) }
        return version
    }

    /// Reads and decodes the file, upgrading an older one. `decode` must accept the upgraded bytes
    /// before they replace anything.
    func read<Value>(_ decode: (Data) throws -> Value) -> Contents<Value> {
        let old: Data
        do {
            old = try steps.read(url)
        } catch CocoaError.fileReadNoSuchFile {
            return .missing
        } catch {
            return .locked
        }
        do {
            var found = try Self.version(of: old)
            guard found <= version else { return .newer }
            var data = old
            while found < version {
                data = try upgrades[found - 1](data)
                found += 1
            }
            let value = try decode(data)
            if data != old { replace(with: data) }
            return .value(value)
        } catch {
            do {
                try steps.rename(url, nextAside())
            } catch {
                // It could not be moved, so leave it where it is and write nothing over it.
                return .locked
            }
            return .broken(error)
        }
    }

    /// The first unreadable copy's name that nothing holds, or the last one when all are held. A copy that cannot be
    /// read now, such as one on a locked device, counts as held.
    private func nextAside() -> URL {
        let names = Self.asideNames(url.lastPathComponent)
        for name in names {
            do {
                _ = try steps.read(beside(name))
            } catch CocoaError.fileReadNoSuchFile {
                return beside(name)
            } catch {
                continue
            }
        }
        return beside(names[names.count - 1])
    }

    /// Writes beside the old file, reads that copy back, and renames it over the old one. When a
    /// step fails, the old file stays, and the next save or launch writes the new form.
    private func replace(with data: Data) {
        let next = beside(Self.nextName(url.lastPathComponent))
        do {
            try steps.write(data, next, protection)
            guard try steps.read(next) == data else { throw CocoaError(.fileWriteUnknown) }
            try steps.rename(next, url)
        } catch {
            Logger(subsystem: Bundle.main.bundleIdentifier ?? "app", category: "storage")
                .error("Upgrade saved file failed. \(error.localizedDescription, privacy: .private)")
        }
    }

    /// Replaces the file, leaving the old one whole if the write is cut short.
    ///
    /// The rule that protects a newer build's file: nobody calls this before a read in this run has succeeded. Each
    /// caller holds that rule itself, and a test for each says so: `FirstTask` writes only while `stored` is
    /// `.readable`, `FirstRun` only while it is neither locked nor `savedByNewer`, and `SyncCoordinator` only while its
    /// status is `.ready`. A read that succeeded was the one that saw the version, so a caller that holds the rule
    /// never reaches here with a file it could not read.
    ///
    /// This does not refuse a write because the old file cannot be read now. A result can arrive after the person locks
    /// the device, when reading is closed and writing is open, and refusing it would lose the result. The check below
    /// is for a file that became newer after the read, such as one another copy of the app replaced.
    func write(_ data: Data) throws {
        if let old = try? steps.read(url), let found = try? Self.version(of: old), found > version {
            throw NewerFile()
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try steps.write(data, url, protection.union(.atomic))
    }
}
