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

    @Test func whatWasRemovedIsGoneFromTheDiskAfterTheNextLaunch() async throws {
        let attachment = try await add("private words")
        shelf.remove(attachment)
        #expect(try files().contains { $0.hasSuffix("Plan.txt") }, "an Undo can still ask for it")

        _ = afterRelaunch(latest.id)

        #expect(try files().isEmpty)

        try await shelf.add(.data(Data("private words".utf8)), kind: "file", name: "Plan.txt", to: latest.id)
        task.remove(latest)

        _ = afterRelaunch(latest.id)

        #expect(try files().isEmpty, "a removed result's attachments go too")
    }

    /// A launch never takes an attachment away because its result is not in sight, such as while the results are locked.
    @Test func attachmentsOfResultsThatAreNotInSightStay() async throws {
        try await shelf.add(.data(Data("elsewhere".utf8)), kind: "file", name: "Far.txt", to: UUID())

        _ = afterRelaunch(latest.id)

        #expect(try files().contains { $0.hasSuffix("Far.txt") })
    }

    @Test(arguments: [
        ("../../entries.json", "..-..-entries.json"), ("info.json", "File info.json"), ("PREVIEW.png", "File PREVIEW.png"),
        (".hidden", "File .hidden"), ("   ", "File "), ("a/b:c.txt", "a-b-c.txt"), ("東京湾の計画.pdf", "東京湾の計画.pdf"),
    ])
    func aNameCannotLeaveItsFolderOrStandForAnother(_ given: String, _ expected: String) {
        let name = EntryAttachment.fileName(given)
        #expect(name == expected || name == "File " + expected)
        #expect(!name.contains("/") && !name.hasPrefix("."))
    }

    @Test func theExportHoldsEachAttachmentAsTheFileItIs() async throws {
        let attachment = try await add("in the zip", name: "Plan.txt")
        let removed = try await add("not in it", name: "Gone.txt")
        shelf.remove(removed)
        _ = EntryStore(file: storage.url(Store.results.file!)).save(task.entries)

        let json = try ExportFile(storage: storage).data()
        let zip = try await ExportArchive.make(name: "Try Data", data: json, storage: storage)

        let read = try #require(try JSONSerialization.jsonObject(with: json) as? [String: Any])
        let listed = try #require(read["attachments"] as? [[String: String]])
        #expect(listed.map { $0["file"] } == [ExportArchive.path(of: attachment)])
        #expect(listed.first?["result"] == latest.id.uuidString)
        #expect(zip.lastPathComponent == "Try Data.zip")
        let bytes = try Data(contentsOf: zip)
        #expect(bytes.starts(with: Data("PK".utf8)))
        // A zip keeps the names of its files readable.
        #expect(bytes.range(of: Data("Plan.txt".utf8)) != nil)
        #expect(bytes.range(of: Data("Gone.txt".utf8)) == nil)

        _ = afterRelaunch(latest.id)
        #expect(!FileManager.default.fileExists(atPath: zip.path(percentEncoded: false)), "the zip holds everything, so it does not stay")
        #expect(FileManager.default.fileExists(atPath: attachment.content.path(percentEncoded: false)))
    }

    /// Every file under the attachments folder.
    private func files() throws -> [String] {
        let root = storage.url(Store.attachments.folder!)
        guard FileManager.default.fileExists(atPath: root.path(percentEncoded: false)) else { return [] }
        return try FileManager.default.subpathsOfDirectory(atPath: root.path(percentEncoded: false)).filter { path in
            try root.appending(path: path).resourceValues(forKeys: [.isDirectoryKey]).isDirectory != true
        }
    }
}
#endif
