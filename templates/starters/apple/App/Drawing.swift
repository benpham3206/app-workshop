#if MODULE_PENCIL
import SwiftUI

/// The screen that makes a drawing, or opens one to go on. On iPhone and iPad it is a canvas that covers the window, with
/// Apple's own tool picker. A Mac has no PencilKit canvas, so there a drawing opens to look at, scroll, and print.
///
/// Nobody presses Save. Every change is written a second later, and at once when the app leaves the screen or the canvas
/// closes, so a call or a crash loses a second of drawing at most.
struct DrawingScreen: View {
    let entry: Entry.ID
    let attachment: EntryAttachment?
    @Environment(AttachmentShelf.self) private var shelf: AttachmentShelf?

    var body: some View {
        if let shelf {
            DrawingScreenContent(session: DrawingSession(entry: entry, opening: attachment, shelf: shelf, defaultTitle: String(localized: "Drawing")))
        }
    }
}

/// What a person reads in a drawing's place when it cannot be shown.
struct DrawingNotice: View {
    let access: DrawingAccess

    var body: some View {
        switch access {
        case .unreadable:
            ContentUnavailableView {
                Label("This Drawing Can't Be Opened", systemImage: "pencil.slash")
            } description: {
                Text("This device can't read it. It is still saved, and an update to the system may open it.")
            }
        case .lookOnly:
            Label("This drawing uses pens from a newer system. You can look at it here, and it stays as it is.", systemImage: "eye")
                .themeFont(.footnote)
                .padding(.horizontal)
                .padding(.vertical, Theme.gap(8))
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.bar)
        case .edit:
            EmptyView()
        }
    }
}

#if os(iOS)
import PencilKit
import UIKit

private struct DrawingScreenContent: View {
    @State var session: DrawingSession
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var isSlow = false

    var body: some View {
        NavigationStack {
            content
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .principal) {
                        // A text field, so that Scribble writes in it. It sits outside the canvas, which never sees its touches.
                        TextField("Name", text: $session.title)
                            .multilineTextAlignment(.center)
                            .submitLabel(.done)
                            .onSubmit { session.commitTitle() }
                            .frame(maxWidth: 320)
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { close() }
                            .keyboardShortcut(.return, modifiers: .command)
                    }
                }
        }
        .task { await session.read() }
        .task {
            try? await Task.sleep(for: .milliseconds(300))
            isSlow = true
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { session.leave() }
        }
        .onDisappear { session.leave() }
        .alert("That Drawing Could Not Be Saved", isPresented: $session.saveFailed) {
        } message: {
            Text("If this device is full, make some room. It is saved again when you draw on or close it.")
        }
    }

    @ViewBuilder
    private var content: some View {
        switch session.phase {
        case .reading:
            // A short wait shows nothing.
            if isSlow { ThemeLoading() }
        case .ready:
            switch session.access {
            case .unreadable:
                DrawingNotice(access: .unreadable)
            case .edit, .lookOnly:
                DrawingCanvasView(session: session, label: session.title, close: close)
                    .ignoresSafeArea(.container, edges: .bottom)
                    .safeAreaInset(edge: .top, spacing: 0) { DrawingNotice(access: session.access) }
            }
        }
    }

    private func close() {
        session.leave()
        dismiss()
    }
}

/// The canvas in SwiftUI. It keeps its drawing, zoom, and place when the window changes size.
private struct DrawingCanvasView: UIViewRepresentable {
    let session: DrawingSession
    let label: String
    let close: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(session: session) }

    func makeUIView(context: Context) -> DrawingCanvas {
        let canvas = DrawingCanvas()
        canvas.delegate = context.coordinator
        canvas.drawing = session.drawing
        canvas.isEditable = session.access == .edit
        canvas.backgroundColor = .systemBackground
        canvas.alwaysBounceVertical = true
        canvas.onClose = close
        canvas.name = label
        return canvas
    }

    func updateUIView(_ canvas: DrawingCanvas, context: Context) {
        // Only the name and the way out change. The drawing is the canvas's own from here on.
        canvas.onClose = close
        canvas.name = label
    }

    final class Coordinator: NSObject, PKCanvasViewDelegate {
        let session: DrawingSession

        init(session: DrawingSession) {
            self.session = session
        }

        func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
            session.changed(canvasView.drawing)
            canvasView.setNeedsLayout()
        }
    }
}

/// A PencilKit canvas with what an app around it has to settle: the tool picker, Undo, the size, the keyboard, and VoiceOver.
final class DrawingCanvas: PKCanvasView {
    var onClose: () -> Void = {}
    private var picker: PKToolPicker?
    private var hasStarted = false
    /// The canvas's own Undo. Without it the window's would take the canvas's changes and, past the last of them, undo
    /// something in the list behind it.
    private let drawingUndo = UndoManager()
    override var undoManager: UndoManager? { drawingUndo }

    /// What VoiceOver calls the canvas.
    var name = "" {
        didSet { accessibilityLabel = String(localized: "\(name), drawing canvas") }
    }

    /// Whether the person can draw. A drawing that opens to look at has no picker and no drawing gesture.
    var isEditable = true {
        didSet {
            drawingGestureRecognizer.isEnabled = isEditable
            picker = isEditable ? (picker ?? makePicker()) : nil
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        // Finger or Pencil as the system's own setting says, which the tool picker also changes. With no Pencil nothing is
        // lost: a finger draws unless the person has asked for the Pencil alone.
        drawingPolicy = .default
        minimumZoomScale = 1
        maximumZoomScale = DrawingCanvasLayout.maximumZoom
        isAccessibilityElement = true
        accessibilityTraits = [.allowsDirectInteraction]
        accessibilityHint = String(localized: "Draw with Apple Pencil or your finger.")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Not made from a storyboard.") }

    private func makePicker() -> PKToolPicker {
        let picker = PKToolPicker()
        // The picker would keep its last pen in the app's preferences, which Erase Everything does not list.
        picker.stateAutosaveName = nil
        return picker
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard let picker else { return }
        if window != nil {
            picker.addObserver(self)
            picker.setVisible(true, forFirstResponder: self)
            becomeFirstResponder()
        } else {
            picker.setVisible(false, forFirstResponder: self)
            picker.removeObserver(self)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0 else { return }
        let layout = DrawingCanvasLayout(strokes: drawing.bounds, view: bounds.size)
        minimumZoomScale = layout.minimumZoom
        maximumZoomScale = max(DrawingCanvasLayout.maximumZoom, layout.startZoom)
        if !hasStarted {
            // Open at the zoom that shows every stroke, so that a drawing made on a larger screen is not cut off.
            hasStarted = true
            zoomScale = layout.startZoom
            contentInset = UIEdgeInsets(top: layout.inset.height * zoomScale, left: layout.inset.width * zoomScale, bottom: 0, right: 0)
            contentOffset = CGPoint(x: -contentInset.left, y: -contentInset.top)
        }
        // The area to draw on grows with the drawing and never shrinks, and the zoom scales it.
        let wanted = CGSize(width: layout.content.width * zoomScale, height: layout.content.height * zoomScale)
        if wanted.width > contentSize.width || wanted.height > contentSize.height {
            contentSize = CGSize(width: max(wanted.width, contentSize.width), height: max(wanted.height, contentSize.height))
        }
    }

    // MARK: Keyboard

    override var keyCommands: [UIKeyCommand]? {
        [UIKeyCommand(title: String(localized: "Done"), action: #selector(closeFromKeyboard), input: UIKeyCommand.inputEscape)]
    }

    @objc private func closeFromKeyboard() { onClose() }
}
#endif

#if os(macOS)
private struct DrawingScreenContent: View {
    @State var session: DrawingSession

    var body: some View {
        DrawingViewer(session: session)
    }
}
#endif
#endif
