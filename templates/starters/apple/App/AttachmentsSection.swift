#if MODULE_ATTACHMENTS
import QuickLook
import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers

/// What a person put on a result, in its detail: one row for each, and a way to add more.
struct AttachmentsSection: View {
    let entry: Entry.ID
    @Environment(AttachmentShelf.self) private var shelf: AttachmentShelf?
    /// Everything that arrives from outside on this result: picked, dropped, pasted, or made by a camera.
    @State private var intake = AttachmentIntake()

    var body: some View {
        if let shelf {
            Section("Attachments") {
                AttachmentRows(entry: entry, shelf: shelf, intake: intake)
            }
            // The screens that make an attachment hand what they made to the same intake, and close.
            .environment(intake)
            // Files and pictures from another app, dropped here or pasted. Every kind takes them, as files do.
            .dropDestination(for: DroppedFile.self) { items, _ in
                intake.add(items.map { IncomingSource($0.file) }, to: entry, shelf: shelf)
                return !items.isEmpty
            }
            .modifier(PasteIntoSection { items in intake.add(items.map { IncomingSource($0.file) }, to: entry, shelf: shelf) })
        }
    }
}

/// The paste command of the system, which an iPhone has from iOS 27. Before that, Paste in the Add menu does the same.
private struct PasteIntoSection: ViewModifier {
    let paste: ([DroppedFile]) -> Void

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 27.0, macOS 13.0, *) {
            content.pasteDestination(for: DroppedFile.self, action: paste)
        } else {
            content
        }
    }
}

private struct AttachmentRows: View {
    let entry: Entry.ID
    let shelf: AttachmentShelf
    let intake: AttachmentIntake
    @Environment(\.undoManager) private var undoManager
    @State private var making: AttachmentKind?
    @State private var presenting: String?
    @State private var opened: EntryAttachment?
    @State private var previewed: URL?
    @State private var picksFile = false
    @State private var failed = false

    var body: some View {
        ForEach(shelf.attachments(of: entry)) { attachment in
            Button {
                open(attachment)
            } label: {
                AttachmentRow(attachment: attachment, revision: shelf.revisions[attachment.id] ?? 0)
            }
            .themePlainButton()
            .contextMenu {
                ShareLink(item: attachment.content)
                Button("Remove", systemImage: "trash", role: .destructive) {
                    shelf.remove(attachment, undo: undoManager)
                }
            }
        }
        .onDelete { offsets in
            let shown = shelf.attachments(of: entry)
            for index in offsets { shelf.remove(shown[index], undo: undoManager) }
        }
        IntakeRow(intake: intake)
        add
            .background {
                ForEach(AttachmentKind.all.filter { $0.presents != nil && $0.isAvailable() }) { kind in
                    kind.presents?(entry, Binding(get: { presenting == kind.id }, set: { if !$0 { presenting = nil } }))
                }
            }
            .onChange(of: entry, initial: true) { shelf.load(entry) }
            .fileImporter(isPresented: $picksFile, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
                addFiles(result)
            }
            .quickLookPreview($previewed)
            .attachmentScreen(item: $making, fills: \.fillsScreen) { $0.make(entry) }
            .attachmentScreen(item: $opened, fills: { AttachmentKind.named($0.info.kind)?.fillsScreen ?? false }) { attachment in
                AttachmentKind.named(attachment.info.kind)?.open?(attachment)
            }
            .alert(
                "That Could Not Be Added",
                isPresented: Binding(
                    get: { failed || intake.failed },
                    set: {
                        if !$0 {
                            failed = false
                            intake.failed = false
                        }
                    })
            ) {
            } message: {
                Text("If this device is full, make some room and try again.")
            }
    }

    /// One kind to add is a button, and several are a menu.
    @ViewBuilder
    private var add: some View {
        let kinds = AttachmentKind.all.filter { $0.isAvailable() }
        if kinds.isEmpty {
            Button("Add File", systemImage: "paperclip") { picksFile = true }
        } else {
            Menu("Add", systemImage: "plus") {
                ForEach(kinds) { kind in
                    Button {
                        if kind.presents != nil { presenting = kind.id } else { making = kind }
                    } label: {
                        Label {
                            Text(kind.title)
                        } icon: {
                            Image(systemName: kind.symbol)
                        }
                    }
                }
                Button("File", systemImage: "paperclip") { picksFile = true }
                // The system's own button, which reads the clipboard without the question "Allow Paste?".
                PasteButton(payloadType: DroppedFile.self) { items in
                    intake.add(items.map { IncomingSource($0.file) }, to: entry, shelf: shelf)
                }
            }
        }
    }

    private func open(_ attachment: EntryAttachment) {
        if AttachmentKind.named(attachment.info.kind)?.open != nil {
            opened = attachment
        } else {
            previewed = attachment.content
        }
    }

    private func addFiles(_ result: Result<[URL], any Error>) {
        guard case .success(let files) = result else {
            failed = true
            return
        }
        Task {
            for file in files {
                do {
                    try await shelf.add(.copy(of: file), kind: AttachmentKind.file, name: file.lastPathComponent, to: entry)
                } catch is AttachmentShelf.Erased {
                    return
                } catch {
                    failed = true
                }
            }
        }
    }
}

/// One attachment: a small picture of it, its name, and when it was added.
private struct AttachmentRow: View {
    let attachment: EntryAttachment
    let revision: Int

    var body: some View {
        HStack {
            AttachmentPicture(attachment: attachment, revision: revision)
            VStack(alignment: .leading) {
                // The end of a file's name tells two apart, so a long one is cut in the middle.
                Text(AttachmentKind.named(attachment.info.kind)?.displayName?(attachment) ?? attachment.info.name)
                    .lineLimit(2)
                    .truncationMode(.middle)
                Text(attachment.info.added, format: .dateTime.day().month().hour().minute())
                    .themeFont(.subheadline)
                    .foregroundStyle(Color.secondary)
            }
            Spacer(minLength: 0)
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

/// The system's thumbnail of the content, or the one its kind made. The kind's symbol stands in until it is drawn, and
/// for good when there is none.
struct AttachmentPicture: View {
    let attachment: EntryAttachment
    var revision = 0
    @ScaledMetric private var side = 44.0
    @Environment(\.displayScale) private var scale
    @Environment(\.colorScheme) private var colorScheme
    @State private var picture: CGImage?

    private struct Request: Hashable {
        let attachment: EntryAttachment
        let revision: Int
        let isDark: Bool
    }

    var body: some View {
        Group {
            if let picture {
                Image(decorative: picture, scale: scale)
                    .resizable()
                    .scaledToFit()
            } else {
                Image(systemName: AttachmentKind.named(attachment.info.kind)?.symbol ?? "doc")
                    .foregroundStyle(Color.secondary)
            }
        }
        .frame(width: side, height: side)
        .accessibilityHidden(true)
        .task(id: Request(attachment: attachment, revision: revision, isDark: colorScheme == .dark)) { picture = await drawn() }
    }

    private func drawn() async -> CGImage? {
        // A kind whose picture changes with the appearance writes one for the dark list too.
        let own = colorScheme == .dark && exists(attachment.darkPreview) ? attachment.darkPreview : attachment.preview
        let file = exists(own) ? own : attachment.content
        let request = QLThumbnailGenerator.Request(
            fileAt: file, size: CGSize(width: side, height: side), scale: scale, representationTypes: .thumbnail)
        return try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).cgImage
    }

    private func exists(_ file: URL) -> Bool { FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) }
}

extension View {
    /// Shows a kind's own screen over the window, or in a sheet when it does not need the whole window and on a Mac.
    fileprivate func attachmentScreen<Item: Identifiable, Content: View>(
        item: Binding<Item?>, fills: @escaping (Item) -> Bool, @ViewBuilder content: @escaping (Item) -> Content
    ) -> some View {
        #if os(macOS)
        sheet(item: item) { content($0).frame(minWidth: 480, minHeight: 400) }
        #else
        sheet(item: Binding(get: { item.wrappedValue.flatMap { fills($0) ? nil : $0 } }, set: { item.wrappedValue = $0 }), content: content)
            .fullScreenCover(item: Binding(get: { item.wrappedValue.flatMap { fills($0) ? $0 : nil } }, set: { item.wrappedValue = $0 }), content: content)
        #endif
    }
}
#endif
