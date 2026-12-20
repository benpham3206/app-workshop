#if MODULE_ATTACHMENTS
import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

/// Something to put on a result when its turn comes. A picked video loads here, in its turn, and not all at once.
struct IncomingSource: Sendable {
    /// Loads the file. The closure it is given takes the `Progress` of the load, so the row can show it and Stop can end it.
    let load: @Sendable (_ track: @Sendable (Progress) -> Void) async throws -> IncomingFile
    /// A file already in the app's hands, such as a dropped one. What is left of it is taken away when the batch ends.
    let staged: IncomingFile?

    init(load: @escaping @Sendable (_ track: @Sendable (Progress) -> Void) async throws -> IncomingFile) {
        self.load = load
        staged = nil
    }

    init(_ file: IncomingFile) {
        load = { _ in file }
        staged = file
    }
}

/// Everything that arrives from outside, from a picker, a drop, a paste, or a camera: one at a time and in order, with a
/// row that says so when it takes long, and a way to stop.
///
/// A window that shows attachments owns one and puts it in the environment, so a screen that makes an attachment can hand
/// what it made to the same one and close.
@MainActor
@Observable
final class AttachmentIntake {
    private(set) var total = 0
    private(set) var done = 0
    /// True once a batch has run longer than a blink. The row appears only then, so a photo that is added at once shows no
    /// progress at all.
    private(set) var isSlow = false
    /// How far the item being loaded has come. Set by the sources that know.
    private(set) var current: Progress?
    /// Something in the last batch could not be added. The alert resets it.
    var failed = false

    @ObservationIgnored private var batches = 0
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []
    @ObservationIgnored private var timer: Task<Void, Never>?
    private let patience: Duration

    init(patience: Duration = .milliseconds(300)) {
        self.patience = patience
    }

    var isRunning: Bool { batches > 0 }

    /// Puts each source on the result in the order given. A batch added while another runs waits for it.
    func add(_ sources: [IncomingSource], to entry: Entry.ID, shelf: AttachmentShelf) {
        guard !sources.isEmpty else { return }
        total += sources.count
        batches += 1
        if timer == nil {
            timer = Task {
                try? await Task.sleep(for: patience)
                if !Task.isCancelled { isSlow = true }
            }
        }
        let before = tasks.last
        tasks.append(
            Task {
                await before?.value
                let report = await run(sources, to: entry, shelf: shelf)
                if report.hasFailures { failed = true }
                batches -= 1
                if batches == 0 { reset() }
            })
    }

    /// Ends the batch that runs, and every one that waits. What was added stays.
    func stop() {
        for task in tasks { task.cancel() }
        current?.cancel()
    }

    /// Returns when everything added so far has been tried.
    func finished() async {
        for task in tasks { await task.value }
    }

    private func reset() {
        timer?.cancel()
        timer = nil
        tasks = []
        total = 0
        done = 0
        isSlow = false
        current = nil
    }

    private func run(_ sources: [IncomingSource], to entry: Entry.ID, shelf: AttachmentShelf) async -> Intake.Report {
        let start = Date.now
        let report = await Intake.run(count: sources.count, stops: { $0 is CancellationError || $0 is AttachmentShelf.Erased }) { index in
            let file = try await sources[index].load { progress in Task { @MainActor in self.current = progress } }
            defer { Staging.discard(file) }
            current = nil
            let kind = AttachmentKind.kind(for: file.type)
            try await Self.prepare(file.url, with: kind?.prepare)
            let name = IncomingName.make(given: file.name, type: file.type, date: start, number: sources.count > 1 ? index + 1 : nil)
            try await shelf.add(
                .move(file.url), kind: kind?.id ?? AttachmentKind.file, name: name, to: entry,
                at: Intake.date(forItem: index, startingAt: start))
            done += 1
        }
        for source in sources { source.staged.map(Staging.discard) }
        return report
    }

    /// Off the main thread, because a picture of many megapixels takes a moment to rewrite.
    @concurrent
    private static func prepare(_ file: URL, with step: (@Sendable (URL) async throws -> Void)?) async throws {
        try await step?(file)
    }
}

/// The row that says a batch is still coming in, and stops it.
struct IntakeRow: View {
    let intake: AttachmentIntake

    var body: some View {
        if intake.isSlow {
            HStack {
                Group {
                    if let progress = intake.current {
                        ProgressView(progress)
                    } else {
                        ProgressView {
                            Text("Adding \(min(intake.done + 1, intake.total)) of \(intake.total)")
                        }
                    }
                }
                Spacer(minLength: 0)
                Button("Stop") { intake.stop() }
                    .buttonStyle(.borderless)
            }
        }
    }
}

/// A file dragged onto a result or pasted into it, from another app. The system copies it where this app can read it, and
/// this app takes it from there. A file that is the person's own stays where it is.
struct DroppedFile: Transferable {
    let file: IncomingFile

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .item) { received in
            let url = received.file
            return DroppedFile(
                file: try Staging.take(
                    url, isOriginal: received.isOriginalFile, name: url.lastPathComponent,
                    type: UTType(filenameExtension: url.pathExtension), into: Staging.folder()))
        }
    }
}

extension AttachmentKind {
    /// The kind that keeps an incoming file of this type as its own, such as a photo for a picture. Nil keeps it as a file.
    static func kind(for type: UTType?) -> AttachmentKind? {
        all.first { $0.takes?(type) == true }
    }
}

// MARK: The camera

extension CameraAccess {
    /// The camera and microphone as this product has them: a sensor that its `product.json` names, which the person's
    /// choice of a screen turns on. A product that names neither has nothing here to offer and nothing to ask.
    ///
    /// The media type is written out in full on purpose. The readiness check reads a short `.video` as "this app asks for
    /// the camera" and wants a purpose string for it, and every product with attachments shares this file. Only a product
    /// that names the camera sensor reaches these calls, and that sensor writes the purpose string.
    #if SENSORS
    static func system(switches: SensorSwitches? = nil) -> CameraAccess {
        let camera = Sensor.all.first { $0.id == "camera" }
        let microphone = Sensor.all.first { $0.id == "microphone" }
        return built(
            isCameraNamed: camera != nil, hasCamera: { camera?.isOnThisDevice() ?? false }, isMicrophoneNamed: microphone != nil,
            chosen: {
                if let camera { switches?.turn(camera, on: true) }
                if let microphone { switches?.turn(microphone, on: true) }
            })
    }
    #else
    static func system() -> CameraAccess {
        built(isCameraNamed: false, hasCamera: { false }, isMicrophoneNamed: false, chosen: {})
    }
    #endif

    private static func built(
        isCameraNamed: Bool, hasCamera: @escaping () -> Bool, isMicrophoneNamed: Bool, chosen: @escaping () -> Void
    ) -> CameraAccess {
        CameraAccess(
            Source(
                hasCamera: hasCamera,
                isCameraNamed: { isCameraNamed },
                camera: { DeviceAccess(AVCaptureDevice.authorizationStatus(for: AVMediaType.video)) },
                askCamera: { await AVCaptureDevice.requestAccess(for: AVMediaType.video) },
                isMicrophoneNamed: { isMicrophoneNamed },
                microphone: { DeviceAccess(AVCaptureDevice.authorizationStatus(for: AVMediaType.audio)) },
                askMicrophone: { await AVCaptureDevice.requestAccess(for: AVMediaType.audio) },
                chosen: chosen))
    }
}

extension DeviceAccess {
    fileprivate init(_ status: AVAuthorizationStatus) {
        switch status {
        case .authorized: self = .authorized
        case .denied: self = .denied
        case .restricted: self = .restricted
        case .notDetermined: self = .notDetermined
        @unknown default: self = .denied
        }
    }
}

/// What a screen that needs the camera says when it cannot open it, and the one thing a person can do about it.
struct CameraNotice: View {
    enum Reason: Equatable {
        case denied
        case restricted
        case noCamera
    }

    let reason: Reason
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    var body: some View {
        ContentUnavailableView {
            switch reason {
            case .denied: Label("Camera Access Is Off", systemImage: "camera.badge.ellipsis")
            case .restricted: Label("Camera Access Is Restricted", systemImage: "lock")
            case .noCamera: Label("No Camera on This Device", systemImage: "camera.slash")
            }
        } description: {
            switch reason {
            case .denied: Text("You can allow the camera for this app in Settings. The rest of the app works without it.")
            case .restricted: Text("Something on this device, such as Screen Time, does not let apps use the camera.")
            case .noCamera: Text("Photos from your library and files still work.")
            }
        } actions: {
            #if os(iOS)
            if reason == .denied {
                Button("Open Settings") {
                    if let settings = URL(string: UIApplication.openSettingsURLString) { openURL(settings) }
                }
                .buttonStyle(.borderedProminent)
            }
            #endif
            Button("Close") { dismiss() }
        }
    }
}
#endif
