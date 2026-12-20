import XCTest

/// The four measures `make perf` runs: launch, the first result, a scroll down a long list, and the
/// memory the app used by the end of that scroll. `make perf` builds the Measure configuration, which Apple's advice
/// for performance tests asks for: "Configure your scheme to build for testing using the Release build
/// configuration" (https://developer.apple.com/documentation/xcode/writing-and-running-performance-tests,
/// read 2026-12-14). `make test` leaves these tests out.
///
/// Every launch starts with `entries` entries from Shared/MeasureFixture.swift. A simulator run compares
/// two commits on one Mac. Only a run on a device can set a budget.
///
/// XCTestCase's initializers are nonisolated and the app's code defaults to the main actor, so the
/// class opts out and each test runs on the main actor, where XCUIApplication lives.
nonisolated final class PerformanceTests: XCTestCase {
    static let entries = 2_000
    /// How far the scroll goes: this many fast flings down from the top. XCTest waits for the list to
    /// settle after each one, about 2.7 seconds on a simulator. Five reach about row 57 on an iPhone 17
    /// simulator, which covers every title in the data set but not the whole list. Reaching the last row
    /// would take about 200 flings, some nine minutes for each measured run.
    static let flings = 5

    /// Launch to the first frame. XCTApplicationLaunchMetric records "the application launch duration
    /// for a performance test" (https://developer.apple.com/documentation/xctest/xctapplicationlaunchmetric,
    /// read 2026-12-14). Each launch ends the last one first, which Apple's launch-time page calls a warm
    /// launch: "Force quit your app, and then launch it. The system will terminate your app process, and
    /// the system will perform a warm launch."
    /// (https://developer.apple.com/documentation/xcode/reducing-your-app-s-launch-time, read 2026-12-14)
    @MainActor func testLaunch() {
        let app = Self.app()
        measure(metrics: [XCTApplicationLaunchMetric()], options: Self.options()) {
            app.launch()
        }
    }

    /// The first useful result: Start pressed on the launched app, to the result on screen. Launch to
    /// the first result is this plus testLaunch. The clock starts after `launch()` returns because that
    /// call also ends the last run and sets up UI automation, 5 to 10 seconds on a simulator, which would
    /// hide the app's own time. XCTClockMetric "measures the total elapsed time during execution of the
    /// block" (https://developer.apple.com/documentation/xctest/xctclockmetric, read 2026-12-14). It
    /// includes the test's tap and query, so it compares commits and is not a person's wait.
    @MainActor func testFirstResult() {
        let app = Self.app()
        let options = Self.options()
        options.invocationOptions = [.manuallyStart]
        measure(metrics: [XCTClockMetric()], options: options) {
            app.launch()
            startMeasuring()
            app.buttons["Start"].firstMatch.tap()
            let result = app.staticTexts["It works."].firstMatch
            XCTAssertTrue(result.exists || result.waitForExistence(timeout: 30), "the first result appears")
        }
    }

    /// Five fast flings down the long list, and the memory the app used by the end of them.
    /// XCTHitchMetric measures "the number of hitches your UI encounters in a performance test"
    /// (https://developer.apple.com/documentation/xctest/xcthitchmetric, read 2026-12-14). A simulator
    /// gave no value for it on 2026-12-14, so there the table prints the hitch count as not run.
    /// XCTCPUMetric measures the app's CPU activity
    /// (https://developer.apple.com/documentation/xctest/xctcpumetric, read 2026-12-14). Read its
    /// instructions retired for slower rows: on 2026-12-14, 10 ms of work in each row raised them 86
    /// percent on a simulator, while its CPU time did not rise. A fling takes the same time however long a
    /// row takes to draw, so the durations below do not move.
    /// scrollingAndDecelerationMetric "records scroll-dragging and deceleration animations"
    /// (https://developer.apple.com/documentation/xctest/xctossignpostmetric/scrollinganddecelerationmetric,
    /// read 2026-12-14). XCTClockMetric is the flings' elapsed time, XCTest's waits for the list to settle
    /// included. XCTMemoryMetric "compares the memory use before and after running the block argument ...
    /// and reports the difference" (https://developer.apple.com/documentation/xctest/xctmemorymetric,
    /// read 2026-12-14). The way back up is not measured: a tap on the status bar, which takes a list to its top in one
    /// step. It keeps one process, so the memory comparison reads the same app before and after.
    @MainActor func testScroll() {
        let app = Self.app()
        app.launch()
        let list = Self.list(in: app)
        XCTAssertTrue(list.waitForExistence(timeout: 30), "the list of entries appears")
        let top = list.cells.firstMatch.label
        let options = Self.options()
        options.invocationOptions = [.manuallyStop]
        let metrics: [any XCTMetric] = [
            XCTHitchMetric(application: app), XCTOSSignpostMetric.scrollingAndDecelerationMetric, XCTClockMetric(),
            XCTCPUMetric(application: app), XCTMemoryMetric(application: app),
        ]
        var left = options.iterationCount + 1
        measure(metrics: metrics, options: options) {
            for _ in 0..<Self.flings { Self.fling(list, down: true) }
            stopMeasuring()
            left -= 1
            if left > 0 { Self.goToTop(of: list, where: top, in: app) }
        }
    }

    @MainActor private static func app() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-measure-entries", String(entries)]
        return app
    }

    /// Five measured runs, Apple's default, or `PERF_RUNS` from `make perf RUNS=<n>`. XCTest runs the
    /// block one extra time first and drops it: "ignoring the first iteration and recording metrics for
    /// the remaining iterations" (https://developer.apple.com/documentation/xctest/xctmeasureoptions/iterationcount,
    /// read 2026-12-14).
    private static func options() -> XCTMeasureOptions {
        let options = XCTMeasureOptions()
        if let runs = ProcessInfo.processInfo.environment["PERF_RUNS"].flatMap(Int.init), runs > 0 {
            options.iterationCount = runs
        }
        return options
    }

    @MainActor private static func list(in app: XCUIApplication) -> XCUIElement {
        #if os(macOS)
        app.outlines.firstMatch
        #else
        app.collectionViews.firstMatch
        #endif
    }

    /// Takes the list back to its first row, the one named `top`.
    @MainActor private static func goToTop(of list: XCUIElement, where top: String, in app: XCUIApplication) {
        #if os(iOS)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.01)).tap()
        for _ in 0..<50 where list.cells.firstMatch.label != top { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1)) }
        // The next run would scroll other rows, and its numbers would not compare with the ones before.
        XCTAssertEqual(list.cells.firstMatch.label, top, "a tap on the status bar takes the list to its first row")
        #else
        for _ in 0..<flings { fling(list, down: false) }
        #endif
    }

    @MainActor private static func fling(_ list: XCUIElement, down: Bool) {
        #if os(macOS)
        list.scroll(byDeltaX: 0, deltaY: down ? -2_000 : 2_000)
        #elseif os(watchOS)
        if down { list.swipeUp() } else { list.swipeDown() }
        #else
        if down { list.swipeUp(velocity: .fast) } else { list.swipeDown(velocity: .fast) }
        #endif
    }
}
