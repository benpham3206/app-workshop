#if MODULE_PHOTOS
import PhotosUI
import SwiftUI
import Synchronization
import UniformTypeIdentifiers

#if !SENSORS
#warning(
    "Photos: Take Photo and Record Video are left out, because product.json names no sensors. Add the camera, and the microphone for sound in a video, under sensors to offer them."
)
#endif

/// The system's photo picker, for pictures and videos. It runs outside the app, so the app is not asked for permission and
/// sees only what the person picks.
extension AttachmentKind {
    static let photoLibrary = AttachmentKind(
        id: "photo",
        title: LocalizedStringResource("Photo Library"),
        symbol: "photo.on.rectangle",
        make: { _ in AnyView(EmptyView()) },
        presents: { entry, isPresented in AnyView(PhotoLibraryPicker(entry: entry, isPresented: isPresented)) },
        takes: { type in type?.conforms(to: .image) == true || type?.conforms(to: .movie) == true },
        prepare: { file in if !PhotoLocation.keeps { try await PhotoLocation.remove(from: file) } })
}

/// What the picker offers, and how its picks arrive.
enum PhotoLibrary {
    /// Pictures and videos. A Live Photo is a picture here: its still comes, and its moving half does not. Take `.videos`
    /// out to offer pictures only.
    static let filter: PHPickerFilter = .any(of: [.images, .videos])

    /// A pick, as a source that loads when its turn comes. The file is moved, never read whole, so a long video costs the
    /// app no memory.
    static func source(_ item: PhotosPickerItem) -> IncomingSource {
        IncomingSource { track in try await load(item, track: track) }
    }

    @concurrent
    private static func load(_ item: PhotosPickerItem, track: @Sendable (Progress) -> Void) async throws -> IncomingFile {
        let loading = Loading()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                loading.begin(continuation)
                let progress = item.loadTransferable(type: PickedMedia.self) { result in
                    switch result {
                    case .success(let media?): loading.finish(.success(media.file))
                    case .success(nil): loading.finish(.failure(PhotoFailure.nothingCame))
                    case .failure(let error): loading.finish(.failure(error))
                    }
                }
                loading.track(progress)
                track(progress)
            }
        } onCancel: {
            loading.cancel()
        }
    }
}

nonisolated enum PhotoFailure: Error {
    /// The system gave back nothing for a pick, such as a picture that is gone from the library.
    case nothingCame
}

/// A picture or a video that came from the picker, as the file the system holds it in. `FileRepresentation` hands the app
/// the file and not its bytes.
nonisolated struct PickedMedia: Transferable {
    let file: IncomingFile

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { received in
            PickedMedia(file: try take(received, fallback: .movie))
        }
        FileRepresentation(importedContentType: .image) { received in
            PickedMedia(file: try take(received, fallback: .image))
        }
    }

    private static func take(_ received: ReceivedTransferredFile, fallback: UTType) throws -> IncomingFile {
        let url = received.file
        return try Staging.take(
            url, isOriginal: received.isOriginalFile, name: url.lastPathComponent,
            type: UTType(filenameExtension: url.pathExtension) ?? fallback, into: Staging.folder())
    }
}

/// Answers a load once, whether the system or Stop answers first.
nonisolated final class Loading: Sendable {
    private struct State {
        var continuation: CheckedContinuation<IncomingFile, any Error>?
        var progress: Progress?
        var isCancelled = false
    }
    private let state = Mutex(State())

    func begin(_ continuation: CheckedContinuation<IncomingFile, any Error>) {
        let cancelled = state.withLock { state -> Bool in
            state.continuation = continuation
            return state.isCancelled
        }
        if cancelled { finish(.failure(CancellationError())) }
    }

    func track(_ progress: Progress) {
        let cancelled = state.withLock { state -> Bool in
            state.progress = progress
            return state.isCancelled
        }
        if cancelled { progress.cancel() }
    }

    func finish(_ result: Result<IncomingFile, any Error>) {
        let continuation = state.withLock { state -> CheckedContinuation<IncomingFile, any Error>? in
            defer { state.continuation = nil }
            return state.continuation
        }
        // A file that comes after Stop has no one to take it, so its copy is taken away.
        if continuation == nil, case .success(let file) = result { Staging.discard(file) }
        continuation?.resume(with: result)
    }

    func cancel() {
        let progress = state.withLock { state -> Progress? in
            state.isCancelled = true
            return state.progress
        }
        progress?.cancel()
        finish(.failure(CancellationError()))
    }
}

/// Presents the picker when the menu says so, and hands what was picked to the window's intake. It draws nothing itself.
private struct PhotoLibraryPicker: View {
    let entry: Entry.ID
    @Binding var isPresented: Bool
    @Environment(AttachmentShelf.self) private var shelf: AttachmentShelf?
    @Environment(AttachmentIntake.self) private var intake: AttachmentIntake?
    @State private var picks: [PhotosPickerItem] = []

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
            // In the order the person picked, which is the order they are added in.
            .photosPicker(
                isPresented: $isPresented, selection: $picks, selectionBehavior: .ordered, matching: PhotoLibrary.filter,
                preferredItemEncoding: .current
            )
            .onChange(of: picks) { _, items in
                guard !items.isEmpty else { return }
                picks = []
                if let shelf, let intake { intake.add(items.map(PhotoLibrary.source), to: entry, shelf: shelf) }
            }
    }
}
#endif
