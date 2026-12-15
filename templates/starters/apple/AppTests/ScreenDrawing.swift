#if os(iOS)
import SwiftUI
import UIKit

/// Draws every screen in `Screens` with the iOS runtime and no simulator booted, for `make readings`.
///
/// `scripts/readings.sh` loads this test bundle into a process of its own, through `simctl spawn --standalone`, and calls
/// `draw_screens`. The process has the real UIKit, the real fonts, and the real text sizes. It has no screen, so nothing
/// composites the layers: glass and other materials are not drawn, and what lies on them is left to Apple's audit on
/// the simulator. `scripts/ScreenTests/judge.swift` then reads the pictures on the Mac.
@MainActor
enum ScreenDrawing {
    struct Look {
        let name: String
        let style: UIUserInterfaceStyle
        let size: UIContentSizeCategory
    }

    /// The looks that `make audit` runs, with the same names.
    static let looks = [
        Look(name: "light", style: .light, size: .large),
        Look(name: "light, largest text", style: .light, size: .accessibilityExtraExtraExtraLarge),
        Look(name: "dark", style: .dark, size: .large),
        Look(name: "dark, largest text", style: .dark, size: .accessibilityExtraExtraExtraLarge),
    ]

    /// The screen of one device, in points, and the pixels in each. A screen that scrolls is drawn taller, so that all of it
    /// is in one picture.
    struct Device {
        let size: CGSize
        let scale: CGFloat
        let idiom: UIUserInterfaceIdiom
        let width: UIUserInterfaceSizeClass
    }

    static let devices = [
        // An iPhone 18 Pro and an 11-inch iPad Pro.
        "iphone": Device(size: CGSize(width: 402, height: 874), scale: 3, idiom: .phone, width: .compact),
        "ipad": Device(size: CGSize(width: 834, height: 1210), scale: 2, idiom: .pad, width: .regular),
    ]
    static let tallest: CGFloat = 12_000

    /// What the Mac side reads about one picture. `scripts/ScreenTests/judge.swift` has the same names.
    struct Drawn: Encodable {
        let screen: String
        let look: String
        let isDark: Bool
        let isLargest: Bool
        let picture: String
        let scale: Double
        let saysMore: [String]
        let elements: [Element]
        /// Where the system's bars and pickers are. They are drawn by UIKit on glass, so they are not read here.
        let left: [CGRect]
    }

    struct Element: Encodable {
        let label: String
        /// The name a test finds it by, which no person hears.
        let identifier: String
        let frame: CGRect
        /// Text, a button, a switch, an image, or something else, from its accessibility traits.
        let kind: String
        /// False for a control that cannot be used now, which WCAG exempts from contrast.
        let isEnabled: Bool
    }

    /// Draws every screen in the look of this number. Each look has a process of its own, so the four draw side by side.
    static func drawAll(look number: Int, on name: String, into folder: URL) async throws {
        guard looks.indices.contains(number), let device = devices[name] else { throw Failure(description: "there is no look \(number) on \(name)") }
        let look = looks[number]
        turnOnAccessibility()
        var drawn: [Drawn] = []
        var pictures: [(URL, CGImage)] = []
        for screen in Screens.all {
            let name = "\(screen.name), \(look.name)".replacingOccurrences(of: "[^A-Za-z0-9]+", with: "-", options: .regularExpression)
            let (image, made) = try await draw(screen, look, on: device, as: "\(name).png")
            drawn.append(made)
            pictures.append((folder.appending(path: "\(name).png"), image))
        }
        // Writing a picture takes longer than drawing it, so they are written side by side.
        try await withThrowingTaskGroup(of: Void.self) { group in
            for (file, image) in pictures {
                group.addTask { try await write(image, to: file) }
            }
            try await group.waitForAll()
        }
        // Written last, so a run that stopped partway leaves no list to read.
        try JSONEncoder().encode(drawn).write(to: folder.appending(path: "look-\(number).json"))
    }

    struct Failure: Error, CustomStringConvertible {
        let description: String
    }

    @concurrent nonisolated private static func write(_ image: CGImage, to file: URL) async throws {
        guard let data = UIImage(cgImage: image).pngData() else { throw Failure(description: "no picture for \(file.lastPathComponent)") }
        try data.write(to: file)
    }

    /// Every window stays until the process ends. UIKit tells the system when a window goes away, and with no simulator
    /// booted nothing is there to hear it, which ends the process.
    private static var windows: [UIWindow] = []

    private static func draw(_ screen: Screen, _ look: Look, on device: Device, as file: String) async throws -> (CGImage, Drawn) {
        let window = UIWindow(frame: CGRect(origin: .zero, size: device.size))
        window.contentScaleFactor = device.scale
        window.traitOverrides.displayScale = device.scale
        window.traitOverrides.userInterfaceIdiom = device.idiom
        window.traitOverrides.horizontalSizeClass = device.width
        window.traitOverrides.verticalSizeClass = .regular
        window.traitOverrides.userInterfaceStyle = look.style
        window.traitOverrides.userInterfaceLevel = screen.isSheet ? .elevated : .base
        window.traitOverrides.preferredContentSizeCategory = look.size
        // Apple's Accessibility page holds an app to its minimum contrast with Increase Contrast on.
        window.traitOverrides.accessibilityContrast = .high
        windows.append(window)
        let host = UIHostingController(rootView: await screen.view())
        UIView.performWithoutAnimation {
            window.rootViewController = host
            window.isHidden = false
            window.layoutIfNeeded()
        }
        try await settle(window)
        // A list guesses the height of the rows it has not made yet, so the window grows until every row is made, and then
        // loses the room that is left over.
        while hidden(in: window) > 0.5, window.frame.height < tallest {
            window.frame.size.height = min(tallest, (window.frame.height + max(hidden(in: window), window.frame.height)).rounded(.up))
            try await settle(window)
        }
        if window.frame.height > device.size.height, hidden(in: window) < 0 {
            window.frame.size.height = max(device.size.height, (window.frame.height + hidden(in: window)).rounded(.up))
            try await settle(window)
        }
        let traits = host.traitCollection
        // A picture that says dark and shows light would be read and passed, and nobody would have looked at dark.
        guard traits.userInterfaceStyle == look.style, traits.preferredContentSizeCategory == look.size, traits.accessibilityContrast == .high
        else { throw Failure(description: "\(screen.name) was not drawn in \(look.name) with Increase Contrast on") }
        guard hidden(in: window) <= 0.5 else {
            throw Failure(description: "\(screen.name), \(look.name) is taller than \(Int(tallest)) points, so part of it was not drawn")
        }
        sharpen(window.layer, to: device.scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = device.scale
        format.opaque = true
        format.preferredRange = .standard
        let picture = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { window.layer.render(in: $0.cgContext) }
        guard let image = picture.cgImage else { throw Failure(description: "\(screen.name), \(look.name) drew no picture") }
        return (
            image,
            Drawn(
                screen: screen.name, look: look.name, isDark: look.style == .dark, isLargest: look.size != .large, picture: file,
                scale: Double(device.scale), saysMore: screen.saysMore.sorted(), elements: elements(of: window), left: systemParts(of: window))
        )
    }

    /// Lets SwiftUI finish what it does after a first layout, such as adding the rows of a list.
    private static func settle(_ window: UIWindow) async throws {
        for _ in 0..<3 {
            window.setNeedsLayout()
            window.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    /// How many points of the longest scrolling content lie outside its scroll view. Below zero, that much room is left.
    private static func hidden(in view: UIView) -> CGFloat {
        var most = -CGFloat.greatestFiniteMagnitude
        visit(view) { view in
            if let scroll = view as? UIScrollView, !(scroll is UITextView), scroll.window != nil, !isSystemPart(scroll) {
                let inset = scroll.adjustedContentInset
                most = max(most, scroll.contentSize.height + inset.top + inset.bottom - scroll.bounds.height)
            }
            return !isSystemPart(view)
        }
        return most == -.greatestFiniteMagnitude ? 0 : most
    }

    private static func visit(_ view: UIView, _ body: (UIView) -> Bool) {
        guard !view.isHidden, view.alpha > 0.01, body(view) else { return }
        for child in view.subviews { visit(child, body) }
    }

    /// The system draws its bars, its search field, and its pickers itself, on glass or with a mask over them. A large title
    /// and the search field at the bottom of the screen are in views of their own, beside the bar and not in it.
    private static func isSystemPart(_ view: UIView) -> Bool {
        view is UINavigationBar || view is UIToolbar || view is UITabBar || view is UISearchBar || view is UITextField
            || view is UIPickerView || view is UIDatePicker || String(describing: type(of: view)).contains("NavigationBarLargeTitle")
    }

    private static func systemParts(of window: UIWindow) -> [CGRect] {
        var found: [CGRect] = []
        visit(window) { view in
            guard isSystemPart(view) else { return true }
            found.append(view.convert(view.bounds, to: window))
            return false
        }
        return found
    }

    /// The accessibility elements of the window, and every UIKit label, which is an element only with VoiceOver's own
    /// bundles loaded. SwiftUI gives the elements inside a `ScrollView` only with those bundles too, so they are not here
    /// (iOS 27.2, seen 2026-12-15). The Mac side reads their text from the picture, as it reads every line that no element names.
    private static func elements(of window: UIWindow) -> [Element] {
        var found: [Element] = []
        var seen: Set<ObjectIdentifier> = []
        func add(_ item: NSObject) {
            let frame = item.accessibilityFrame
            guard frame.width > 0, frame.height > 0 else { return }
            let named = #selector(getter: UIAccessibilityIdentification.accessibilityIdentifier)
            let identifier = item.responds(to: named) ? item.perform(named)?.takeUnretainedValue() as? String ?? "" : ""
            let traits = item.accessibilityTraits
            found.append(
                Element(
                    label: item.accessibilityLabel ?? "", identifier: identifier, frame: frame, kind: kind(of: traits),
                    isEnabled: !traits.contains(.notEnabled)))
        }
        func walk(_ item: NSObject) {
            guard seen.insert(ObjectIdentifier(item)).inserted else { return }
            if let view = item as? UIView {
                guard !view.isHidden, view.alpha > 0.01, !isSystemPart(view) else { return }
                if let label = view as? UILabel {
                    if !(label.text ?? "").isEmpty {
                        let frame = label.convert(label.bounds, to: window)
                        found.append(Element(label: label.text ?? "", identifier: "", frame: frame, kind: "text", isEnabled: label.isEnabled))
                    }
                    return
                }
            }
            if item.isAccessibilityElement {
                add(item)
                return
            }
            // What a UI test walks. SwiftUI gives the elements of a scroll view here and not in `accessibilityElements`.
            for element in (item.automationElements ?? []) + (item.accessibilityElements ?? []) {
                if let element = element as? NSObject { walk(element) }
            }
            if let view = item as? UIView { for child in view.subviews { walk(child) } }
        }
        walk(window)
        // SwiftUI gives the same element from more than one view.
        var unique: Set<String> = []
        return found.filter { unique.insert("\($0.label) \($0.frame) \($0.kind)").inserted }
    }

    private static func kind(of traits: UIAccessibilityTraits) -> String {
        if traits.contains(.toggleButton) { return "switch" }
        if traits.contains(.button) || traits.contains(.link) { return "button" }
        if traits.contains(.image) { return "image" }
        if traits.contains(.staticText) || traits.contains(.header) { return "text" }
        return "other"
    }

    /// Draws each layer again at the scale of the picture. With no screen, UIKit draws text for a screen of scale 1 or 2.
    private static func sharpen(_ layer: CALayer, to scale: CGFloat) {
        if layer.contentsScale != scale {
            layer.contentsScale = scale
            layer.setNeedsDisplay()
            layer.displayIfNeeded()
        }
        for child in layer.sublayers ?? [] { sharpen(child, to: scale) }
    }

    /// SwiftUI makes its accessibility elements only when something asks for them, such as VoiceOver or a UI test. In a
    /// UI test the system sets this switch. Here the process sets it for itself, and Reduce Motion with it, so that a
    /// picture shows each screen at rest and not partway through an animation. Only this test code calls it.
    private static func turnOnAccessibility() {
        let library = dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW)
        for name in ["_AXSSetAutomationEnabled", "_AXSApplicationAccessibilitySetEnabled", "_AXSSetReduceMotionEnabled"] {
            guard let found = dlsym(library, name) else { continue }
            unsafeBitCast(found, to: (@convention(c) (Bool) -> Void).self)(true)
        }
    }
}

/// What `scripts/ScreenTests/launch.c` calls. It writes the pictures of one look into `folder` and ends the process: 0 when
/// every screen was drawn, and 1 with the reason when one was not.
@_cdecl("draw_screens")
nonisolated func drawScreens(folder: UnsafePointer<CChar>, device: UnsafePointer<CChar>, look: Int32) {
    let folder = URL(filePath: String(cString: folder), directoryHint: .isDirectory)
    let device = String(cString: device)
    Task { @MainActor in
        do {
            try await ScreenDrawing.drawAll(look: Int(look), on: device, into: folder)
            exit(0)
        } catch {
            print("NOT DRAWN: \(error)")
            exit(1)
        }
    }
    RunLoop.main.run()
}
#endif
