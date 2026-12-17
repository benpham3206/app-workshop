#if MODULE_PENCIL
import Foundation
import Observation
import PencilKit
import os

/// One drawing that is open: it reads the file, holds what the canvas draws, and writes it as the person goes.
///
/// A drawing that was never drawn on is not put on the result. The first stroke makes it, and every change after that is
/// written through `AttachmentShelf`. Each write waits for the one before it, so two cannot finish in the wrong order.
@Observable
final class DrawingSession {
    enum Phase: Equatable {
        /// An existing drawing's file is being read.
        case reading
        case ready
    }

    private(set) var phase: Phase
    private(set) var access: DrawingAccess = .edit
    /// What the canvas starts with. It changes only when an existing drawing has been read.
    private(set) var drawing = PKDrawing()
    /// The name in the field. `commitTitle` gives it to the drawing.
    var title: String
    /// The last write failed, and the person has not been told.
    var saveFailed = false

    @ObservationIgnored private(set) var attachment: EntryAttachment?
    @ObservationIgnored private let entry: Entry.ID
    @ObservationIgnored private let defaultTitle: String
    @ObservationIgnored private let supported: Int
    @ObservationIgnored private let shelf: AttachmentShelf
    @ObservationIgnored private var saves = DrawingSaves(access: .edit)
    @ObservationIgnored private var latest = PKDrawing()
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var tail: Task<Void, Never>?
    private nonisolated static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "app", category: "drawing")

    /// A new drawing for a result, or the one that is opened to go on. `supported` is the newest PencilKit content version
    /// this device can edit; only a test gives another.
    init(
        entry: Entry.ID, opening attachment: EntryAttachment? = nil, shelf: AttachmentShelf, defaultTitle: String,
        supported: Int = DrawingContent.supportedVersion
    ) {
        self.entry = entry
        self.shelf = shelf
        self.defaultTitle = defaultTitle
        self.supported = supported
        self.attachment = attachment
        title = attachment.map { DrawingRules.title(of: $0.info.name) } ?? defaultTitle
        phase = attachment == nil ? .ready : .reading
    }

    /// Reads an existing drawing, and decides what the person may do with it. A new one has nothing to read.
    func read() async {
        guard phase == .reading, let attachment else { return }
        let opened = await DrawingContent.open(file: attachment.content, supported: supported)
        access = opened.access
        drawing = opened.drawing ?? PKDrawing()
        latest = drawing
        saves = DrawingSaves(access: opened.access)
        phase = .ready
    }

    // MARK: Writing

    /// The canvas changed.
    func changed(_ drawing: PKDrawing) {
        latest = drawing
        saves.changed(at: .now)
        schedule()
    }

    /// Returns when every write and rename asked for so far is done.
    func finished() async {
        await tail?.value
    }

    /// The app leaves the screen or the canvas closes: everything not written goes now, and the name is kept.
    func leave() {
        timer?.cancel()
        timer = nil
        enqueue { [self] in await write(leaving: true) }
        commitTitle()
    }

    private func schedule() {
        guard timer == nil, let wait = saves.wait(at: .now) else { return }
        timer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled, let self else { return }
            timer = nil
            enqueue { [self] in await write(leaving: false) }
        }
    }

    private func enqueue(_ work: @escaping @MainActor () async -> Void) {
        let before = tail
        tail = Task {
            await before?.value
            await work()
        }
    }

    private func write(leaving: Bool) async {
        let drawing = latest
        guard saves.isDue(at: .now, strokes: drawing.strokes.count, kept: attachment != nil, leaving: leaving) else {
            schedule()
            return
        }
        let data = drawing.dataRepresentation()
        saves.saved()
        // The content goes first, and at once when the app is leaving. Its pictures follow, if there is time.
        let previews = leaving ? nil : await DrawingContent.previews(of: drawing)
        do {
            try await persist(data, previews: previews)
            saveFailed = false
        } catch {
            Self.log.error("Save drawing failed. \(error.localizedDescription, privacy: .private)")
            // The change is still not on the disk. The next change, or the app leaving, writes it again.
            saves.changed(at: .now)
            saveFailed = true
            return
        }
        if leaving, let attachment, let previews = await DrawingContent.previews(of: drawing) {
            try? shelf.save(data, preview: previews.light, darkPreview: previews.dark, over: attachment)
        }
        schedule()
    }

    private func persist(_ data: Data, previews: (light: Data, dark: Data)?) async throws {
        if let attachment {
            try shelf.save(data, preview: previews?.light, darkPreview: previews?.dark, over: attachment)
        } else {
            let name = DrawingRules.fileName(for: title) ?? DrawingRules.fileName(for: defaultTitle) ?? "Drawing." + DrawingRules.fileExtension
            let made = try await shelf.add(
                .data(data), kind: AttachmentKind.drawingID, name: name, preview: previews?.light, darkPreview: previews?.dark, to: entry)
            attachment = made
            title = DrawingRules.title(of: made.info.name)
        }
    }

    // MARK: The name

    /// Gives the drawing the name in the field. An empty field puts the old name back. A drawing that is not on the result
    /// yet takes the name when it is.
    func commitTitle() {
        guard let file = DrawingRules.fileName(for: title) else {
            title = attachment.map { DrawingRules.title(of: $0.info.name) } ?? defaultTitle
            return
        }
        enqueue { [self] in
            guard let attachment, file != attachment.info.name else { return }
            do {
                let renamed = try shelf.rename(attachment, to: file)
                self.attachment = renamed
                title = DrawingRules.title(of: renamed.info.name)
            } catch {
                Self.log.error("Rename drawing failed. \(error.localizedDescription, privacy: .private)")
                title = DrawingRules.title(of: attachment.info.name)
            }
        }
    }
}
#endif
