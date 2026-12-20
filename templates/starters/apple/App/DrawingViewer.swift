#if MODULE_PENCIL
#if os(macOS)
import AppKit
import PencilKit
import SwiftUI

/// A drawing on a Mac: it opens, scrolls, and prints. PencilKit has no canvas on macOS, so nothing here changes the drawing.
struct DrawingViewer: View {
    let session: DrawingSession
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var page: NSImage?
    @State private var isSlow = false

    private struct Request: Hashable {
        let phase: DrawingSession.Phase
        let isDark: Bool
    }

    var body: some View {
        @Bindable var session = session
        VStack(spacing: 0) {
            HStack {
                TextField("Name", text: $session.title)
                    .onSubmit { session.commitTitle() }
                    .frame(maxWidth: 320)
                Spacer()
                Button("Print…") { printDrawing() }
                    .keyboardShortcut("p")
                    .disabled(page == nil)
                Button("Done") { close() }
                    .keyboardShortcut(.return, modifiers: .command)
            }
            .padding()
            if session.access == .lookOnly { DrawingNotice(access: .lookOnly) }
            Divider()
            content
        }
        .onExitCommand { close() }
        .task(id: Request(phase: session.phase, isDark: colorScheme == .dark)) {
            await session.read()
            guard session.phase == .ready else { return }
            page = await Self.image(of: session.drawing, dark: colorScheme == .dark)
        }
        .task {
            try? await Task.sleep(for: .milliseconds(300))
            isSlow = true
        }
        .onDisappear { session.leave() }
    }

    @ViewBuilder
    private var content: some View {
        switch session.phase {
        case .reading:
            if isSlow { ThemeLoading().frame(maxWidth: .infinity, maxHeight: .infinity) }
        case .ready where session.access == .unreadable:
            DrawingNotice(access: .unreadable)
        case .ready:
            if let page {
                ScrollView([.horizontal, .vertical]) {
                    Image(nsImage: page)
                        .accessibilityLabel(Text("\(session.title), drawing"))
                        .padding()
                }
            } else {
                // A drawing nobody drew on, or one still being drawn here.
                Color.clear
            }
        }
    }

    private func close() {
        session.leave()
        dismiss()
    }

    private static func image(of drawing: PKDrawing, dark: Bool) async -> NSImage? {
        guard let page = await DrawingContent.page(of: drawing, dark: dark), let image = NSImage(data: page.png) else { return nil }
        // The picture has two pixels to each point on a screen that shows two, and its size is in points.
        image.size = page.size
        return image
    }

    /// Prints the drawing as it looks on paper: dark ink on white, whatever the window shows.
    private func printDrawing() {
        Task {
            guard let page = await Self.image(of: session.drawing, dark: false) else { return }
            let view = NSImageView(frame: NSRect(origin: .zero, size: page.size))
            view.image = page
            let info = (NSPrintInfo.shared.copy() as? NSPrintInfo) ?? NSPrintInfo.shared
            info.horizontalPagination = .fit
            info.verticalPagination = .fit
            info.isHorizontallyCentered = true
            info.isVerticallyCentered = true
            let operation = NSPrintOperation(view: view, printInfo: info)
            operation.jobTitle = session.title
            if let window = NSApp.keyWindow {
                operation.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
            } else {
                operation.run()
            }
        }
    }
}
#endif
#endif
