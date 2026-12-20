import CoreTransferable
import Foundation
import UniformTypeIdentifiers

/// The export as the share sheet takes it. The file is made when the person picks where it goes.
nonisolated struct DataExport: Transferable {
    /// The file's name without its extension.
    let name: String
    var storage = Storage.standard
    let data: @MainActor @Sendable () throws -> Data

    #if MODULE_ATTACHMENTS
    /// With attachments the export is a zip: the JSON file, and beside it each attachment as the file it is.
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .zip) { export in
            SentTransferredFile(try await ExportArchive.make(name: export.name, data: export.data(), storage: export.storage))
        }
        .suggestedFileName { $0.name + ".zip" }
    }
    #else
    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .json) { export in try await export.data() }
            .suggestedFileName { $0.name + ".json" }
    }
    #endif
}

#if MODULE_ATTACHMENTS
/// The zip that Export Your Data makes. The share sheet copies it when the person has chosen where it goes, and does not
/// say when. So each one stays in the attachments folder, where Erase Everything and the app's next launch delete it.
nonisolated enum ExportArchive {
    static let folderName = "Exported"

    @concurrent
    static func make(name: String, data: Data, storage: Storage) async throws -> URL {
        let files = FileManager.default
        var all = storage.url(Store.attachments.folder!).appending(path: folderName)
        // A folder for each, so two windows can export at once.
        let folder = all.appending(path: UUID().uuidString)
        let name = EntryAttachment.fileName(name)
        let inside = folder.appending(path: name)
        try files.createDirectory(at: inside, withIntermediateDirectories: true)
        // A backup has the attachments already.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try all.setResourceValues(values)
        try data.write(to: inside.appending(path: name + ".json"), options: .completeFileProtectionUnlessOpen)
        for attachment in AttachmentShelf.all(in: storage) {
            let place = inside.appending(path: path(of: attachment))
            try files.createDirectory(at: place.deletingLastPathComponent(), withIntermediateDirectories: true)
            try files.copyItem(at: attachment.content, to: place)
            for companion in AttachmentShelf.companions(of: attachment) {
                try files.copyItem(at: companion, to: place.deletingLastPathComponent().appending(path: companion.lastPathComponent))
            }
        }
        let zip = folder.appending(path: name + ".zip")
        // The system zips a folder that is read this way, and deletes its zip when the block ends.
        var refused: NSError?
        var moved: Result<Void, any Error> = .failure(CocoaError(.fileWriteUnknown))
        NSFileCoordinator().coordinate(readingItemAt: inside, options: .forUploading, error: &refused) { made in
            moved = Result { try files.copyItem(at: made, to: zip) }
        }
        _ = Storage.remove([inside])
        if let refused { throw refused }
        try moved.get()
        try files.setAttributes([.protectionKey: FileProtectionType.completeUnlessOpen], ofItemAtPath: zip.path(percentEncoded: false))
        return zip
    }

    /// Where an attachment is in the zip. The JSON file names it the same way.
    static func path(of attachment: EntryAttachment, file: String? = nil) -> String {
        "Attachments/\(attachment.entry.uuidString)/\(attachment.id.uuidString)/\(file ?? attachment.info.name)"
    }
}
#endif

/// Everything the person made or chose, as one JSON file they can keep and read without the app.
/// `docs/privacy/PLAN.md` documents the format. Raise `format` when a key changes its meaning.
struct ExportFile {
    var storage = Storage.standard
    /// The results on screen while the disk could not take them (`FirstTask.unsaved`). They go in place of the saved ones.
    var unsavedResults: [Entry]?
    #if MODULE_FIRST_RUN
    /// The answers on screen while the disk could not take them (`FirstRun.unsaved`).
    var unsavedAnswers: [String: FirstRunAnswer]?
    #endif

    static let format = 1

    func data(exported: Date = .now) throws -> Data {
        var export: [String: Any] = [
            "app": Product.name, "format": Self.format, "exported": exported.ISO8601Format(),
        ]
        // Files this build cannot read go in whole, so the export still holds them.
        var unread: [[String: String]] = []
        // No `default`, so a new store does not compile until the export says what it holds.
        for store in Store.allCases {
            switch store {
            case .results:
                #if MODULE_SYNC_CLOUDKIT
                // The results are under the same key as without sync. A file this build cannot read goes in whole.
                let found = SyncedResults.readout(storage: storage)
                if found.isLocked { throw CocoaError(.fileReadNoPermission) }
                if let entries = found.entries { export["results"] = try object(entries) }
                for file in found.unread { unread += try whole(file.name, why: file.why) }
                #else
                switch EntryStore(file: storage.url(store.file!)).load() {
                case .entries(let entries): export["results"] = try object(entries)
                case .newer: unread += try whole(store.file!, why: "A newer version of the app saved it.")
                case .locked: throw CocoaError(.fileReadNoPermission)
                }
                #endif
                if let unsavedResults { export["results"] = try object(unsavedResults) }
            case .sync:
                #if !MODULE_SYNC_CLOUDKIT
                // An app that no longer has the option still exports what an earlier version saved there.
                unread += try wholeFolder(store.folder!, why: "A version of the app with sync saved it.")
                #endif
                break
            case .answers:
                #if MODULE_FIRST_RUN
                switch FirstRunStore(file: storage.url(store.file!)).load() {
                case .saved(let saved):
                    export["answers"] = (unsavedAnswers ?? saved.answers).sorted { $0.key < $1.key }.map { answer($0.key, $0.value) }
                case .newer: unread += try whole(store.file!, why: "A newer version of the app saved it.")
                case .locked: throw CocoaError(.fileReadNoPermission)
                }
                #else
                unread += try whole(store.file!, why: "An earlier version of the app saved it.")
                #endif
            case .crashReports:
                export["crash_reports"] = try crashReports(in: storage.support.appending(path: store.folder!))
            case .purchases:
                #if MODULE_COMMERCE_STOREKIT2
                // What the App Store last said the person bought. It is exported whatever access they have now.
                switch PurchaseStore(file: storage.url(store.file!)).load() {
                case .saved(let saved): if saved.trust != nil { export["purchases"] = try object(saved) }
                case .newer: unread += try whole(store.file!, why: "A newer version of the app saved it.")
                case .locked: throw CocoaError(.fileReadNoPermission)
                }
                #else
                unread += try whole(store.file!, why: "An earlier version of the app saved it.")
                #endif
            case .badges, .sensors, .reminder, .mascot, .liveActivity, .searchIndex, .haptics, .notifications, .alarms, .review,
                .window:
                break  // Only keys.
            case .attachments:
                #if MODULE_ATTACHMENTS
                // The files themselves go beside this one, in the zip.
                let attachments = AttachmentShelf.all(in: storage)
                if !attachments.isEmpty {
                    export["attachments"] = attachments.map { attachment in
                        var listed: [String: Any] = [
                            "result": attachment.entry.uuidString, "kind": attachment.info.kind, "name": attachment.info.name,
                            "added": attachment.info.added.ISO8601Format(), "file": ExportArchive.path(of: attachment),
                        ]
                        // Files that go with the content, such as a recording's words.
                        let beside = AttachmentShelf.companions(of: attachment).map { ExportArchive.path(of: attachment, file: $0.lastPathComponent) }
                        if !beside.isEmpty { listed["beside"] = beside }
                        return listed
                    }
                }
                #else
                unread += try wholeFolder(store.folder!, why: "A version of the app with attachments saved it.")
                #endif
            case .articles:
                let file = store.folder! + "/" + Store.articleReadFile
                do {
                    let bytes = try Data(contentsOf: storage.url(file))
                    if let object = try? JSONSerialization.jsonObject(with: bytes) {
                        export["article_reads"] = object
                    } else {
                        unread += try whole(file, why: "The app could not read it.")
                    }
                } catch CocoaError.fileReadNoSuchFile {
                    break
                }
            case .pins:
                break  // Only a key, which `settings` below lists.
            case .glance:
                break  // A copy of the results, which the export holds, and the words choice, which `settings` lists.
            }
            if let file = store.file {
                for name in VersionedFile.asideNames(file) {
                    unread += try whole(name, why: "The app could not read it.")
                }
            }
        }
        var settings: [String: Any] = [:]
        for key in Store.allCases.flatMap(\.keys) {
            if let value = storage.defaults.object(forKey: key) { settings[key] = json(value) }
        }
        #if MODULE_SHORTCUTS && os(macOS)
        if storage.support == Storage.standard.support, let shortcut = StartShortcut.recorded {
            settings["startFromAnywhere"] = try object(shortcut)
        }
        #endif
        export["settings"] = settings
        if !unread.isEmpty { export["files"] = unread }
        return try JSONSerialization.data(withJSONObject: export, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }

    private func object(_ value: some Encodable) throws -> Any {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return try JSONSerialization.jsonObject(with: encoder.encode(value), options: .fragmentsAllowed)
    }

    /// A preference as JSON. Dates and data have no JSON form, so they go in as ISO 8601 and base64.
    private func json(_ preference: Any) -> Any {
        switch preference {
        case let date as Date: date.ISO8601Format()
        case let data as Data: data.base64EncodedString()
        case let list as [Any]: list.map(json)
        case let table as [String: Any]: table.mapValues(json)
        default: preference
        }
    }

    /// The bytes of a file, when it is there.
    private func whole(_ name: String, why: String) throws -> [[String: String]] {
        do {
            return [["name": name, "why": why, "base64": try Data(contentsOf: storage.url(name)).base64EncodedString()]]
        } catch CocoaError.fileReadNoSuchFile {
            return []
        }
    }

    /// The bytes of each file in a folder of Application Support, except the installation token, which holds nothing
    /// of the person's. A store's own file names the token too, and it goes in whole. The token is not a secret: it
    /// tells a restored copy from the original, and nothing reads an export back.
    private func wholeFolder(_ folder: String, why: String) throws -> [[String: String]] {
        let names: [String]
        do {
            names = try FileManager.default.subpathsOfDirectory(atPath: storage.url(folder).path(percentEncoded: false))
                .filter { name in
                    let file = storage.url(folder).appending(path: name)
                    return try file.resourceValues(forKeys: [.isDirectoryKey]).isDirectory != true
                }
        } catch CocoaError.fileReadNoSuchFile {
            return []
        }
        return try names.filter { $0 != Store.installationToken }.sorted().flatMap { try whole(folder + "/" + $0, why: why) }
    }

    private func crashReports(in folder: URL) throws -> [[String: Any]] {
        let files: [URL]
        do {
            files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        } catch CocoaError.fileReadNoSuchFile {
            return []
        }
        return try files.filter { CrashReports.report(at: $0) != nil }.sorted { $0.path < $1.path }.map { file in
            let data = try Data(contentsOf: file)
            // A report that is not JSON goes in as base64, so none is left out.
            let report = (try? JSONSerialization.jsonObject(with: data)) ?? data.base64EncodedString()
            return ["name": file.lastPathComponent, "report": report]
        }
    }

    #if MODULE_FIRST_RUN
    private func answer(_ id: String, _ answer: FirstRunAnswer) -> [String: Any] {
        let question = FirstRunQuestion.all.first { $0.id == id }.map { String(localized: $0.title) }
        let value: Any =
            switch answer {
            case .choice(let choice): choice
            case .day(let day):
                String(format: "%04d-%02d-%02d", day.year, day.month, day.day)  // not shown: the export file's own date form
            case .text(let text): text
            case .ageRange(let from, let through): ["from": from, "through": through].compactMapValues { $0 }
            case .ageNotShared: "not shared"
            }
        return ["id": id, "question": question ?? id, "answer": value]
    }
    #endif
}
