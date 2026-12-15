import Darwin
import Foundation
import os

/// One saved JSON file that carries a version number.
///
/// An older file is upgraded one version at a time, by a pure function for each step. The upgraded
/// copy is written beside it, read back, and only then renamed over it, so a cut at any point
/// leaves the old file or the new one, whole. A file a newer version of the app wrote is left as it
/// is. A file that cannot be parsed is set aside, where a fix can still reach it.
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

    /// The copy an upgrade writes before it replaces the file.
    static func nextName(_ name: String) -> String {
        (name as NSString).deletingPathExtension + ".next.json"
    }

    /// Where a file that cannot be parsed goes.
    static func asideName(_ name: String) -> String {
        (name as NSString).deletingPathExtension + ".unreadable.json"
    }

    private func beside(_ name: (String) -> String) -> URL {
        url.deletingLastPathComponent().appending(path: name(url.lastPathComponent))
    }

    /// The file and the copies beside it.
    var all: [URL] { [url, beside(Self.nextName), beside(Self.asideName)] }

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
                try steps.rename(url, beside(Self.asideName))
            } catch {
                // It could not be moved, so leave it where it is and write nothing over it.
                return .locked
            }
            return .broken(error)
        }
    }

    /// Writes beside the old file, reads that copy back, and renames it over the old one. When a
    /// step fails, the old file stays, and the next save or launch writes the new form.
    private func replace(with data: Data) {
        let next = beside(Self.nextName)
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
    func write(_ data: Data) throws {
        // Nothing to read means the file is missing or locked. Only a newer file stops the write.
        if let old = try? steps.read(url), let found = try? Self.version(of: old), found > version {
            throw NewerFile()
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try steps.write(data, url, protection.union(.atomic))
    }
}
