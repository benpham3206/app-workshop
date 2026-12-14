#if canImport(UIKit) && !os(watchOS)
import SwiftUI
import Testing
import UIKit
@testable import {{TEST_HOST_NAME}}

/// Draws the app's first screen once for each design direction, so a direction is chosen by
/// looking at the running app and not at a mock-up.
///
/// `make design` writes the directions to `design/board.json`, runs this with `DESIGN_SHOTS`
/// set, and builds `docs/design/board/index.html` from the pictures. An ordinary test run skips
/// it. It runs in the Simulator, where a test can read and write the project's own folder.
struct DesignShots {
    struct Direction: Decodable {
        let id: String
        let design: String
        let width: String
        /// The accent in each appearance: light, dark, light_contrast, dark_contrast.
        let accent: [String: String]
    }

    /// One picture of the first screen: its file name, and the settings it is drawn in.
    struct Screen {
        let name: String
        var style = UIUserInterfaceStyle.light
        var contrast = UIAccessibilityContrast.normal
        var size = UIContentSizeCategory.large
        var results = 0
    }

    static let screens = [
        Screen(name: "light"),
        Screen(name: "dark", style: .dark),
        Screen(name: "contrast", contrast: .high),
        Screen(name: "large", size: .accessibilityExtraExtraExtraLarge),
        Screen(name: "results", results: 3),
    ]

    @Test(.enabled(if: ProcessInfo.processInfo.environment["DESIGN_SHOTS"] != nil))
    func drawTheFirstScreenInEachDirection() async throws {
        let project = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let directions = try JSONDecoder().decode(
            [Direction].self, from: Data(contentsOf: project.appending(path: "design/board.json")))
        let folder = project.appending(path: "docs/design/board/shots")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)

        for direction in directions {
            for screen in Self.screens {
                let task = FirstTask()
                for _ in 0..<screen.results { await task.start().value }
                let window = UIWindow(windowScene: scene)
                window.rootViewController = UIHostingController(rootView: root(task, direction))
                window.traitOverrides.userInterfaceStyle = screen.style
                window.traitOverrides.accessibilityContrast = screen.contrast
                window.traitOverrides.preferredContentSizeCategory = screen.size
                window.makeKeyAndVisible()
                // The bars and the list lay out over the next few frames.
                try await Task.sleep(for: .milliseconds(400))
                let picture = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
                    window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
                }
                try #require(picture.pngData()).write(to: folder.appending(path: "\(direction.id)-\(screen.name).png"))
                window.isHidden = true
            }
        }
    }

    /// The root view as the app shows it, in one direction's type and accent. When the app's
    /// root needs another object from the environment, add it here too.
    private func root(_ task: FirstTask, _ direction: Direction) -> some View {
        RootView(task: task)
            .fontDesign(Self.designs[direction.design] ?? .default)
            .fontWidth(Self.widths[direction.width])
            .tint(Color(uiColor: Self.accent(direction.accent)))
            #if SENSORS
            .environment(SensorSwitches())
            #endif
            #if MODULE_BADGES
            .environment(BadgeShelf())
            #endif
    }

    static let designs: [String: Font.Design] = ["rounded": .rounded, "serif": .serif, "monospaced": .monospaced]
    static let widths: [String: Font.Width] = ["compressed": .compressed, "condensed": .condensed, "expanded": .expanded]

    /// One color that changes with the appearance, the way the asset catalog's accent does.
    static func accent(_ values: [String: String]) -> UIColor {
        UIColor { traits in
            let name = (traits.userInterfaceStyle == .dark ? "dark" : "light")
                + (traits.accessibilityContrast == .high ? "_contrast" : "")
            let value = UInt32((values[name] ?? "#000000").dropFirst(), radix: 16) ?? 0
            return UIColor(red: Double(value >> 16 & 0xFF) / 255, green: Double(value >> 8 & 0xFF) / 255,
                           blue: Double(value & 0xFF) / 255, alpha: 1)
        }
    }
}
#endif
