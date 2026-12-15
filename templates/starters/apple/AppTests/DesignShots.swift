#if canImport(UIKit) && !os(watchOS)
import SwiftUI
import Testing
import UIKit
@testable import {{TEST_HOST_NAME}}

/// Draws the app's first screen. `make design` asks for it in each design direction, and `make see`
/// asks for each state of it, as the app is now. Both pass the path of their request in DESIGN_BOARD.
/// The pictures go beside it in a shots folder.
@MainActor
struct DesignShots {
    struct Direction: Decodable {
        let id: String
        /// `make see` sends no type and no color, so the app draws as it is built.
        let design: String?
        let width: String?
        /// The accent in each appearance: light, dark, light_contrast, dark_contrast.
        let accent: [String: String]?
        /// True from `make see`: draw each state instead of the design board's screens.
        let states: Bool?
        /// From `make see`: the names of the looks to draw. Left out, every look is drawn. The doubled look needs
        /// a run of its own, because Foundation reads the doubling setting once, when the app starts.
        let looks: [String]?
    }

    /// What the first screen is showing. `make see` draws each one.
    enum Moment: String, CaseIterable {
        case empty, results, working, failed
    }

    /// A setting `make see` draws each state in.
    struct Look {
        let name: String
        var style = UIUserInterfaceStyle.light
        var size = UIContentSizeCategory.large
        var layout = UITraitEnvironmentLayoutDirection.leftToRight
        /// Draw with strings twice as long. `make see` starts the run with Apple's setting for that.
        var isDoubled = false
    }

    /// One picture of the first screen: its file name, what it shows, and the settings it is drawn in.
    struct Screen {
        let name: String
        var style = UIUserInterfaceStyle.light
        var contrast = UIAccessibilityContrast.normal
        var size = UIContentSizeCategory.large
        var layout = UITraitEnvironmentLayoutDirection.leftToRight
        var isDoubled = false
        var moment = Moment.empty
    }

    static let board = [
        Screen(name: "light"),
        Screen(name: "dark", style: .dark),
        Screen(name: "contrast", contrast: .high),
        Screen(name: "dark-contrast", style: .dark, contrast: .high),
        Screen(name: "large", size: .accessibilityExtraExtraExtraLarge),
        Screen(name: "results", moment: .results),
    ]

    /// Right to left flips the layout and keeps the English words, as Xcode's Right-to-Left Pseudolanguage does.
    /// Doubled doubles every localized string, as its Double-Length Pseudolanguage does.
    static let looks = [
        Look(name: "light"),
        Look(name: "dark", style: .dark),
        Look(name: "large", size: .accessibilityExtraExtraExtraLarge),
        Look(name: "rtl", layout: .rightToLeft),
        Look(name: "double", isDoubled: true),
    ]

    static func states(_ names: [String]?) -> [Screen] {
        Moment.allCases.flatMap { moment in
            looks.filter { names?.contains($0.name) ?? true }.map { look in
                Screen(
                    name: "\(moment.rawValue)-\(look.name)", style: look.style, size: look.size, layout: look.layout,
                    isDoubled: look.isDoubled, moment: moment)
            }
        }
    }

    private struct SampleFailure: LocalizedError {
        var errorDescription: String? { "This is a sample failure." }
    }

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
            for screen in direction.states == true ? Self.states(direction.looks) : Self.board {
                try await draw(screen, direction: direction, in: scene, folder: folder)
            }
        }
    }

    /// A task that is showing `moment`, made the way FirstTaskTests makes one.
    private func task(showing moment: Moment) async -> FirstTask {
        switch moment {
        case .empty:
            return FirstTask()
        case .results:
            let date = Date(timeIntervalSince1970: 1_766_000_000)
            return FirstTask(sampleEntries: [
                Entry(title: "First sample", created: date),
                Entry(title: "Second sample", created: date.addingTimeInterval(-60)),
                Entry(title: "Third sample", created: date.addingTimeInterval(-120)),
            ])
        case .working:
            let task = FirstTask(patience: .zero) {
                try await Task.sleep(for: .seconds(600))
                return ""
            }
            task.start()
            await task.patienceTimer?.value
            return task
        case .failed:
            let task = FirstTask { throw SampleFailure() }
            await task.start().value
            return task
        }
    }

    private func draw(_ screen: Screen, direction: Direction, in scene: UIWindowScene, folder: URL) async throws {
        // A picture called doubled that shows single strings would be a false pass.
        try #require(
            screen.isDoubled == Self.stringsAreDoubled,
            "The \(screen.name) picture needs the app to \(screen.isDoubled ? "double" : "keep") its strings, and it does not.")
        let shown = await task(showing: screen.moment)
        let previous = scene.keyWindow
        let window = UIWindow(windowScene: scene)
        defer {
            shown.cancel()
            window.isHidden = true
            window.rootViewController = nil
            previous?.makeKey()
        }
        window.rootViewController = UIHostingController(rootView: root(shown, direction))
        window.traitOverrides.userInterfaceStyle = screen.style
        window.traitOverrides.accessibilityContrast = screen.contrast
        window.traitOverrides.preferredContentSizeCategory = screen.size
        window.traitOverrides.layoutDirection = screen.layout
        UIView.performWithoutAnimation {
            window.makeKeyAndVisible()
            window.layoutIfNeeded()
        }
        await Task.yield()
        if screen.moment == .failed {
            // SwiftUI presents the alert after the window appears.
            for _ in 0..<100 where window.rootViewController?.presentedViewController == nil {
                try await Task.sleep(for: .milliseconds(50))
            }
            try #require(window.rootViewController?.presentedViewController != nil, "The failure alert did not appear.")
            try await Task.sleep(for: .milliseconds(600))
        }
        var complete = false
        let picture = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            complete = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        try #require(complete, "The view hierarchy did not draw a complete screenshot.")
        try #require(picture.pngData()).write(to: folder.appending(path: "\(direction.id)-\(screen.name).png"))
    }

    /// Whether Foundation doubles the strings it looks up. It reads `NSDoubleLocalizedStrings` once, so a run
    /// that starts without it never doubles, and `make see` starts one run with it for the doubled look. The
    /// app's scripts/run.sh writes it as a default on the simulator for that run.
    static var stringsAreDoubled: Bool {
        let plain = "Start"
        return Bundle.main.localizedString(forKey: plain, value: nil, table: nil).count > plain.count
    }

    private func root(_ task: FirstTask, _ direction: Direction) -> some View {
        let design = direction.design.map { Self.designs[$0] ?? .default } ?? Typography.design
        let width = direction.design == nil ? Typography.width : Self.widths[direction.width ?? ""]
        return RootView(task: task)
            .appTypography(design: design, width: width)
            .tint(direction.accent.map { Color(uiColor: Self.accent($0)) })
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
