import AppKit
import SwiftUI

@main
struct RangeRender {
    static func main() throws {
        let arguments = CommandLine.arguments
        let folder = URL(fileURLWithPath: arguments[1], isDirectory: true)
        let scheme: ColorScheme = arguments[2] == "dark" ? .dark : .light
        let question = FirstRunQuestion.all[0]
        let entries = arguments.dropFirst(3).enumerated().map { index, title in
            Entry(title: title, created: Date(timeIntervalSince1970: 1_790_000_000 - Double(index) * 3600))
        }
        let task = FirstTask(sampleEntries: entries)
        try save(
            FirstRunScreen(question: question, answer: .constant(.text("My collection")), proceedTitle: "Done", proceed: {}, skip: {}),
            "first-run", folder: folder, scheme: scheme)
        // Render the results content without the native window or tab chrome.
        try save(RootView(task: task).collection, "list", folder: folder, scheme: scheme)
        try save(EntryDetail(entry: entries[0], delete: {}), "detail", folder: folder, scheme: scheme)
        try save(ThemeSettings().environment(task), "settings", folder: folder, scheme: scheme)
        let material = EmptyEntries(task: FirstTask())
            .materialBackground()
            .appTypography()
            .frame(width: 420, height: 400)
            .background(ThemeColor.page)
            .environment(\.colorScheme, scheme)
        let renderer = ImageRenderer(content: material)
        renderer.scale = 2
        guard let cgImage = renderer.cgImage,
            let png = NSBitmapImageRep(cgImage: cgImage).representation(using: .png, properties: [:])
        else { throw RenderError.bitmap("empty") }
        try png.write(to: folder.appendingPathComponent("empty.png"))
        print("Rendered empty results with the product material")

    }

    private static func save<V: View>(_ view: V, _ name: String, folder: URL, scheme: ColorScheme) throws {
        let width: CGFloat = 420
        let height: CGFloat = 570
        let content =
            view
            .appTypography()
            .environment(\.colorScheme, scheme)
            .environment(\.locale, Locale(identifier: "en_US"))
            .environment(\.timeZone, TimeZone(secondsFromGMT: 0)!)
            .frame(width: width, height: height)
            .background(scheme == .dark ? Color(nsColor: .windowBackgroundColor) : Color(nsColor: .controlBackgroundColor))

        // AppKit-backed controls need a hosting view. A window is never created or ordered.
        let host = NSHostingView(rootView: content)
        host.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
        host.frame = CGRect(x: 0, y: 0, width: width, height: height)
        host.layoutSubtreeIfNeeded()
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { throw RenderError.bitmap(name) }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let colors = Set(
            stride(from: 0, to: bitmap.pixelsHigh, by: 7).flatMap { y in
                stride(from: 0, to: bitmap.pixelsWide, by: 7).compactMap { x in bitmap.colorAt(x: x, y: y) }
            })
        guard colors.count > 2 else { throw RenderError.bitmap(name) }
        guard let png = bitmap.representation(using: .png, properties: [:]) else { throw RenderError.bitmap(name) }
        try png.write(to: folder.appendingPathComponent(name + ".png"))
        print("Rendered \(name) at \(bitmap.pixelsWide) × \(bitmap.pixelsHigh)")
    }

    enum RenderError: Error { case bitmap(String) }
}
