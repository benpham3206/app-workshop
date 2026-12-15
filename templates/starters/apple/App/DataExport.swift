import CoreTransferable
import Foundation
import UniformTypeIdentifiers

/// The export as the share sheet takes it. The file is made when the person picks where it goes.
nonisolated struct DataExport: Transferable {
    let name: String
    let data: @MainActor @Sendable () throws -> Data

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .json) { export in try await export.data() }
            .suggestedFileName { $0.name }
    }
}

/// Everything the person made or chose, as one JSON file they can keep and read without the app.
/// `docs/privacy/PLAN.md` documents the format. Raise `format` when a key changes its meaning.
struct ExportFile {
    var storage = Storage.standard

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
                switch EntryStore(file: storage.url(store.file!)).load() {
                case .entries(let entries): export["results"] = try object(entries)
                case .newer: unread += try whole(store.file!, why: "A newer version of the app saved it.")
                case .locked: throw CocoaError(.fileReadNoPermission)
                }
            case .answers:
                #if MODULE_FIRST_RUN
                switch FirstRunStore(file: storage.url(store.file!)).load() {
                case .saved(let saved):
                    export["answers"] = saved.answers.sorted { $0.key < $1.key }.map { answer($0.key, $0.value) }
                case .newer: unread += try whole(store.file!, why: "A newer version of the app saved it.")
                case .locked: throw CocoaError(.fileReadNoPermission)
                }
                #else
                unread += try whole(store.file!, why: "An earlier version of the app saved it.")
                #endif
            case .crashReports:
                export["crash_reports"] = try crashReports(in: storage.support.appending(path: store.folder!))
            case .badges, .sensors, .reminder, .mascot, .searchIndex:
                break  // Only keys.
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
