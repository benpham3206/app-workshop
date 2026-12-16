#if MODULE_PENCIL
import CoreGraphics
import Foundation
import ImageIO
import PencilKit
import UniformTypeIdentifiers

/// What a drawing's file holds, read and drawn with PencilKit. PencilKit's data model, `PKDrawing`, is the same on iPhone,
/// iPad, and Mac. Only the canvas that draws on it is not.
nonisolated enum DrawingContent {
    /// The newest PencilKit content version this device can edit, as the number in `PKContentVersion`. The inks of a
    /// version arrive with an OS release, so an older OS cannot edit a drawing that uses the newer ones.
    static var supportedVersion: Int {
        // Version 5 is iOS 27 and macOS 27. Version 4, the Reed Pen, is iOS 26 and macOS 26, the lowest this app runs on.
        if #available(iOS 27.0, macOS 27.0, *) { DrawingRules.newestKnownVersion } else { PKContentVersion.version4.rawValue }
    }

    /// A drawing read from its file and what a person may do with it, or no drawing when the file cannot be read.
    nonisolated struct Opened: Sendable {
        let drawing: PKDrawing?
        let access: DrawingAccess
    }

    /// Reads a drawing's data. Data that PencilKit refuses leaves the file as it is, and nothing here writes it.
    static func open(_ data: Data, supported: Int = supportedVersion) -> Opened {
        guard let drawing = try? PKDrawing(data: data) else { return Opened(drawing: nil, access: .unreadable) }
        let access = DrawingRules.access(required: drawing.requiredContentVersion.rawValue, supported: supported)
        return Opened(drawing: drawing, access: access)
    }

    /// Reads the file off the main thread. A large drawing can take a moment, and the canvas shows when it is read.
    @concurrent
    static func open(file: URL, supported: Int = supportedVersion) async -> Opened {
        guard let data = try? Data(contentsOf: file) else { return Opened(drawing: nil, access: .unreadable) }
        return open(data, supported: supported)
    }

    /// The two small pictures of a drawing, one for a light list and one for a dark one, as PNG data. PencilKit draws black
    /// ink white on a dark list, so one picture would be unreadable on one of the two. A drawing with no strokes gets two
    /// blank ones, so that a drawing that was cleared does not keep the picture of what it held.
    @concurrent
    static func previews(of drawing: PKDrawing) async -> (light: Data, dark: Data)? {
        let rect = DrawingRules.previewRect(for: drawing.bounds) ?? CGRect(x: 0, y: 0, width: 64, height: 64)
        guard let scale = DrawingRules.previewScale(for: rect.size) else { return nil }
        guard let light = await png(of: drawing, from: rect, scale: scale, dark: false),
            let dark = await png(of: drawing, from: rect, scale: scale, dark: true)
        else { return nil }
        return (light, dark)
    }

    /// A drawing at the size it was made, for a Mac window or a printed page: PNG data and the size in points it shows at. Nil
    /// for a drawing with no strokes.
    @concurrent
    static func page(of drawing: PKDrawing, dark: Bool) async -> (png: Data, size: CGSize)? {
        guard let rect = DrawingRules.previewRect(for: drawing.bounds), let scale = DrawingRules.pageScale(for: rect.size),
            let png = await png(of: drawing, from: rect, scale: scale, dark: dark)
        else { return nil }
        return (png, rect.size)
    }

    /// One picture, drawn with the appearance asked for and not the one the process happens to be in.
    static func png(of drawing: PKDrawing, from rect: CGRect, scale: CGFloat, dark: Bool) async -> Data? {
        let width = max(1, Int((rect.width * scale).rounded(.up)))
        let height = max(1, Int((rect.height * scale).rounded(.up)))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        await drawing.draw(in: context, frame: CGRect(x: 0, y: 0, width: width, height: height), from: rect, darkUserInterfaceStyle: dark)
        guard let image = context.makeImage() else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}
#endif
