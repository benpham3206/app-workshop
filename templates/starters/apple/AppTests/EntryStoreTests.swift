import Foundation
import Testing

@testable import {{TEST_HOST_NAME}}

/// Results outlive the app: saved on every change, read back at launch, never overwritten when unreadable.
@Suite(.needsAnUnlockedScreen)
struct EntryStoreTests {
    /// A store in a folder of its own, so a test never reads the app's real file.
    private func store() -> EntryStore {
        let folder = URL.temporaryDirectory.appending(path: "entry-store-\(UUID().uuidString)")
        return EntryStore(file: folder.appending(path: "entries.json"))
    }

    @Test func aResultIsThereAfterARelaunch() async {
        let store = store()
        let first = FirstTask(store: store) { "kept" }
        await first.start().value

        let relaunched = FirstTask(store: store)
        #expect(relaunched.entries == first.entries)
        #expect(relaunched.entries.map(\.title) == ["kept"])
    }

    @Test func aRemovedResultStaysRemovedAndUndoBringsItBack() async throws {
        let store = store()
        let task = FirstTask(store: store) { "kept" }
        let undo = UndoManager()
        undo.groupsByEvent = false
        await task.start().value
        let entry = try #require(task.entries.first)

        undo.beginUndoGrouping()
        task.remove(entry, undo: undo)
        undo.endUndoGrouping()
        #expect(store.load() == .entries([]))

        undo.undo()
        #expect(store.load() == .entries([entry]))
    }

    @Test func aFileThisBuildCannotReadIsSetAsideNotOverwritten() async throws {
        let store = store()
        try FileManager.default.createDirectory(at: store.file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let unreadable = Data("not the results".utf8)
        try unreadable.write(to: store.file)

        let task = FirstTask(store: store) { "new" }
        #expect(task.entries.isEmpty)
        await task.start().value

        let aside = store.file.deletingPathExtension().appendingPathExtension("unreadable.json")
        #expect(try Data(contentsOf: aside) == unreadable)
        #expect(store.load() == .entries(task.entries))
        #expect(task.entries.map(\.title) == ["new"])
    }
}
