#if MODULE_PHOTOS
import Foundation
import ImageIO

/// Where a picture says it was taken, and taking that out of it.
///
/// A picture a person picked from their library carries its place, and nothing in this app shows the place. What leaves the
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

    /// Whether a picture file says where it was taken.
    static func has(in file: URL) -> Bool {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil) else { return false }
        return (0..<CGImageSourceGetCount(source)).contains { index in
            let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
            return properties?[kCGImagePropertyGPSDictionary] != nil
        }
    }

    /// Takes the place out of a picture file in place, and leaves every other part of the file as it was. A file that has no
    /// place is not touched, and a file that cannot be written without its place throws, so it is not kept with it.
    ///
    /// The copy is lossless where the format allows it, so the pixels are the same. A format that cannot be copied that way
    /// is written again with the place left out.
    static func remove(from file: URL) throws {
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
}
#endif
