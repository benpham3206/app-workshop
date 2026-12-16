#if MODULE_ATTACHMENTS
import SwiftUI

/// One kind of thing a person can put on a result, such as a drawing or a recording.
///
/// A module that brings a kind has it in a file of its own, as an extension with a `static let`, and one line in `all`. The
/// attachments themselves, with their saving, Undo, export, and erase, are the same for every kind.
struct AttachmentKind: Identifiable {
    /// Saved with each attachment, so never change or reuse one that shipped.
    let id: String
    /// What the Add menu calls it.
    let title: LocalizedStringResource
    let symbol: String
    /// Whether the screen that makes one covers the window, as a camera or a canvas does. On a Mac it is always a sheet.
    var fillsScreen = false
    /// Whether this device can make one. The Add menu leaves out what it cannot.
    var isAvailable: () -> Bool = { true }
    /// The screen that makes a new one for a result. It saves through `AttachmentShelf` and closes itself.
    let make: (Entry.ID) -> AnyView
    /// The screen that opens one to change it. Without it, the system's preview shows the content.
    var open: ((EntryAttachment) -> AnyView)?
    /// The name the list shows for one, when it is not the name of its file, such as a file name without its extension.
    var displayName: ((EntryAttachment) -> String)?

    /// A file the person picked. `AttachmentsSection` opens the system's file browser for it.
    static let file = "file"

    /// The kinds this app has, in the order the Add menu shows them.
    static var all: [AttachmentKind] {
        var kinds: [AttachmentKind] = []
        #if MODULE_PENCIL
        kinds.append(.drawing)
        #endif
        return kinds
    }

    static func named(_ id: String) -> AttachmentKind? { all.first { $0.id == id } }
}
#endif
