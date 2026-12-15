import Foundation

/// How big the file grows with its history, and how long one whole-file save and one load take. The store writes the
/// whole file at each save, so the size of the history is the size of every write.
enum Measure {
    struct Row {
        var revisions: Int
        var bytes: Int
        var encodeAndWrite: Double
        var load: Double
    }

    static let scope = SyncScope(environment: "development", container: "container", account: "x")

    /// A history of `count` edits spread over `items` items, each edit holding about `contentBytes` of text, all of it
    /// sent already, so the pending list is empty as it is at rest.
    static func history(_ count: Int, items: Int = 50, contentBytes: Int = 200) -> SyncState {
        var state = SyncState(writer: SyncID("w1")!)
        let text = String(repeating: "x", count: contentBytes)
        for index in 0..<count {
            _ = try? state.save(item: SyncID("item-\(index % items)")!, revision: SyncID("r\(index)")!, content: .object(["text": .string(text)]))
        }
        state.pending = SyncPending()
        return state
    }

    static func run(counts: [Int], root: URL, repeats: Int = 5) throws -> [Row] {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var rows: [Row] = []
        for count in counts {
            let state = history(count)
            let folder = root.appending(path: "measure-\(count)", directoryHint: .isDirectory)
            let files = SyncFiles(folder: folder, installation: "install", newWriter: { SyncID("w-new")! })
            let store = files.store(for: scope)
            var writes: [Double] = [], loads: [Double] = []
            for _ in 0..<repeats {
                let started = ContinuousClock.now
                try store.save(state)
                writes.append(seconds(ContinuousClock.now - started))
                let loading = ContinuousClock.now
                guard case .file = store.load() else { throw CocoaError(.fileReadCorruptFile) }
                loads.append(seconds(ContinuousClock.now - loading))
            }
            let bytes = try Data(contentsOf: store.url).count
            rows.append(Row(revisions: count, bytes: bytes, encodeAndWrite: median(writes), load: median(loads)))
        }
        return rows
    }

    static func seconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
    }

    static func median(_ values: [Double]) -> Double { values.sorted()[values.count / 2] }
}
