#if MODULE_ATTACHMENTS
import Foundation
import UniformTypeIdentifiers

/// A file that came from outside the app, such as a picked photo, a dropped file, or a pasted picture. The app owns this
/// copy, and the attachments shelf moves it into its own folder.
nonisolated struct IncomingFile: Sendable, Equatable {
    let url: URL
    /// The name its sender gave it, if the sender gave one.
    let name: String?
    let type: UTType?
}

/// The rules for what arrives from outside, whatever brought it: the order, the names, and what happens when one fails.
nonisolated enum Intake {
    /// What a batch came to.
    struct Report: Equatable, Sendable {
        var added = 0
        var failed = 0
        /// Not tried, because the person stopped the batch or Erase Everything ran.
        var untried = 0

        var hasFailures: Bool { failed > 0 }
    }

    /// Takes the `count` items one after another, in the order given. One that fails is counted and the rest still go on,
    /// so one photo that cannot be read never costs the person the others. A batch that is stopped leaves the rest untried.
    ///
    /// - Parameters:
    ///   - stops: Whether an error means the batch itself ended, as `CancellationError` does, and not that one item failed.
    ///   - each: Takes one item. It is called with an index that rises by one, from zero.
    static func run(
        count: Int, stops: (any Error) -> Bool = { $0 is CancellationError }, each: (Int) async throws -> Void
    ) async -> Report {
        var report = Report()
        for index in 0..<count {
            if Task.isCancelled {
                report.untried = count - index
                break
            }
            do {
                try await each(index)
                report.added += 1
            } catch {
                // A load that was stopped can end with an error of its own, which is not a failure of that item.
                if stops(error) || Task.isCancelled {
                    report.untried = count - index
                    break
                }
                report.failed += 1
            }
        }
        return report
    }

    /// When the item at `index` of a batch was added. Each one is a little later than the one before, because the shelf lists
    /// attachments by when they were added, and two with the same time would come back in an order nobody chose.
    static func date(forItem index: Int, startingAt start: Date) -> Date {
        start.addingTimeInterval(Double(index) * 0.001)
    }
}

/// The name a file is kept under.
nonisolated enum IncomingName {
    /// The words a name starts with when its sender gave none. They are read in the person's language.
    struct Words: Sendable {
        var photo: String
        var video: String
        var file: String

        static var localized: Words {
            Words(
                photo: String(localized: "Photo", comment: "The start of the name of a picture that came with no name, such as 'Photo 2026-12-15 14.30.05'."),
                video: String(localized: "Video", comment: "The start of the name of a video that came with no name, such as 'Video 2026-12-15 14.30.05'."),
                file: String(localized: "File", comment: "The start of the name of a file that came with no name, such as 'File 2026-12-15 14.30.05'."))
        }
    }

    /// The name a file is kept under. A name its sender gave stays as it is, and gets the end its type has when it has
    /// none. A file with no usable name is called by what it is and when it came: `Photo 2026-12-15 14.30.05.heic`. The
    /// second of a batch gets its number, so the names are told apart in a list.
    ///
    /// A name is unusable when it is empty, when it is only an end, or when it is a UUID, which is what the system names a
    /// file it has made up.
    static func make(
        given: String?, type: UTType?, date: Date, number: Int? = nil, timeZone: TimeZone = .current,
        words: Words = .localized
    ) -> String {
        let end = type?.preferredFilenameExtension
        if let given = given?.trimmingCharacters(in: .whitespacesAndNewlines), isUsable(given) {
            let own = (given as NSString).pathExtension
            if !own.isEmpty || end == nil { return given }
            return given + "." + end!
        }
        let start =
            if type?.conforms(to: .movie) == true {
                words.video
            } else if type?.conforms(to: .image) == true {
                words.photo
            } else {
                words.file
            }
        var name = start + " " + stamp(date, in: timeZone)
        if let number, number > 1 { name += " (\(number))" }
        return end.map { name + "." + $0 } ?? name
    }

    private static func isUsable(_ name: String) -> Bool {
        let stem = (name as NSString).deletingPathExtension
        return !stem.isEmpty && UUID(uuidString: stem) == nil
    }

    /// `2026-12-15 14.30.05`, in the same digits for every language, since a file name is something a person may type or
    /// sort. A colon cannot be in a file name.
    static func stamp(_ date: Date, in timeZone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let part = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        func two(_ value: Int?) -> String { String(format: "%02d", value ?? 0) }
        return "\(String(format: "%04d", part.year ?? 0))-\(two(part.month))-\(two(part.day)) \(two(part.hour)).\(two(part.minute)).\(two(part.second))"
    }
}

/// How a file that arrives gets into the app's own hands.
nonisolated enum Staging {
    /// A folder for files on their way in, empty again when the batch ends.
    static func folder(in temporary: URL = FileManager.default.temporaryDirectory) -> URL {
        temporary.appending(path: prefix + UUID().uuidString)
    }

    /// Puts a file the system handed over where the app owns it, and never reads it into memory. A video can be many
    /// gigabytes, so this moves the file, which on one volume costs nothing, and copies it only when the file is the
    /// person's own. Copying an original is how a drop of a file from Files leaves the person their file.
    ///
    /// - Parameters:
    ///   - isOriginal: The file is the person's own, such as one dragged from the Files app, and must stay where it is.
    static func take(_ received: URL, isOriginal: Bool, name: String?, type: UTType?, into folder: URL) throws -> IncomingFile {
        let files = FileManager.default
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        // The received file's own name stays out of it. It can be any text, and the name kept comes from `IncomingName`.
        let own = folder.appending(path: UUID().uuidString)
        if isOriginal {
            try files.copyItem(at: received, to: own)
        } else {
            try files.moveItem(at: received, to: own)
        }
        return IncomingFile(url: own, name: name, type: type)
    }

    /// Puts bytes the app already holds, such as a photo from the camera, where the app owns them like any other arrival.
    static func take(_ data: Data, name: String?, type: UTType?, into folder: URL = folder()) throws -> IncomingFile {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let own = folder.appending(path: UUID().uuidString)
        try data.write(to: own)
        return IncomingFile(url: own, name: name, type: type)
    }

    /// Takes away what is left of a staged file, whether it was added, failed, or was never tried. A folder that is not one
    /// of `folder`'s is left alone.
    static func discard(_ file: IncomingFile) {
        let folder = file.url.deletingLastPathComponent()
        if folder.lastPathComponent.hasPrefix(prefix) { try? FileManager.default.removeItem(at: folder) }
    }

    private static let prefix = "Incoming-"
}
#endif
