#if canImport(UIKit) && !os(watchOS)
import Testing
import UIKit

/// The picture of a window for a test that saves what a screen looks like.
@MainActor
enum WindowPicture {
    /// The window's picture once it holds still: the first one that is the same as the one before it. SwiftUI adds the rows
    /// of a list after the first layout, which takes a few hundredths of a second here and longer on a busy Mac. A
    /// picture that never holds still, such as one with Dew in it, is taken when `seconds` have passed.
    static func settled(_ window: UIWindow, within seconds: Double = 1) async throws -> UIImage {
        let deadline = ContinuousClock.now + .seconds(seconds)
        var last = try picture(of: window)
        while ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(60))
            let next = try picture(of: window)
            if next.cgImage?.dataProvider?.data == last.cgImage?.dataProvider?.data { return next }
            last = next
        }
        return last
    }

    private static func picture(of window: UIWindow) throws -> UIImage {
        var complete = false
        let picture = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            complete = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        try #require(complete, "The view hierarchy did not draw a complete screenshot.")
        return picture
    }
}
#endif
