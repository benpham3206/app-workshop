#if os(iOS)
import XCTest

/// Apple's accessibility audit, run on the first screen, on Settings, and on each first-run question the
/// test can answer. `make audit` runs it on an iPhone, and `make perf` leaves it out.
///
/// `performAccessibilityAudit` "runs an accessibility audit on the current view" and fails the test for each
/// issue it finds. Its handler can stop an issue from being recorded by returning true (the header
/// XCUIApplication.h in the Xcode 27.2 SDK, read 2026-12-14). `.all` runs every audit type: contrast, element
/// detection, hit region, a sufficient element description, Dynamic Type, clipped text, and traits
/// (XCUIAccessibilityAuditTypes.h, read 2026-12-14).
///
/// Filter an issue only when it is not a fault, and name the exact element and audit type in `isNotAFault`
/// with the reason. A filter on a whole audit type would hide the next real fault of that type.
nonisolated final class AccessibilityAuditTests: XCTestCase {
    @MainActor func testFirstScreen() throws {
        let app = XCUIApplication()
        app.launch()
        #if MODULE_FIRST_RUN
        try Self.finishFirstRun(in: app)
        #endif
        XCTAssertTrue(Self.start(in: app).waitForExistence(timeout: 30), "the first screen appears")
        try Self.audit(app, screen: "the first screen")
    }

    @MainActor func testSettings() throws {
        let app = XCUIApplication()
        app.launch()
        #if MODULE_FIRST_RUN
        try Self.finishFirstRun(in: app)
        #endif
        try Self.openSettings(in: app)
        try Self.audit(app, screen: "Settings")
    }

    #if MODULE_FIRST_RUN
    /// Starts the first run again from Settings, then audits each question and answers it to reach the next.
    @MainActor func testFirstRunQuestions() throws {
        let app = XCUIApplication()
        app.launch()
        if Self.start(in: app).waitForExistence(timeout: 5) {
            try Self.openSettings(in: app)
            let delete = app.buttons["Delete Answers"].firstMatch
            XCTAssertTrue(delete.waitForExistence(timeout: 10), "Settings offers Delete Answers")
            delete.tap()
            // The confirmation shows a button of the same name over the one in Settings, and it is the last match.
            let buttons = app.buttons.matching(identifier: "Delete Answers")
            XCTAssertTrue(buttons.element(boundBy: 1).waitForExistence(timeout: 10), "the confirmation appears")
            buttons.element(boundBy: buttons.count - 1).tap()
        }
        var audited = 0
        while let proceed = Self.proceed(in: app), audited < 20 {
            try Self.audit(app, screen: "first-run question \(audited + 1)")
            audited += 1
            Self.answer(in: app)
            guard proceed.isEnabled else { break }
            proceed.tap()
        }
        XCTAssertGreaterThan(audited, 0, "the first run showed a question to audit")
    }

    /// Answers every question the test can, so the first screen is reachable. A question it cannot answer,
    /// such as the age range that opens a system sheet, stops the run with its screen in the failure.
    @MainActor private static func finishFirstRun(in app: XCUIApplication) throws {
        for _ in 0..<20 {
            guard let proceed = proceed(in: app) else { return }
            answer(in: app)
            guard proceed.isEnabled else {
                XCTFail("The first-run question cannot be answered by the audit test:\n\(app.debugDescription)")
                throw XCTSkip("A first-run question stopped the audit.")
            }
            proceed.tap()
        }
    }

    /// The button at the bottom of a first-run question, or nil when no question is on screen.
    @MainActor private static func proceed(in app: XCUIApplication) -> XCUIElement? {
        let button = app.buttons.matching(NSPredicate(format: "label IN {'Next', 'Done'}")).firstMatch
        return button.waitForExistence(timeout: 3) ? button : nil
    }

    /// A sample answer to the question on screen: text typed, or the first choice picked. A date question
    /// already holds the day its picker shows.
    @MainActor private static func answer(in app: XCUIApplication) {
        let field = app.textFields.firstMatch
        if field.exists {
            field.tap()
            field.typeText("Sample")
            return
        }
        let choices = app.cells.matching(NSPredicate(format: "traits != 0 AND NOT (label BEGINSWITH 'Next')"))
        if choices.count > 1 { choices.element(boundBy: 1).tap() }
    }
    #endif

    @MainActor private static func start(in app: XCUIApplication) -> XCUIElement {
        app.buttons["Start"].firstMatch
    }

    @MainActor private static func openSettings(in app: XCUIApplication) throws {
        let button = app.buttons.matching(NSPredicate(format: "label IN {'Settings', 'Menu'}")).firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 30), "the settings button appears")
        button.tap()
        XCTAssertTrue(app.navigationBars.buttons["Done"].waitForExistence(timeout: 10), "Settings opens")
    }

    /// Runs every audit type on the current screen. A filtered issue is not recorded.
    @MainActor private static func audit(_ app: XCUIApplication, screen: String) throws {
        try app.performAccessibilityAudit(for: .all) { issue in
            if isNotAFault(issue) { return true }
            print("AUDIT \(screen): \(issue.auditType.rawValue) \(issue.compactDescription) | element: \(issue.element?.debugDescription ?? "none")")
            return false
        }
    }

    /// Issues Apple's audit reports that are not faults. Each names its element, its audit type, and why.
    @MainActor private static func isNotAFault(_ issue: XCUIAccessibilityAuditIssue) -> Bool {
        false
    }
}
#endif
