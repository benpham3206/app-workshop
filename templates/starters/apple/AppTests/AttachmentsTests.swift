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

    @Test func anAttachmentIsThereAfterARelaunchWithItsNameAndContent() async throws {
        let added = try await add("the plan", name: "Plan.txt")

        let found = afterRelaunch(latest.id)

        #expect(found == [added])
        #expect(found.first?.info.name == "Plan.txt")
        #expect(words(of: found.first) == "the plan")
        #expect(shelf.attachments(of: task.entries[1].id).isEmpty, "the other result has none")
    }

    @Test func aRemovedAttachmentComesBackWithUndoAndGoesWithRedo() async throws {
        let undo = UndoManager()
        let attachment = try await add()

        shelf.remove(attachment, undo: undo)
        #expect(shelf.attachments(of: latest.id).isEmpty)

        undo.undo()
        #expect(shelf.attachments(of: latest.id).map(\.id) == [attachment.id])
        #expect(words(of: shelf.attachments(of: latest.id).first) == "words")

        undo.redo()
        #expect(shelf.attachments(of: latest.id).isEmpty)
        #expect(afterRelaunch(latest.id).isEmpty)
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

    /// Two Undos in one turn of the run loop. A view sees only the last one, so a shelf that listened to a view would lose
    /// the attachments of the first result.
    @Test func twoResultsThatComeBackAtOnceBothKeepTheirs() async throws {
        let undo = UndoManager()
        undo.groupsByEvent = false
        for result in task.entries {
            try await shelf.add(.data(Data(result.title.utf8)), kind: "file", name: "Title.txt", to: result.id)
        }
        for result in task.entries {
            undo.beginUndoGrouping()
            task.remove(result, undo: undo)
            undo.endUndoGrouping()
        }
        undo.undo()
        undo.undo()

        #expect(task.entries.count == 2)
        for result in task.entries {
            shelf.load(result.id)
            #expect(words(of: shelf.attachments(of: result.id).first) == result.title)
        }
    }

    /// An attachment is taken off, its result is removed, and both come back. The result has a new id by then.
    @Test func anAttachmentTakenOffBeforeItsResultComesBackToIt() async throws {
        let undo = UndoManager()
        undo.groupsByEvent = false
        let attachment = try await add("first off")
        undo.beginUndoGrouping()
        shelf.remove(attachment, undo: undo)
        undo.endUndoGrouping()
        undo.beginUndoGrouping()
        task.remove(latest, undo: undo)
        undo.endUndoGrouping()

        undo.undo()
        undo.undo()

        #expect(shelf.attachments(of: latest.id).map(\.id) == [attachment.id])
        #expect(words(of: shelf.attachments(of: latest.id).first) == "first off")
    }

    @Test func whatWasRemovedIsGoneFromTheDiskAfterTheNextLaunch() async throws {
        let attachment = try await add("private words")
        shelf.remove(attachment)
        #expect(try files().contains { $0.hasSuffix("Plan.txt") }, "an Undo can still ask for it")

        _ = afterRelaunch(latest.id)

        #expect(try files().isEmpty)
    }

    @Test func aRemovedResultsAttachmentsAreGoneAfterTheNextLaunch() async throws {
        try await shelf.add(.data(Data("private words".utf8)), kind: "file", name: "Plan.txt", to: latest.id)
        task.remove(latest)

        _ = afterRelaunch(latest.id)

        #expect(try files().isEmpty)
    }

    /// A launch never takes an attachment away because its result is not in sight, such as while the results are locked.
    @Test func attachmentsOfResultsThatAreNotInSightStay() async throws {
        try await shelf.add(.data(Data("elsewhere".utf8)), kind: "file", name: "Far.txt", to: UUID())

        _ = afterRelaunch(latest.id)

        #expect(try files().contains { $0.hasSuffix("Far.txt") })
    }

    @Test func anAddThatWasCutOffIsNotShown() async throws {
        let attachment = try await add()
        // What a launch finds when the app was closed between the files and the rename.
        let draft = attachment.folder.deletingLastPathComponent().appending(path: "." + UUID().uuidString)
        try FileManager.default.createDirectory(at: draft, withIntermediateDirectories: true)
        try Data("half".utf8).write(to: draft.appending(path: "Half.txt"))

        #expect(afterRelaunch(latest.id).map(\.id) == [attachment.id])
    }

    @Test func whatIsStillBeingAddedWhenEverythingIsErasedIsNotKept() async throws {
        let shelf = shelf
        let entry = latest.id
        let adding = Task { try await shelf.add(.data(Data(count: 4_000_000)), kind: "file", name: "Large.bin", to: entry) }
        await Task.yield()
        shelf.forget()
        _ = storage.erase(.attachments)

        // It can have ended just before the erase, which then removed it, or after, which must not keep it.
        _ = await adding.result

        #expect(shelf.attachments(of: entry).isEmpty)
        #expect(try files().isEmpty)
    }

    @Test func savingOverAnAttachmentThatWasErasedMakesNothing() async throws {
        let attachment = try await add("old")
        try shelf.save(Data("new".utf8), over: attachment)
        #expect(words(of: attachment) == "new")
        #expect(shelf.revisions[attachment.id] == 1)

        shelf.forget()
        _ = storage.erase(.attachments)

        #expect(throws: (any Error).self) { try shelf.save(Data("ghost".utf8), over: attachment) }
        #expect(try files().isEmpty)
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

    @Test func aLongNameKeepsItsExtensionAndFitsTheDisk() async throws {
        let attachment = try await add("long", name: String(repeating: "湾", count: 300) + ".txt")
        #expect(attachment.info.name.utf8.count <= 255)
        #expect(attachment.info.name.hasSuffix(".txt"))
        #expect(words(of: attachment) == "long")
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
