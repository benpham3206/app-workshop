#if MODULE_ATTACHMENTS
import SwiftUI
import UniformTypeIdentifiers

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
    /// A system screen that the Add menu opens by itself, such as the photo picker, in place of a screen of the kind's own.
    /// The view is out of sight and shows nothing: it presents the system's screen while the binding is true, and gives what
    /// comes back to the window's `AttachmentIntake`, which is in the environment.
    var presents: ((Entry.ID, Binding<Bool>) -> AnyView)?
    /// Whether this kind keeps a file of this type as its own when one is picked, dropped, or pasted. The first kind that says
    /// yes takes it, and a file that none takes is kept as a file.
    var takes: ((UTType?) -> Bool)?
    /// What to do to a file this kind takes before it is kept, off the main thread, such as taking the place out of a picture or a video.
    /// A file that cannot be changed is not kept.
    var prepare: (@Sendable (URL) async throws -> Void)?

    /// A file the person picked. `AttachmentsSection` opens the system's file browser for it.
    static let file = "file"

    /// The kinds this app has, in the order the Add menu shows them.
    static var all: [AttachmentKind] {
        var kinds: [AttachmentKind] = []
        #if MODULE_PENCIL
        kinds.append(.drawing)
        #endif
        #if MODULE_PHOTOS
        kinds.append(.photoLibrary)
        #if os(iOS)
        kinds += [.takePhoto, .recordVideo]
        #endif
        #endif
        #if MODULE_SCANS && os(iOS)
        kinds.append(.scan)
        #endif
        #if MODULE_VOICE
        kinds.append(.voice)
        #endif
        return kinds
    }

    static func named(_ id: String) -> AttachmentKind? { all.first { $0.id == id } }
}
#endif
