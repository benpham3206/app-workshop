#if MODULE_PHOTOS
#if os(iOS)
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// The camera for a picture and for a video. It is the system's own camera screen, so the controls, the review, and the
/// way it turns with the device are the ones the person knows. The SDK has no SwiftUI view for a camera, so this wraps
/// `UIImagePickerController`, whose camera source this SDK does not deprecate.
extension AttachmentKind {
    static let takePhoto = AttachmentKind(
        id: "camera",
        title: LocalizedStringResource("Take Photo"),
        symbol: "camera",
        fillsScreen: true,
        isAvailable: { CameraAccess.system().isOffered },
        make: { AnyView(PhotoCameraScreen(entry: $0, recordsVideo: false)) })

    /// Offered only when the product names the microphone too, because a video has sound and the reason to ask for it is the
    /// product's to give.
    static let recordVideo = AttachmentKind(
        id: "camera-video",
        title: LocalizedStringResource("Record Video"),
        symbol: "video",
        fillsScreen: true,
        isAvailable: {
            let access = CameraAccess.system()
            return access.isOffered && access.recordsSound
        },
        make: { AnyView(PhotoCameraScreen(entry: $0, recordsVideo: true)) })
}

/// Opens the camera the moment it is chosen, after asking for it once, and says in words why when it cannot.
struct PhotoCameraScreen: View {
    let entry: Entry.ID
    let recordsVideo: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(AttachmentShelf.self) private var shelf: AttachmentShelf?
    @Environment(AttachmentIntake.self) private var intake: AttachmentIntake?
    #if SENSORS
    @Environment(SensorSwitches.self) private var switches: SensorSwitches?
    #endif
    @State private var phase = Phase.asking

    private enum Phase: Equatable {
        case asking
        case camera
        case notice(CameraNotice.Reason)
    }

    var body: some View {
        ZStack {
            switch phase {
            case .asking:
                ThemeLoading()
                    .task { await open() }
            case .camera:
                SystemCamera(recordsVideo: recordsVideo, finish: finish)
                    .ignoresSafeArea()
            case .notice(let reason):
                CameraNotice(reason: reason)
            }
        }
        .phaseMotion(value: phase)
    }

    private func open() async {
        #if SENSORS
        let access = CameraAccess.system(switches: switches)
        #else
        let access = CameraAccess.system()
        #endif
        switch await access.choose(needsSound: recordsVideo) {
        // A person who said no to the microphone still records, and the video has no sound.
        case .ready: phase = .camera
        case .denied: phase = .notice(.denied)
        case .restricted: phase = .notice(.restricted)
        case .noCamera: phase = .notice(.noCamera)
        }
    }

    private func finish(_ result: Result<IncomingFile?, any Error>) {
        switch result {
        case .success(let file?):
            if let shelf, let intake { intake.add([IncomingSource(file)], to: entry, shelf: shelf) }
        case .success(nil):
            break
        case .failure:
            intake?.failed = true
        }
        dismiss()
    }
}

private struct SystemCamera: UIViewControllerRepresentable {
    let recordsVideo: Bool
    let finish: (Result<IncomingFile?, any Error>) -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.mediaTypes = [(recordsVideo ? UTType.movie : UTType.image).identifier]
        picker.cameraCaptureMode = recordsVideo ? .video : .photo
        if recordsVideo {
            picker.videoQuality = .typeHigh
            picker.videoMaximumDuration = 600
        }
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ picker: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(finish: finish) }

    final class Coordinator: NSObject, UINavigationControllerDelegate, UIImagePickerControllerDelegate {
        let finish: (Result<IncomingFile?, any Error>) -> Void

        init(finish: @escaping (Result<IncomingFile?, any Error>) -> Void) {
            self.finish = finish
        }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            finish(Result { try Self.file(from: info) })
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            finish(.success(nil))
        }

        /// The recording is a file the system made for the app, so it is moved. A photo is bytes the app holds, in the format
        /// that keeps the most for the least space.
        private static func file(from info: [UIImagePickerController.InfoKey: Any]) throws -> IncomingFile? {
            if let movie = info[.mediaURL] as? URL {
                return try Staging.take(movie, isOriginal: false, name: nil, type: .quickTimeMovie, into: Staging.folder())
            }
            guard let image = info[.originalImage] as? UIImage else { return nil }
            if let heic = image.heicData() { return try Staging.take(heic, name: nil, type: .heic) }
            guard let jpeg = image.jpegData(compressionQuality: 0.92) else { return nil }
            return try Staging.take(jpeg, name: nil, type: .jpeg)
        }
    }
}
#endif
#endif
