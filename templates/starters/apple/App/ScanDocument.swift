#if MODULE_SCANS
#if os(iOS)
import SwiftUI
import UIKit
import VisionKit

#if !SENSORS
#warning("Scans: Scan Document is left out, because product.json names no sensors. Add the camera under sensors to offer it.")
#endif

/// The system's document camera. A person holds the phone over a page, the camera finds its edges and flattens it, and the
/// app makes one PDF with the text in it. The text is read on the device with Vision, so the pages do not leave it.
extension AttachmentKind {
    static let scan = AttachmentKind(
        id: "scan",
        title: LocalizedStringResource("Scan Document"),
        symbol: "doc.viewfinder",
        fillsScreen: true,
        isAvailable: { CameraAccess.system().isOffered && VNDocumentCameraViewController.isSupported },
        make: { AnyView(ScanDocumentScreen(entry: $0)) })
}

/// Opens the document camera after asking for the camera once, reads the pages, and keeps one PDF. Each way it can end has
/// words: the camera is off, the reading is under way, the device is full.
struct ScanDocumentScreen: View {
    let entry: Entry.ID
    @Environment(\.dismiss) private var dismiss
    @Environment(AttachmentShelf.self) private var shelf: AttachmentShelf?
    #if SENSORS
    @Environment(SensorSwitches.self) private var switches: SensorSwitches?
    #endif
    @State private var phase = Phase.asking
    @State private var working: Task<Void, Never>?
    @State private var scan: Scan?

    private enum Phase: Equatable {
        case asking
        case camera
        case reading(done: Int, total: Int)
        case saving
        case failed
        case notice(CameraNotice.Reason)
    }

    /// What the document camera gave back.
    private struct Scan {
        let images: [CGImage]
        let title: String
        var pages: [ScannedPage] = []
    }

    var body: some View {
        ZStack {
            switch phase {
            case .asking:
                ProgressView()
                    .task { await open() }
            case .camera:
                DocumentCamera(finish: finished)
                    .ignoresSafeArea()
            case .reading(let done, let total):
                VStack(spacing: 24) {
                    ProgressView(value: Double(done), total: Double(max(total, 1))) {
                        Text("Reading the Text")
                    } currentValueLabel: {
                        Text("Page \(min(done + 1, total)) of \(total)")
                    }
                    Button("Save Without Text") { saveWithoutText() }
                        .buttonStyle(.borderedProminent)
                    Button("Cancel", role: .cancel) { cancel() }
                }
                .padding()
            case .saving:
                ProgressView()
            case .failed:
                ContentUnavailableView {
                    Label("The Scan Could Not Be Saved", systemImage: "exclamationmark.triangle")
                } description: {
                    if scan != nil { Text("If this device is full, make some room and try again.") }
                } actions: {
                    Button("Try Again") { save() }
                        .buttonStyle(.borderedProminent)
                    Button("Close") { dismiss() }
                }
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
        switch await access.choose() {
        case .ready: phase = .camera
        case .denied: phase = .notice(.denied)
        case .restricted: phase = .notice(.restricted)
        case .noCamera: phase = .notice(.noCamera)
        }
    }

    /// The person is done with the document camera, which the app must close.
    private func finished(_ result: Result<(images: [CGImage], title: String)?, any Error>) {
        switch result {
        case .success(let found?) where !found.images.isEmpty:
            scan = Scan(images: found.images, title: found.title)
            read()
        case .success:
            dismiss()
        case .failure:
            phase = .failed
        }
    }

    private func read() {
        guard let images = scan?.images else { return }
        phase = .reading(done: 0, total: images.count)
        working = Task {
            do {
                let pages = try await ScanPDF.read(images, with: VisionTextReader()) { done in
                    phase = .reading(done: done, total: images.count)
                }
                scan?.pages = pages
                save()
            } catch is CancellationError {
                // The person chose Save Without Text or Cancel, which carry on from here.
            } catch {
                // Reading the text failed, and the pictures are still good: keep them.
                saveWithoutText()
            }
        }
    }

    private func saveWithoutText() {
        working?.cancel()
        scan?.pages = (scan?.images ?? []).map { ScannedPage(image: $0, lines: []) }
        save()
    }

    private func cancel() {
        working?.cancel()
        dismiss()
    }

    private func save() {
        // The document camera failed before it gave any page, so trying again starts with the camera.
        guard let scan else {
            phase = .asking
            return
        }
        guard let shelf else {
            phase = .failed
            return
        }
        phase = .saving
        working = Task {
            do {
                let pdf = try await Self.pdf(scan.pages, title: scan.title)
                let name = ScanPDF.fileName(title: scan.title, date: .now)
                try await shelf.add(.data(pdf), kind: AttachmentKind.scan.id, name: name, to: entry)
                dismiss()
            } catch is AttachmentShelf.Erased {
                dismiss()
            } catch {
                phase = .failed
            }
        }
    }

    /// Off the main thread, because drawing a document of many pages takes a moment.
    @concurrent
    private static func pdf(_ pages: [ScannedPage], title: String) async throws -> Data {
        try ScanPDF.make(pages: pages, title: title)
    }
}

private struct DocumentCamera: UIViewControllerRepresentable {
    let finish: (Result<(images: [CGImage], title: String)?, any Error>) -> Void

    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let camera = VNDocumentCameraViewController()
        camera.delegate = context.coordinator
        return camera
    }

    func updateUIViewController(_ camera: VNDocumentCameraViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(finish: finish) }

    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        let finish: (Result<(images: [CGImage], title: String)?, any Error>) -> Void

        init(finish: @escaping (Result<(images: [CGImage], title: String)?, any Error>) -> Void) {
            self.finish = finish
        }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
            let images = (0..<scan.pageCount).compactMap { scan.imageOfPage(at: $0).cgImage }
            finish(.success((images, scan.title)))
        }

        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) {
            finish(.success(nil))
        }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: any Error) {
            finish(.failure(error))
        }
    }
}
#endif
#endif
