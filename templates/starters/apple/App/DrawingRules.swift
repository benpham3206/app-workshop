#if MODULE_PENCIL
import CoreGraphics
import Foundation

/// What a person can do with a drawing that was opened.
nonisolated enum DrawingAccess: Equatable, Sendable {
    /// Draw on it, and keep what they draw.
    case edit
    /// Look at it, and nothing else. It holds inks that this device's PencilKit does not know, so a save would write less than
    /// the file holds.
    case lookOnly
    /// The file is not a drawing this device can read. It stays on the disk as it is.
    case unreadable
}

/// The rules of a drawing that need no canvas, so that each one is tested without a screen.
nonisolated enum DrawingRules {
    /// The extension of a drawing's file. It is the one the system gives `com.apple.drawing`.
    static let fileExtension = "drawing"

    /// The newest PencilKit content version this app was built to edit, as the number in `PKContentVersion`. Raise it
    /// when an Xcode update adds a version and the app has been tried with it; a test fails until then.
    static let newestKnownVersion = 5

    /// Whether a drawing that needs `required` can be edited by a PencilKit that supports up to `supported`. A newer one
    /// opens to look at. Writing it back would keep only the part this version understands.
    static func access(required: Int, supported: Int) -> DrawingAccess {
        required > supported ? .lookOnly : .edit
    }

    /// The name a person reads for a drawing's file: `Roof plan.drawing` reads as `Roof plan`.
    static func title(of fileName: String) -> String {
        let suffix = "." + fileExtension
        guard fileName.lowercased().hasSuffix(suffix), fileName.count > suffix.count else { return fileName }
        return String(fileName.dropLast(suffix.count))
    }

    /// The file name for a title the person typed, or nil when it is empty and the name stays as it was.
    static func fileName(for title: String) -> String? {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed + "." + fileExtension
    }

    /// The longest side of a small picture, in pixels. It is drawn at the largest text size too.
    static let previewSide: CGFloat = 256

    /// The longest side of a drawing on a Mac window or a printed page, in pixels. A picture of a very large drawing stays
    /// within what the system can hold.
    static let pageSide: CGFloat = 8192

    /// The scale that draws `size` points into a picture no larger than `previewSide` pixels, or nil when there is
    /// nothing to draw.
    static func previewScale(for size: CGSize) -> CGFloat? { scale(fitting: previewSide, for: size) }

    /// The scale for a drawing on a Mac window or a page.
    static func pageScale(for size: CGSize) -> CGFloat? { scale(fitting: pageSide, for: size) }

    private static func scale(fitting side: CGFloat, for size: CGSize) -> CGFloat? {
        let longest = max(size.width, size.height)
        guard longest.isFinite, longest > 0 else { return nil }
        // A drawing that is already small is not blown up past what the screen showed.
        return min(2, side / longest)
    }

    /// The part of a drawing its small picture shows: every stroke, and a margin so the ink at the edge is not cut. Nil
    /// for a drawing with no strokes, which has no picture.
    static func previewRect(for strokes: CGRect) -> CGRect? {
        guard usable(strokes) else { return nil }
        return strokes.insetBy(dx: -8, dy: -8)
    }

    /// Whether a rectangle that PencilKit reports holds anything. A drawing with no strokes reports an infinite null one.
    static func usable(_ rect: CGRect) -> Bool {
        !rect.isNull && !rect.isEmpty && !rect.isInfinite && rect.origin.x.isFinite && rect.origin.y.isFinite
            && rect.width.isFinite && rect.height.isFinite
    }
}

/// When a drawing is written to the disk, and whether it is at all.
///
/// Nobody presses Save. A change is written a second after the first one that was not written yet, so a person who
/// never pauses between strokes still has them kept, and a crash loses a second of drawing at most. The app leaving
/// the screen and the canvas closing write at once.
nonisolated struct DrawingSaves: Equatable, Sendable {
    /// How long a change waits for others before it is written.
    static let pause: TimeInterval = 1

    let access: DrawingAccess
    /// When the oldest change that is not written yet was made.
    private(set) var unsavedSince: Date?

    init(access: DrawingAccess) {
        self.access = access
    }

    /// The canvas changed, or a write failed and the change is still not on the disk.
    mutating func changed(at now: Date) {
        // A drawing that opens to look at never becomes unsaved, so no later step can write it.
        guard access == .edit else { return }
        if unsavedSince == nil { unsavedSince = now }
    }

    /// Whether to write now. `strokes` is how many the drawing has, `kept` whether it is in the person's attachments, and
    /// `leaving` is true when the app leaves the screen or the canvas closes.
    func isDue(at now: Date, strokes: Int, kept: Bool, leaving: Bool) -> Bool {
        guard access == .edit, let since = unsavedSince else { return false }
        // A drawing nobody drew on is not kept. Taking every stroke back out of one that was kept is a change like any other.
        guard kept || strokes > 0 else { return false }
        return leaving || now.timeIntervalSince(since) >= Self.pause
    }

    /// How long until the next change is due, or nil when none waits.
    func wait(at now: Date) -> TimeInterval? {
        guard let since = unsavedSince else { return nil }
        return max(0, Self.pause - now.timeIntervalSince(since))
    }

    /// The write was started. A change made while it runs is unsaved again, and `changed` marks it.
    mutating func saved() {
        unsavedSince = nil
    }
}

/// How a canvas is laid out for a drawing and the view that shows it, so that no stroke is cut off.
nonisolated struct DrawingCanvasLayout: Equatable, Sendable {
    /// Room kept past the last stroke, so the person can draw on beyond it.
    static let room: CGFloat = 400
    static let maximumZoom: CGFloat = 5

    /// The size of the area that can be drawn on.
    let content: CGSize
    /// How far strokes go past the top and left edge. A drawing from another app can have strokes there.
    let inset: CGSize
    /// The zoom that shows every stroke. It is never above 1, because a drawing that fits is not made larger.
    let startZoom: CGFloat
    /// The smallest zoom: the whole area, with the room.
    let minimumZoom: CGFloat

    init(strokes: CGRect, view: CGSize) {
        let view = CGSize(width: max(view.width, 1), height: max(view.height, 1))
        guard DrawingRules.usable(strokes) else {
            content = view
            inset = .zero
            startZoom = 1
            minimumZoom = 1
            return
        }
        content = CGSize(width: max(view.width, strokes.maxX + Self.room), height: max(view.height, strokes.maxY + Self.room))
        inset = CGSize(width: max(0, -strokes.minX), height: max(0, -strokes.minY))
        let shown = CGSize(width: max(strokes.maxX, 0) + inset.width, height: max(strokes.maxY, 0) + inset.height)
        startZoom = min(1, view.width / shown.width, view.height / shown.height)
        minimumZoom = min(startZoom, view.width / (content.width + inset.width), view.height / (content.height + inset.height))
    }
}
#endif
