#if canImport(UIKit) && !os(watchOS)
import SwiftUI
import Testing
import UIKit

@testable import {{TEST_HOST_NAME}}

/// The row that says the latest changes are not saved yet: it must fit its words and the Try Again button at the largest
/// text size, and the list that shows it is drawn into `docs/quality/evidence/unsaved` in light, in dark, and at that size.
@MainActor
struct UnsavedShots {
    private static let date = Date(timeIntervalSince1970: 1_766_000_000)
    private static let entries = [
        Entry(title: "Morning walk", created: date),
        Entry(title: "Evening walk", created: date.addingTimeInterval(-120)),
    ]

    struct Look {
        let name: String
        var style = UIUserInterfaceStyle.light
        var size = UIContentSizeCategory.large
        /// Every result was deleted, so the message for an empty list shares the screen with the row.
        var isEmpty = false
    }

    static let looks = [
        Look(name: "light"), Look(name: "dark", style: .dark),
        Look(name: "empty", isEmpty: true),
        Look(name: "largest", size: .accessibilityExtraExtraExtraLarge),
        Look(name: "largest-empty", size: .accessibilityExtraExtraExtraLarge, isEmpty: true),
    ]

    /// A task whose store has no room: one more result stays on screen and the save is owed.
    private func owing() async -> (task: FirstTask, disk: FirstTaskTests.FullDisk) {
        let disk = FirstTaskTests.FullDisk()
        disk.kept = Self.entries
        let task = FirstTask(store: disk) { "Another walk" }
        disk.isFull = true
        await task.start().value
        return (task, disk)
    }

    private func size(of task: FirstTask, _ type: DynamicTypeSize, width: CGFloat) -> CGSize {
        let controller = UIHostingController(rootView: UnsavedRow(task: task).padding().environment(\.dynamicTypeSize, type))
        return controller.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude))
    }

    @Test func theRowFitsTheNarrowestScreenAtTheLargestTextSize() async {
        let (task, _) = await owing()
        let width: CGFloat = 320

        let usual = size(of: task, .large, width: width)
        let largest = size(of: task, .accessibility5, width: width)

        #expect(largest.width <= width, "the row is wider than the screen at the largest size")
        #expect(largest.height > usual.height, "the words did not grow with the text size, so they may be cut off")
        // The sentence needs several lines at this size, and the button needs one more under it.
        #expect(largest.height > usual.height * 2)
    }

    // A simulator writes into this folder on the Mac. A device cannot reach it.
    #if targetEnvironment(simulator)
    @Test func drawTheRowInTheList() async throws {
        let scene = try #require(
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive })
        let folder = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "docs/quality/evidence/unsaved")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var drawn: [String: Data] = [:]

        for owed in [true, false] {
            for look in Self.looks {
                let previous = scene.keyWindow
                let window = UIWindow(windowScene: scene)
                defer {
                    window.isHidden = true
                    window.rootViewController = nil
                    previous?.makeKey()
                }
                let (task, disk) = await owing()
                if look.isEmpty {
                    for entry in task.entries { task.remove(entry) }
                }
                if !owed {
                    disk.isFull = false
                    task.trySavingAgain()
                }
                #expect(task.save == (owed ? .owed : .saved))
                #expect(task.entries.isEmpty == look.isEmpty)
                window.rootViewController = UIHostingController(rootView: root(task))
                window.traitOverrides.userInterfaceStyle = look.style
                window.traitOverrides.preferredContentSizeCategory = look.size
                UIView.performWithoutAnimation {
                    window.makeKeyAndVisible()
                    window.layoutIfNeeded()
                }
                try await Task.sleep(for: .seconds(1))
                var complete = false
                let picture = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
                    complete = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
                }
                try #require(complete, "The view hierarchy did not draw a complete screenshot.")
                let data = try #require(picture.pngData())
                let name = "\(owed ? "unsaved" : "saved")-\(look.name)"
                try data.write(to: folder.appending(path: "\(name).png"))
                drawn[name] = data
            }
        }

        // A picture of the row that looks like the list without it would be a false pass.
        for look in Self.looks {
            #expect(drawn["unsaved-\(look.name)"] != drawn["saved-\(look.name)"], "the \(look.name) pictures differ")
        }
    }
    #endif

    private func root(_ task: FirstTask) -> some View {
        RootView(task: task)
            .appTypography()
            #if SENSORS
        .environment(SensorSwitches())
            #endif
            #if MODULE_BADGES
        .environment(BadgeShelf())
        #endif
    }
}
#endif
