#if canImport(UIKit) && !os(watchOS)
import SwiftUI
import Testing
import UIKit

@testable import {{TEST_HOST_NAME}}

/// Draws the results list with the search field in each of its three states (nothing typed, results, and no
/// results), each in light, in dark, and at the largest text size, into `docs/quality/evidence/search`.
@MainActor
struct SearchShots {
    struct State {
        let name: String
        let query: String
        let expected: SearchState
    }

    struct Look {
        let name: String
        var style = UIUserInterfaceStyle.light
        var size = UIContentSizeCategory.large
    }

    static let states = [
        State(name: "nothing-typed", query: "", expected: .nothingTyped),
        State(name: "results", query: "walk", expected: .results),
        State(name: "no-results", query: "zebra", expected: .noMatch),
    ]
    static let looks = [Look(name: "light"), Look(name: "dark", style: .dark), Look(name: "largest", size: .accessibilityExtraExtraExtraLarge)]

    private static let date = Date(timeIntervalSince1970: 1_766_000_000)
    private static let entries = [
        Entry(title: "Morning walk", created: date),
        Entry(title: "Café stop", created: date.addingTimeInterval(-60)),
        Entry(title: "Evening walk", created: date.addingTimeInterval(-120)),
    ]

    /// The states are drawn from the same rule the list uses, so a picture cannot show a state the code never reaches.
    @Test func eachStateIsTheOneItsQueryShould() {
        for state in Self.states {
            #expect(Self.entries.searchState(for: state.query) == state.expected, "\(state.name)")
        }
    }

    // A simulator writes into this folder on the Mac. A device cannot reach it.
    #if targetEnvironment(simulator)
    @Test func drawEachState() async throws {
        let scene = try #require(
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive })
        let folder = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "docs/quality/evidence/search")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var drawn: [String: Data] = [:]

        for state in Self.states {
            for look in Self.looks {
                let previous = scene.keyWindow
                let window = UIWindow(windowScene: scene)
                defer {
                    window.isHidden = true
                    window.rootViewController = nil
                    previous?.makeKey()
                }
                let task = FirstTask(sampleEntries: Self.entries)
                window.rootViewController = UIHostingController(rootView: root(task, query: state.query))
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
                try data.write(to: folder.appending(path: "\(state.name)-\(look.name).png"))
                drawn["\(state.name)-\(look.name)"] = data
            }
        }

        // A picture of a state that looks like another state's would be a false pass.
        for look in Self.looks {
            let pictures = Self.states.compactMap { drawn["\($0.name)-\(look.name)"] }
            #expect(Set(pictures).count == Self.states.count, "the \(look.name) pictures of the three states differ")
        }
    }
    #endif

    private func root(_ task: FirstTask, query: String) -> some View {
        RootView(task: task, query: query)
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
