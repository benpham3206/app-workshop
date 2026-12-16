#if MODULE_ATTACHMENTS
import Foundation
import Testing

@testable import {{TEST_HOST_NAME}}

/// What a person puts on a result stays with it: through an edit, a removal and its Undo, and a relaunch. It goes when they
/// erase it, and the export holds it.
@Suite(.needsAnUnlockedScreen)
struct AttachmentsTests {
    /// A folder of its own, so a test never touches the app's attachments.
    private let storage: Storage
    private let shelf: AttachmentShelf
    private let task: FirstTask
    private var latest: Entry { task.entries[0] }

    init() {
        storage = Storage(support: .temporaryDirectory.appending(path: "attachments-\(UUID().uuidString)"), suite: "attachments-\(UUID().uuidString)")
        shelf = AttachmentShelf(storage: storage)
        task = FirstTask(sampleEntries: [Entry(title: "One"), Entry(title: "Two")])
        shelf.follow(task)
    }

    private func add(_ words: String = "words", name: String = "Plan.txt") async throws -> EntryAttachment {
        try await shelf.add(.data(Data(words.utf8)), kind: "file", name: name, to: latest.id)
    }

    private func words(of attachment: EntryAttachment?) -> String? {
        attachment.flatMap { try? Data(contentsOf: $0.content) }.map { String(decoding: $0, as: UTF8.self) }
    }

    /// What a new launch reads, from the disk alone.
    private func afterRelaunch(_ entry: Entry.ID) -> [EntryAttachment] {
        let next = AttachmentShelf(storage: storage)
        next.follow(FirstTask())
        next.load(entry)
        return next.attachments(of: entry)
    }

    @Test func aRemovedResultBringsItsAttachmentsBackUnderItsNewId() async throws {
        let undo = UndoManager()
        let old = latest.id
        let attachment = try await add("kept")

        task.remove(latest, undo: undo)
        #expect(!task.entries.contains { $0.id == old })
        undo.undo()

        let new = latest.id
        #expect(new != old)
        shelf.load(new)
        #expect(shelf.attachments(of: new).map(\.id) == [attachment.id])
        #expect(words(of: shelf.attachments(of: new).first) == "kept")
        #expect(afterRelaunch(new).count == 1)
    }
}
#endif
