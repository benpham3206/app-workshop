import Foundation

/// A disk in memory, so a history can stop before any write and start again from what is there.
nonisolated final class MemoryDisk: @unchecked Sendable {
    struct Killed: Error {}

    // The runner runs on one thread.
    var files: [String: Data] = [:]
    private(set) var writes = 0
    /// Stop before the write that many writes from now. Nil never stops.
    var killBefore: Int?
    var refuseWrites = false
    /// Paths that cannot be read now, as on a device that is locked. Writing stays open.
    var locked: Set<String> = []

    var steps: VersionedFile.Steps {
        var steps = VersionedFile.Steps()
        steps.write = { [self] data, url, _ in
            if refuseWrites { throw CocoaError(.fileWriteOutOfSpace) }
            if let remaining = killBefore {
                if remaining == 0 {
                    killBefore = nil
                    throw Killed()
                }
                killBefore = remaining - 1
            }
            files[url.path] = data
            writes += 1
        }
        steps.read = { [self] url in
            if locked.contains(url.path) { throw CocoaError(.fileReadNoPermission) }
            guard let data = files[url.path] else { throw CocoaError(.fileReadNoSuchFile) }
            return data
        }
        steps.rename = { [self] from, to in
            files[to.path] = files.removeValue(forKey: from.path)
        }
        return steps
    }
}
