#if MODULE_PHOTOS
import AVFoundation
import ImageIO

/// Where a picture or a video says it was taken, and taking that out of it.
///
/// A picture or a video a person picked from their library carries its place, and nothing in this app shows the place. What leaves the
/// app leaves as the stored file: the system preview's own Share button, an export, a drag to another app. So the stored
/// file does not carry it. The person's library still does, and keeps the original.
nonisolated enum PhotoLocation {
    /// Whether the product keeps a picture's place in the copy it stores. A builder who shows a map of where a picture was
    /// taken sets this to true, and then owns what Share and Export send.
    static let keeps = false

    enum Failure: Error {
        /// The file is not a picture ImageIO can read and write.
        case unreadable
        /// The place was in the file and is still in it, so the file is not kept.
        case notRemoved
    }

    /// Takes the place out of a picture or a video. A file that has none is not touched, and one that cannot be written without
    /// its place throws, so it is not kept with it.
    static func remove(from file: URL) async throws {
        if let source = CGImageSourceCreateWithURL(file as CFURL, nil), CGImageSourceGetCount(source) > 0 {
            try removeFromPicture(file)
        } else {
            try await removeFromVideo(file)
        }
    }

    /// Whether a picture file says where it was taken.
    static func has(in file: URL) -> Bool {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil) else { return false }
        return (0..<CGImageSourceGetCount(source)).contains { index in
            let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
            return properties?[kCGImagePropertyGPSDictionary] != nil
        }
    }

    /// Leaves every other part of the picture as it was.
    ///
    /// The copy is lossless where the format allows it, so the pixels are the same. A format that cannot be copied that way
    /// is written again with the place left out.
    private static func removeFromPicture(_ file: URL) throws {
        guard has(in: file) else { return }
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil), let type = CGImageSourceGetType(source) else {
            throw Failure.unreadable
        }
        let files = FileManager.default
        let output = file.deletingLastPathComponent().appending(path: "Without-" + UUID().uuidString)
        defer { try? files.removeItem(at: output) }
        let count = CGImageSourceGetCount(source)
        let options: CFDictionary = [kCGImageMetadataShouldExcludeGPS: true] as CFDictionary

        func write(_ body: (CGImageDestination) -> Bool) -> Bool {
            guard let destination = CGImageDestinationCreateWithURL(output as CFURL, type, count, nil) else { return false }
            return body(destination) && CGImageDestinationFinalize(destination)
        }
        let copied = write { CGImageDestinationCopyImageSource($0, source, options, nil) }
        if !copied || has(in: output) {
            try? files.removeItem(at: output)
            let rewritten = write { destination in
                for index in 0..<count { CGImageDestinationAddImageFromSource(destination, source, index, options) }
                return true
            }
            guard rewritten else { throw Failure.unreadable }
        }
        guard !has(in: output) else { throw Failure.notRemoved }
        _ = try files.replaceItemAt(file, withItemAt: output)
    }

    // MARK: Video

    /// Copies the video with Apple's filter for sharing, which leaves out what tells where and by whom it was made. The picture
    /// and the sound are copied as they are, so nothing is compressed again. It needs room for a second copy while it runs.
    private static func removeFromVideo(_ file: URL) async throws {
        let video = try open(file)
        guard try await has(in: video) else { return }
        let files = FileManager.default
        let output = file.deletingLastPathComponent().appending(path: "Without-" + UUID().uuidString)
        defer { try? files.removeItem(at: output) }
        guard let copy = AVAssetExportSession(asset: video, presetName: AVAssetExportPresetPassthrough) else { throw Failure.unreadable }
        copy.metadataItemFilter = .forSharing()
        try await copy.export(to: output, as: try container(of: file))
        guard try await !has(in: try open(output)) else { throw Failure.notRemoved }
        _ = try files.replaceItemAt(file, withItemAt: output)
    }

    static func has(in video: AVURLAsset) async throws -> Bool {
        var items = try await video.load(.metadata)
        for format in try await video.load(.availableMetadataFormats) { items += try await video.loadMetadata(for: format) }
        let places: Set<AVMetadataIdentifier> = [.quickTimeMetadataLocationISO6709, .quickTimeUserDataLocationISO6709, .identifier3GPUserDataLocation]
        return items.contains { $0.commonKey == .commonKeyLocation || $0.identifier.map(places.contains) == true }
    }

    /// A file on its way in has no end to its name, so the app says what it is.
    static func open(_ file: URL) throws -> AVURLAsset {
        AVURLAsset(url: file, options: [AVURLAssetOverrideMIMETypeKey: try container(of: file) == .mov ? "video/quicktime" : "video/mp4"])
    }

    /// QuickTime or MPEG-4, from the brand in the file's first bytes.
    private static func container(of file: URL) throws -> AVFileType {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        let head = try handle.read(upToCount: 12) ?? Data()
        return head.count == 12 && head.suffix(4) == Data("qt  ".utf8) ? .mov : .mp4
    }
}
#endif
