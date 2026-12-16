#if MODULE_ATTACHMENTS
import Foundation

/// What a person has told the system about one kind of access.
nonisolated enum DeviceAccess: Sendable, Equatable {
    case notDetermined
    case denied
    /// Something outside the person's choice, such as a restriction a parent or an administrator set, blocks it.
    case restricted
    case authorized
}

/// Whether a screen that uses the camera can open, and the one moment the app asks for it.
///
/// Nothing here asks until `choose`, which a person's tap on Take Photo, Record Video, or Scan Document runs. Building the
/// menu, opening a result, and launching the app never ask. Choosing also turns the camera's switch in Settings on, so a
/// person who chose it is not asked a second time by a switch that says off.
///
/// A device with no camera, and a camera that was denied or restricted, each end in a state the screen can say in words.
/// None of them closes the rest of the app.
@MainActor
final class CameraAccess {
    /// What the system and the product's choices say. A test fills these in, and `CameraAccess.system` has the real ones.
    struct Source {
        var hasCamera: () -> Bool
        /// The product named the camera as a sensor, and so has a reason to show.
        var isCameraNamed: () -> Bool
        var camera: () -> DeviceAccess
        var askCamera: () async -> Bool
        /// The product named the microphone as a sensor. Without it a video has no sound and nothing is asked.
        var isMicrophoneNamed: () -> Bool
        var microphone: () -> DeviceAccess
        var askMicrophone: () async -> Bool
        /// The person chose a screen that uses the camera: turn its switch on.
        var chosen: () -> Void
    }

    enum Outcome: Equatable {
        /// Open the camera. `withSound` is for a video, and is true only when the microphone is allowed.
        case ready(withSound: Bool)
        case denied
        case restricted
        case noCamera
    }

    private let source: Source

    init(_ source: Source) {
        self.source = source
    }

    /// Whether the menu offers a screen that uses the camera. It asks the system nothing.
    var isOffered: Bool { source.isCameraNamed() && source.hasCamera() }

    /// Whether the menu offers recording with sound. The microphone is a sensor of its own, and a video with no
    /// microphone named records without sound.
    var recordsSound: Bool { source.isMicrophoneNamed() }

    /// The person chose a screen that uses the camera. This is the only place that asks.
    func choose(needsSound: Bool = false) async -> Outcome {
        source.chosen()
        guard source.hasCamera() else { return .noCamera }
        switch source.camera() {
        case .authorized:
            break
        case .notDetermined:
            if !(await source.askCamera()) { return .denied }
        case .denied:
            return .denied
        case .restricted:
            return .restricted
        }
        guard needsSound, source.isMicrophoneNamed() else { return .ready(withSound: false) }
        switch source.microphone() {
        case .authorized:
            return .ready(withSound: true)
        case .notDetermined:
            // A no here still records. It records without sound.
            return .ready(withSound: await source.askMicrophone())
        case .denied, .restricted:
            return .ready(withSound: false)
        }
    }
}
#endif
