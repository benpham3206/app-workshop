#if MODULE_PENCIL
import SwiftUI

extension AttachmentKind {
    /// Saved with each drawing, so it never changes.
    static let drawingID = "drawing"

    /// Whether this device has a PencilKit canvas to make one on.
    private static var canDraw: Bool {
        #if os(macOS)
        return false
        #else
        return true
        #endif
    }

    /// A drawing a person makes with Apple Pencil or a finger, and opens again to go on.
    ///
    /// The Add menu offers it where PencilKit has a canvas, which is iPhone and iPad. A Mac cannot make one, and opens, scrolls,
    /// and prints the ones it has.
    static let drawing = AttachmentKind(
        id: drawingID,
        title: "Drawing",
        symbol: "pencil.tip.crop.circle",
        fillsScreen: true,
        isAvailable: { canDraw },
        make: { entry in AnyView(DrawingScreen(entry: entry, attachment: nil)) },
        open: { attachment in AnyView(DrawingScreen(entry: attachment.entry, attachment: attachment)) },
        displayName: { DrawingRules.title(of: $0.info.name) }
    )
}
#endif
