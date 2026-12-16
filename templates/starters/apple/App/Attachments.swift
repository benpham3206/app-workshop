#if MODULE_ATTACHMENTS
import Foundation
import os

/// One thing a person put on a result: a file, and with other modules a drawing, a picture, or a recording.
///
/// It has a folder of its own, `Attachments/<result>/<attachment>/`, with `info.json` and its content in it. Nothing else
/// lists the attachments, so no list can disagree with what is on the disk.
nonisolated struct EntryAttachment: Identifiable, Hashable, Sendable {
    let id: UUID
    let entry: Entry.ID
    /// Where it is now. It changes when Undo brings the result back under a new id.
    let folder: URL
    let info: Info

    /// What `info.json` holds.
    struct Info: Codable, Hashable, Sendable {
        var version = Store.attachments.version
        /// An `AttachmentKind.id`. A kind this build does not know still opens in the system's preview.
        let kind: String
        /// The name of the content's file, which is also the name the person reads.
        let name: String
        let added: Date
    }

    var content: URL { folder.appending(path: info.name) }
    /// A small picture of the content, written by a kind whose file the system cannot draw.
    var preview: URL { folder.appending(path: Self.previewName) }
    /// The same picture for a dark list, from a kind whose picture changes with the appearance.
    var darkPreview: URL { folder.appending(path: Self.darkPreviewName) }

    static let infoName = "info.json"
    static let previewName = "preview.png"
    static let darkPreviewName = "preview-dark.png"

    /// `name` as a file name that can stand beside `info.json`. The end is kept when it is too long, with its extension.
    static func fileName(_ name: String) -> String {
        var safe = name.components(separatedBy: CharacterSet(charactersIn: "/:\0").union(.newlines)).joined(separator: "-")
        safe = safe.trimmingCharacters(in: .whitespaces)
        if safe.isEmpty || safe.hasPrefix(".") || [infoName, previewName, darkPreviewName].contains(safe.lowercased()) { safe = "File " + safe }
        let end = (safe as NSString).pathExtension
        var stem = (safe as NSString).deletingPathExtension
        // A file name holds 255 bytes, and one letter can take many.
        while stem.utf8.count + end.utf8.count > 250, !stem.isEmpty { stem.removeLast() }
        return end.isEmpty ? stem : stem + "." + end
    }
}

/// Every result's attachments: adds, changes, and removes them, and reads them from the disk.
///
/// It follows the results through `ResultFollower`. A removed result's attachments wait in `Attachments/Removed` until the
/// app's next launch, so Undo brings them back with it.
@Observable
final class AttachmentShelf: ResultFollower {
    /// What a person adds: bytes the app made, or a file it can read.
    nonisolated enum Content: Sendable {
        case data(Data)
        /// A file that stays where it is, such as one the person picked.
        case copy(of: URL)
        /// A file the app made and gives away, such as a recording that just ended.
        case move(URL)
    }

    /// Erase Everything ran while this was being added, so it was not kept.
    nonisolated struct Erased: Error {}

    private var loaded: [Entry.ID: [EntryAttachment]] = [:]
    /// A result that Undo brought back has a new id. An Undo that was set up under the old one finds it here.
    @ObservationIgnored private var renamed: [Entry.ID: Entry.ID] = [:]
    @ObservationIgnored private var erasures = 0
    @ObservationIgnored private let undoManagers = NSHashTable<UndoManager>.weakObjects()
    @ObservationIgnored private let root: URL

    private nonisolated static let removedName = "Removed"
    private nonisolated static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "app", category: "attachments")

    init(storage: Storage = .standard) {
        root = storage.url(Store.attachments.folder!)
    }

    private var removed: URL { root.appending(path: Self.removedName) }

    private func folder(_ entry: Entry.ID) -> URL { root.appending(path: entry.uuidString) }

    /// A result's attachments, the oldest first. Empty until `load` has read them.
    func attachments(of entry: Entry.ID) -> [EntryAttachment] { loaded[entry] ?? [] }

    /// Reads a result's attachments from the disk. Call when the result comes on screen.
    func load(_ entry: Entry.ID) {
        loaded[entry] = Self.read(folder(entry), entry: entry)
    }

    /// Every result's attachments, for the export. What waits for an Undo is not among them.
    nonisolated static func all(in storage: Storage) -> [EntryAttachment] {
        let root = storage.url(Store.attachments.folder!)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: root.path(percentEncoded: false))) ?? []
        return names.sorted().compactMap(UUID.init(uuidString:)).flatMap { read(root.appending(path: $0.uuidString), entry: $0) }
    }

    nonisolated static func read(_ folder: URL, entry: Entry.ID) -> [EntryAttachment] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? []
        return names.compactMap { name in
            guard let id = UUID(uuidString: name) else { return nil }
            let own = folder.appending(path: name)
            do {
                let data = try Data(contentsOf: own.appending(path: EntryAttachment.infoName))
                let info = try JSONDecoder().decode(EntryAttachment.Info.self, from: data)
                return EntryAttachment(id: id, entry: entry, folder: own, info: info)
            } catch {
                log.error("Read attachment failed. \(error.localizedDescription, privacy: .private)")
                return nil
            }
        }
        .sorted { ($0.info.added, $0.id.uuidString) < ($1.info.added, $1.id.uuidString) }
    }

    // MARK: Add, change, and remove

    /// Puts something on a result. Large files are copied off the main thread. It appears whole or not at all: it is
    /// written under a name that `read` skips, and renamed when every file is there.
    @discardableResult
    func add(
        _ content: Content, kind: String, name: String, preview: Data? = nil, darkPreview: Data? = nil, to entry: Entry.ID,
        at date: Date = .now
    ) async throws -> EntryAttachment {
        let before = erasures
        let info = EntryAttachment.Info(kind: kind, name: EntryAttachment.fileName(name), added: date)
        let id = UUID()
        let parent = folder(entry)
        let own = try await Self.write(content, info: info, previews: (preview, darkPreview), as: id, in: parent)
        guard erasures == before else {
            _ = Storage.remove([own])
            rmdir(parent.path(percentEncoded: false))  // Only when it is empty.
            rmdir(root.path(percentEncoded: false))
            throw Erased()
        }
        let attachment = EntryAttachment(id: id, entry: entry, folder: own, info: info)
        loaded[entry, default: []].append(attachment)
        return attachment
    }

    @concurrent
    private nonisolated static func write(
        _ content: Content, info: EntryAttachment.Info, previews: (light: Data?, dark: Data?), as id: UUID, in parent: URL
    ) async throws -> URL {
        let files = FileManager.default
        let draft = parent.appending(path: "." + id.uuidString)
        let own = parent.appending(path: id.uuidString)
        do {
            try files.createDirectory(at: draft, withIntermediateDirectories: true)
            let target = draft.appending(path: info.name)
            switch content {
            case .data(let data):
                try data.write(to: target, options: options)
            case .copy(of: let source):
                // A file from another app's folder opens only between these two calls.
                let isScoped = source.startAccessingSecurityScopedResource()
                defer { if isScoped { source.stopAccessingSecurityScopedResource() } }
                try files.copyItem(at: source, to: target)
                try protect(target)
            case .move(let source):
                try files.moveItem(at: source, to: target)
                try protect(target)
            }
            try previews.light?.write(to: draft.appending(path: EntryAttachment.previewName), options: options)
            try previews.dark?.write(to: draft.appending(path: EntryAttachment.darkPreviewName), options: options)
            try JSONEncoder().encode(info).write(to: draft.appending(path: EntryAttachment.infoName), options: options)
            try files.moveItem(at: draft, to: own)
            return own
        } catch {
            log.error("Add attachment failed. \(error.localizedDescription, privacy: .private)")
            try? files.removeItem(at: draft)
            throw error
        }
    }

    private nonisolated static var options: Data.WritingOptions {
        [.atomic, Store.attachments.protection?.writingOptions ?? []]
    }

    /// Gives a copied or moved file the class the store declares. It comes with the one it had where it was.
    private nonisolated static func protect(_ file: URL) throws {
        guard let protection = Store.attachments.protection else { return }
        try FileManager.default.setAttributes([.protectionKey: protection], ofItemAtPath: file.path(percentEncoded: false))
    }

    /// Writes new content over an attachment's own, for a kind the person changes in place, such as a drawing. It throws
    /// when the attachment is gone, and makes nothing again that was removed or erased.
    func save(_ data: Data, preview: Data? = nil, darkPreview: Data? = nil, over attachment: EntryAttachment) throws {
        let folder = current(attachment)
        guard FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)) else { throw CocoaError(.fileNoSuchFile) }
        try data.write(to: folder.appending(path: attachment.info.name), options: Self.options)
        try preview?.write(to: folder.appending(path: EntryAttachment.previewName), options: Self.options)
        try darkPreview?.write(to: folder.appending(path: EntryAttachment.darkPreviewName), options: Self.options)
        revisions[attachment.id, default: 0] += 1
    }

    /// Gives an attachment another name, and its content file with it. A crash leaves the old name or the new one, never
    /// neither: the content is linked under the new name before `info.json` names it, and the old name goes last. It throws
    /// when the attachment is gone, and returns the attachment as it is now.
    @discardableResult
    func rename(_ attachment: EntryAttachment, to name: String) throws -> EntryAttachment {
        let folder = current(attachment)
        let files = FileManager.default
        guard files.fileExists(atPath: folder.path(percentEncoded: false)) else { throw CocoaError(.fileNoSuchFile) }
        let new = EntryAttachment.fileName(name)
        guard new != attachment.info.name else { return attachment }
        let info = EntryAttachment.Info(version: attachment.info.version, kind: attachment.info.kind, name: new, added: attachment.info.added)
        let old = folder.appending(path: attachment.info.name)
        let target = folder.appending(path: new)
        // The disk may not tell `plan` from `Plan`, and then the file is moved, not linked beside itself.
        let sameFile = new.lowercased() == attachment.info.name.lowercased()
        if sameFile { try files.moveItem(at: old, to: target) } else { try files.linkItem(at: old, to: target) }
        try JSONEncoder().encode(info).write(to: folder.appending(path: EntryAttachment.infoName), options: Self.options)
        if !sameFile { try? files.removeItem(at: old) }
        let renamed = EntryAttachment(id: attachment.id, entry: attachment.entry, folder: folder, info: info)
        let entry = latest(attachment.entry)
        if let index = loaded[entry]?.firstIndex(where: { $0.id == attachment.id }) { loaded[entry]?[index] = renamed }
        revisions[attachment.id, default: 0] += 1
        return renamed
    }

    /// Writes another file into an attachment's folder, beside its content, such as a recording's words. It throws when the
    /// attachment is gone, so it makes nothing again that was removed or erased, and when the name could stand for another
    /// file of the attachment. A name that starts with a dot is the app's own, and the export leaves it out.
    func write(_ data: Data, named file: String, beside attachment: EntryAttachment) throws {
        let folder = current(attachment)
        let taken = [EntryAttachment.infoName, EntryAttachment.previewName, attachment.info.name]
        guard !file.isEmpty, !file.contains("/"), !file.contains("\0"), !taken.contains(file) else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        guard FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)) else { throw CocoaError(.fileNoSuchFile) }
        try data.write(to: folder.appending(path: file), options: Self.options)
    }

    /// The files that go with an attachment's content, such as a recording's words, for the export. `info.json`, the preview,
    /// and a name that starts with a dot belong to the app.
    nonisolated static func companions(of attachment: EntryAttachment) -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: attachment.folder.path(percentEncoded: false))) ?? []
        let own = [EntryAttachment.infoName, EntryAttachment.previewName, attachment.info.name]
        return names.filter { !$0.hasPrefix(".") && !own.contains($0) }.sorted().map { attachment.folder.appending(path: $0) }
    }

    /// How often each attachment's content was saved since launch, so a picture of it knows when to draw again.
    private(set) var revisions: [EntryAttachment.ID: Int] = [:]

    /// Takes an attachment off its result. With an undo manager, Undo puts it back and Redo takes it off again.
    func remove(_ attachment: EntryAttachment, undo: UndoManager? = nil) {
        guard move(current(attachment), to: removed.appending(path: attachment.id.uuidString)) else { return }
        let entry = latest(attachment.entry)
        loaded[entry]?.removeAll { $0.id == attachment.id }
        if let undo { undoManagers.add(undo) }
        undo?.registerUndo(withTarget: self) { $0.putBack(attachment, undo: undo) }
    }

    private func putBack(_ attachment: EntryAttachment, undo: UndoManager?) {
        let entry = latest(attachment.entry)
        guard move(removed.appending(path: attachment.id.uuidString), to: folder(entry).appending(path: attachment.id.uuidString)) else { return }
        load(entry)
        undo?.registerUndo(withTarget: self) { $0.remove(attachment, undo: undo) }
    }

    /// The folder an attachment is in now, also when its result came back under a new id since.
    private func current(_ attachment: EntryAttachment) -> URL {
        folder(latest(attachment.entry)).appending(path: attachment.id.uuidString)
    }

    private func latest(_ entry: Entry.ID) -> Entry.ID {
        var id = entry
        while let next = renamed[id] { id = next }
        return id
    }

    // MARK: Follow the results

    /// Hears of each result that is removed or comes back, and deletes what was removed, and what was exported, before this
    /// launch. No Undo outlives the app, so none can ask for it. Every window calls this, and only the first call does
    /// anything.
    func follow(_ task: FirstTask) {
        guard task.tell(self) else { return }
        // It never works out from the results which attachments have none. While the results are locked, or belong to
        // another account, that would delete a person's files for being out of sight.
        _ = Storage.remove([removed, root.appending(path: ExportArchive.folderName)])
    }

    func resultWasRemoved(_ entry: Entry.ID) {
        loaded[entry] = nil
        move(folder(entry), to: removed.appending(path: entry.uuidString))
    }

    func resultCameBack(_ restoration: EntryRestoration) {
        renamed[restoration.old] = restoration.new
        let waiting = removed.appending(path: restoration.old.uuidString)
        let place = FileManager.default.fileExists(atPath: waiting.path(percentEncoded: false)) ? waiting : folder(restoration.old)
        move(place, to: folder(restoration.new))
    }

    /// Moves a folder that may not be there. False when nothing was moved.
    @discardableResult
    private func move(_ from: URL, to: URL) -> Bool {
        do {
            try FileManager.default.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: from, to: to)
            return true
        } catch CocoaError.fileNoSuchFile, CocoaError.fileReadNoSuchFile {
            return false  // The result had no attachments.
        } catch {
            Self.log.error("Move attachments failed. \(error.localizedDescription, privacy: .private)")
            return false
        }
    }

    /// Forgets what is in memory, for Erase Everything. `Storage.erase` then deletes the folder.
    func forget() {
        erasures += 1
        loaded = [:]
        renamed = [:]
        revisions = [:]
        for manager in undoManagers.allObjects { manager.removeAllActions(withTarget: self) }
    }
}
#endif
