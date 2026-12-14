#if canImport(UIKit) && !os(watchOS)
import SwiftUI
import Testing
import UIKit
@testable import {{TEST_HOST_NAME}}

/// Draws the app's first screen for each direction. `make design` passes the path to this
/// run's directions in DESIGN_BOARD. The pictures go beside it in a shots folder.
@MainActor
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
        var showResults = false
    }

    static let screens = [
        Screen(name: "light"),
        Screen(name: "dark", style: .dark),
        Screen(name: "contrast", contrast: .high),
        Screen(name: "dark-contrast", style: .dark, contrast: .high),
        Screen(name: "large", size: .accessibilityExtraExtraExtraLarge),
        Screen(name: "results", showResults: true),
    ]

    @Test(.enabled(if: ProcessInfo.processInfo.environment["DESIGN_SHOTS"] == "1"))
    func drawTheFirstScreenInEachDirection() async throws {
        let input = try #require(ProcessInfo.processInfo.environment["DESIGN_BOARD"])
        let config = URL(filePath: input)
        let directions = try JSONDecoder().decode([Direction].self, from: Data(contentsOf: config))
        let folder = config.deletingLastPathComponent().appending(path: "shots")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let scene = try #require(
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                .first { $0.activationState == .foregroundActive })

        for direction in directions {
            for screen in Self.screens {
                try await draw(screen, direction: direction, in: scene, folder: folder)
            }
        }
    }

    private func draw(_ screen: Screen, direction: Direction, in scene: UIWindowScene, folder: URL) async throws {
        let date = Date(timeIntervalSince1970: 1_766_000_000)
        let entries =
            screen.showResults
            ? [
                Entry(title: "First sample", created: date),
                Entry(title: "Second sample", created: date.addingTimeInterval(-60)),
                Entry(title: "Third sample", created: date.addingTimeInterval(-120)),
            ] : []
        let previous = scene.keyWindow
        let window = UIWindow(windowScene: scene)
        defer {
            window.isHidden = true
            previous?.makeKey()
        }
        window.rootViewController = UIHostingController(rootView: root(FirstTask(sampleEntries: entries), direction))
        window.traitOverrides.userInterfaceStyle = screen.style
        window.traitOverrides.accessibilityContrast = screen.contrast
        window.traitOverrides.preferredContentSizeCategory = screen.size
        UIView.performWithoutAnimation {
            window.makeKeyAndVisible()
            window.layoutIfNeeded()
        }
        await Task.yield()
        var complete = false
        let picture = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            complete = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        try #require(complete, "The view hierarchy did not draw a complete screenshot.")
        try #require(picture.pngData()).write(to: folder.appending(path: "\(direction.id)-\(screen.name).png"))
    }

    private func root(_ task: FirstTask, _ direction: Direction) -> some View {
        RootView(task: task)
            .appTypography(design: Self.designs[direction.design] ?? .default, width: Self.widths[direction.width])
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
            let name =
                (traits.userInterfaceStyle == .dark ? "dark" : "light")
                + (traits.accessibilityContrast == .high ? "_contrast" : "")
            let value = UInt32((values[name] ?? "#000000").dropFirst(), radix: 16) ?? 0
            return UIColor(
                red: Double(value >> 16 & 0xFF) / 255, green: Double(value >> 8 & 0xFF) / 255,
                blue: Double(value & 0xFF) / 255, alpha: 1)
        }
    }
}
#endif
