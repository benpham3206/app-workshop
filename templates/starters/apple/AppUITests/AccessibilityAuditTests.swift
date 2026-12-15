#if os(iOS)
import UIKit
import XCTest

/// Apple's accessibility audit, run on the first screen, on every part of Settings, and on each first-run
/// question the test can answer. `make audit` runs these with Increase Contrast on.
///
/// `performAccessibilityAudit` "runs an accessibility audit on the current view" and fails the test for each
/// issue it finds. Its handler can stop an issue from being recorded by returning true (the header
/// XCUIApplication.h in the Xcode 27.2 SDK, read 2026-12-14). `.all` runs every audit type: contrast, element
/// detection, hit region, a sufficient element description, Dynamic Type, clipped text, and traits
/// (XCUIAccessibilityAuditTypes.h, read 2026-12-14).
///
/// What each look runs, and why that misses nothing:
/// - Every audit type runs once, in light, at the default text size and at the largest. Element detection, hit
///   region, description, traits, Dynamic Type, and clipping read the layout and the text, and neither the
///   appearance nor Increase Contrast changes those. In the log of 2026-12-15 the 36 findings of those types were the
///   same, element for element, in light and in dark and with Increase Contrast on and off. The two sizes differ,
///   because the layout does.
/// - Contrast runs in dark too, at both sizes, because the colors differ there and the ground behind a text can
///   change with the layout. Dark runs contrast alone.
/// - Increase Contrast is on for all of it. Apple's Accessibility page (Human Interface Guidelines, read 2026-12-14)
///   says: "If your app doesn't provide this minimum contrast by default, ensure it at least provides a higher
///   contrast color scheme when the system setting Increase Contrast is turned on." So the run with it on is the
///   strict one, and a run with it off could only record what the run with it on holds to the minimum.
///
/// An issue is not recorded when a measurement made here settles it (`AuditRun`), or when it is not a fault and
/// `isNotAFault` names the exact element and audit type with the page that says so. A filter on a whole audit type
/// would hide the next real fault of that type.
nonisolated final class AccessibilityAuditTests: XCTestCase {
    /// One way a screen can look: light or dark, at the default text size or the largest, and the audit types it runs.
    struct Look {
        let name: String
        let appearance: XCUIDevice.Appearance
        let largestText: Bool
        let types: XCUIAccessibilityAuditType
    }

    /// The default size comes before the largest in light, so a finding about growth has both readings by the end.
    static let looks = [
        Look(name: "light", appearance: .light, largestText: false, types: .all),
        Look(name: "light, largest text", appearance: .light, largestText: true, types: .all),
        Look(name: "dark", appearance: .dark, largestText: false, types: .contrast),
        Look(name: "dark, largest text", appearance: .dark, largestText: true, types: .contrast),
    ]

    @MainActor func testFirstScreen() throws {
        try eachLook { look, app, run in
            #if MODULE_FIRST_RUN
            try Self.finishFirstRun(in: app)
            #endif
            XCTAssertTrue(Self.start(in: app).waitForExistence(timeout: 30), "the first screen appears")
            try Self.audit(app, screen: "the first screen", look: look, run: run)
        }
    }

    /// Opens Settings to its full height, then audits it from the top to the last row, one screenful at a time.
    @MainActor func testSettings() throws {
        try eachLook { look, app, run in
            #if MODULE_FIRST_RUN
            try Self.finishFirstRun(in: app)
            #endif
            try Self.openSettings(in: app)
            try Self.auditSettings(in: app, look: look, run: run)
        }
    }

    #if MODULE_FIRST_RUN
    /// Starts the first run again from Settings, then audits each question and answers it to reach the next.
    @MainActor func testFirstRunQuestions() throws {
        try eachLook { look, app, run in
            if Self.start(in: app).waitForExistence(timeout: 5) {
                try Self.openSettings(in: app)
                Self.expandSheet(in: app)
                let delete = app.buttons["Delete Answers"].firstMatch
                Self.reveal(delete, in: app)
                XCTAssertTrue(delete.waitForExistence(timeout: 10), "Settings offers Delete Answers")
                delete.tap()
                // The confirmation shows a button of the same name over the one in Settings, and it is the last match.
                let buttons = app.buttons.matching(identifier: "Delete Answers")
                XCTAssertTrue(buttons.element(boundBy: 1).waitForExistence(timeout: 10), "the confirmation appears")
                buttons.element(boundBy: buttons.count - 1).tap()
            }
            var audited = 0
            while let proceed = Self.proceed(in: app), audited < 20 {
                try Self.audit(app, screen: "first-run question \(audited + 1)", look: look, run: run)
                audited += 1
                Self.answer(in: app)
                guard proceed.isEnabled else {
                    XCTFail("The audit cannot answer question \(audited), so it read none after it:\n\(app.debugDescription)")
                    break
                }
                proceed.tap()
            }
            XCTAssertGreaterThan(audited, 0, "the first run showed a question to audit")
            XCTAssertTrue(Self.start(in: app).waitForExistence(timeout: 10), "the first run ended, so every question was audited")
        }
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

    /// Runs `body` once in each look, on a fresh launch, and leaves the device in the appearance it had. When every look
    /// is done, the findings that waited for both text sizes are settled.
    @MainActor private func eachLook(_ body: (Look, XCUIApplication, AuditRun) throws -> Void) throws {
        let original = XCUIDevice.shared.appearance
        defer { XCUIDevice.shared.appearance = original }
        // The audit reads every contrast issue under the rule for Increase Contrast on, so it stops if that is not the
        // setting the system reports.
        XCTAssertTrue(Self.increaseContrast, "Increase Contrast is on. `make audit` turns it on in the simulator.")
        let run = AuditRun()
        for look in Self.looks {
            XCUIDevice.shared.appearance = look.appearance
            let app = XCUIApplication()
            if look.largestText {
                app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
            }
            app.launch()
            try body(look, app, run)
            app.terminate()
        }
        run.settle()
        print("MEASURED \(run.disproved) findings of this test were disproved by what each element's picture measured")
    }

    @MainActor private static func start(in app: XCUIApplication) -> XCUIElement {
        app.buttons["Start"].firstMatch
    }

    @MainActor private static func openSettings(in app: XCUIApplication) throws {
        let button = app.buttons.matching(NSPredicate(format: "label IN {'Settings', 'Menu'}")).firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 30), "the settings button appears")
        button.tap()
        XCTAssertTrue(sheetBar(in: app).waitForExistence(timeout: 10), "Settings opens\n\(app.debugDescription)")
    }

    /// The navigation bar of the Settings sheet: the one that holds the standard Close button, or a Done button.
    @MainActor private static func sheetBar(in app: XCUIApplication) -> XCUIElement {
        app.navigationBars.containing(NSPredicate(format: "label IN {'Close', 'Done'}")).firstMatch
    }

    /// Settings opens at half height, and the audit sees only what is on screen. Dragging the sheet up takes it to full
    /// height. At the largest text size a drag that starts on the bar did not move the sheet on 2026-12-15, and one that
    /// starts at the sheet's handle did. So the drag is tried from the handle, then the bar, then the list, and the log
    /// says which one worked.
    @MainActor private static func expandSheet(in app: XCUIApplication) {
        let bar = sheetBar(in: app)
        let top = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.02))
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let grabs: [(name: String, start: () -> XCUICoordinate)] = [
            ("the handle", { origin.withOffset(CGVector(dx: app.frame.midX, dy: bar.frame.minY - 12)) }),
            ("the bar", { bar.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)) }),
            ("the list", { settingsForm(in: app).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)) }),
        ]
        for grab in grabs {
            let before = bar.frame.minY
            grab.start().press(forDuration: 0.1, thenDragTo: top)
            let moved = NSPredicate { _, _ in bar.frame.minY < before }
            if XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: moved, object: nil)], timeout: 5) == .completed {
                print("EXPANDED Settings by dragging from \(grab.name)")
                return
            }
        }
        XCTFail("Settings opens to full height")
    }

    /// The list in the Settings sheet: the list that starts lowest on screen, because the sheet is presented over the
    /// app's own list and starts below the top of the screen. A list builds its rows as they come into view, so no
    /// row can be asked for to find it.
    @MainActor private static func settingsForm(in app: XCUIApplication) -> XCUIElement {
        let lists = app.collectionViews.allElementsBoundByIndex
        return lists.max { $0.frame.minY < $1.frame.minY } ?? app.collectionViews.firstMatch
    }

    /// The labels of the rows and section titles on screen in Settings.
    @MainActor private static func visibleRows(in app: XCUIApplication) -> [String] {
        let form = settingsForm(in: app)
        return (form.cells.allElementsBoundByIndex + form.staticTexts.allElementsBoundByIndex).map(\.label)
    }

    /// The sheet's navigation bar as the audit finds it: where it ends, and the frames of what it holds.
    struct Bar {
        let bottom: CGFloat
        let frames: [CGRect]
    }

    @MainActor private static func bar(in app: XCUIApplication) -> Bar {
        let bar = sheetBar(in: app)
        let held = bar.descendants(matching: .any).allElementsBoundByIndex.map(\.frame)
        return Bar(bottom: bar.frame.maxY, frames: held)
    }

    /// The labels of the elements in Settings that lie wholly below the bar and wholly on screen. The audit of
    /// that part reads each of them as it is drawn, with nothing over it.
    @MainActor private static func wholeRows(in app: XCUIApplication, below bar: Bar) -> Set<String> {
        let form = settingsForm(in: app)
        let screen = app.frame
        let elements =
            form.cells.allElementsBoundByIndex + form.staticTexts.allElementsBoundByIndex
            + form.buttons.allElementsBoundByIndex + form.switches.allElementsBoundByIndex
        return Set(elements.filter { $0.frame.minY >= bar.bottom && $0.frame.maxY <= screen.maxY }.map(\.label))
    }

    /// Drags Settings up by a little over half a screenful, so the part below shares some of the part above.
    @MainActor private static func scrollSettings(in app: XCUIApplication) {
        let form = settingsForm(in: app)
        form.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8))
            .press(
                forDuration: 0.05, thenDragTo: form.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25)),
                withVelocity: .slow, thenHoldForDuration: 0.3)
    }

    /// Takes Settings back to its first row by closing the sheet and opening it again, which starts a new list at its
    /// top. A drag down cannot do it, because a drag down on a list that is already at its top moves the sheet.
    @MainActor private static func reopenSettings(in app: XCUIApplication) throws {
        sheetBar(in: app).buttons.firstMatch.tap()
        XCTAssertTrue(sheetBar(in: app).waitForNonExistence(timeout: 10), "Settings closes")
        try openSettings(in: app)
        expandSheet(in: app)
    }

    /// The pixels of the list without its right edge, where the scroll indicator shows for a moment after a drag. Two
    /// equal pictures, one before a drag and one after, mean the list is at its end. Rows cannot say so: at the
    /// largest text size one section footer fills the screen, and the labels stay the same.
    @MainActor private static func picture(of form: XCUIElement) -> Data? {
        guard let whole = UIImage(data: form.screenshot().pngRepresentation)?.cgImage else { return nil }
        let kept = CGRect(x: 0, y: 0, width: Int(Double(whole.width) * 0.9), height: whole.height)
        return whole.cropping(to: kept)?.dataProvider?.data as Data?
    }

    /// Scrolls Settings until `element` can be tapped. A list builds its rows as they come into view, so at the
    /// largest text size a row lower down does not exist until then.
    @MainActor private static func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<15 where !(element.exists && element.isHittable) { scrollSettings(in: app) }
    }

    /// Audits Settings at full height from the top, then again after each drag of a little over half a screenful, until a
    /// drag moves nothing. Each section is audited, the last one too, and the log names what each part held.
    ///
    /// The audit changes the text size to test it, and that can leave the list somewhere else. When the list is not
    /// where it was before the audit, Settings is opened again and dragged to the next part from its top.
    ///
    /// The bar is translucent and the rows scroll under it, so an element under the bar is drawn through the bar's
    /// material, and its contrast says what the bar does to it. The audit of a part does not record an issue on an
    /// element under the bar, and the audit of the part where the element lies whole does. The test fails if an
    /// element was under the bar and never lay whole below it.
    @MainActor private static func auditSettings(in app: XCUIApplication, look: Look, run: AuditRun) throws {
        expandSheet(in: app)
        var seen: Set<String> = []
        var whole: Set<String> = []
        var covered: Set<String> = []
        var previous: Data?
        var displaced = false
        for part in 1...40 {
            if displaced {
                try reopenSettings(in: app)
                for _ in 1..<part { scrollSettings(in: app) }
            } else if part > 1 {
                scrollSettings(in: app)
            }
            let before = picture(of: settingsForm(in: app))
            if part > 1, before != nil, before == previous { break }
            previous = before
            let rows = visibleRows(in: app)
            seen.formUnion(rows)
            let bar = bar(in: app)
            whole.formUnion(wholeRows(in: app, below: bar))
            print("AUDITING Settings part \(part), \(look.name): \(rows.joined(separator: " | "))")
            covered.formUnion(try audit(app, screen: "Settings part \(part)", look: look, run: run, bar: bar))
            displaced = picture(of: settingsForm(in: app)) != before
        }
        for section in ["Version", "Your Data", "Crash Reports"] {
            XCTAssertTrue(
                seen.contains { $0.localizedCaseInsensitiveContains(section) },
                "the audit reached \(section) in Settings")
        }
        XCTAssertTrue(
            covered.isSubset(of: whole),
            "These were under the bar in every part where an issue was found on them, and never whole below it: \(covered.subtracting(whole).sorted())")
    }

    /// Whether Increase Contrast is on, as the system reports it to the test.
    @MainActor private static var increaseContrast: Bool { UIAccessibility.isDarkerSystemColorsEnabled }

    /// Runs the look's audit types on the current screen. A filtered issue is not recorded. With a `bar`, an issue on an
    /// element under it, or cut by the bottom of the screen, is not recorded either, and the labels of those elements are
    /// returned: no picture of a cut element can be read, and the part where it lies whole is audited as well. Every other
    /// issue is measured by `AuditRun` and is recorded unless the measurement disproves it.
    @MainActor @discardableResult
    private static func audit(_ app: XCUIApplication, screen: String, look: Look, run: AuditRun, bar: Bar? = nil) throws -> Set<String> {
        let name = "\(screen), \(look.name), Increase Contrast on"
        save(app, as: name)
        // The texts as they are drawn now, before the audit changes the text size to test it.
        let survey = AuditSurvey.take(of: app, below: bar?.bottom)
        run.record(survey, largestText: look.largestText)
        var covered: Set<String> = []
        try app.performAccessibilityAudit(for: look.types) { issue in
            if isNotAFault(issue) { return true }
            let detail = issue.detailedDescription.replacingOccurrences(of: "\n", with: " ")
            let line = "\(name): \(issue.auditType.rawValue) \(issue.compactDescription) (\(detail)) | element: \(issue.element?.debugDescription ?? "none")"
            if let bar, let element = issue.element, !bar.frames.contains(element.frame) {
                if element.frame.minY < bar.bottom {
                    print("UNDER THE BAR \(line)")
                    covered.insert(element.label)
                    return true
                }
                if element.frame.maxY > app.frame.maxY {
                    print("CUT BY THE SCREEN \(line)")
                    covered.insert(element.label)
                    return true
                }
            }
            switch run.judge(issue, line: line, screen: screen, survey: survey) {
            case .waits:
                return true
            case .disproved(let measurement):
                print("DISPROVED \(line) | measured: \(measurement)")
                run.countDisproved()
                return true
            case .fails(let why):
                print("AUDIT \(line) | measured: \(why)")
                return false
            }
        }
        return covered
    }

    /// Issues Apple's audit reports that are not faults. Each names its element, its audit type, and why.
    @MainActor private static func isNotAFault(_ issue: XCUIAccessibilityAuditIssue) -> Bool {
        // WCAG 2.2, success criterion 1.4.3 (https://www.w3.org/WAI/WCAG22/Understanding/contrast-minimum.html,
        // read 2026-12-14): "Text or images of text that are part of an inactive user interface component ... have
        // no contrast requirement." A control that is not enabled, such as Next before the question has an answer,
        // is exempt from contrast and from nothing else.
        if issue.auditType == .contrast, issue.element?.isEnabled == false { return true }
        return false
    }

    /// Saves a picture of the screen the audit is about to read into the folder in AUDIT_PICTURES, when it is set.
    /// Set TEST_RUNNER_AUDIT_PICTURES to a folder before `make audit` to keep them.
    @MainActor private static func save(_ app: XCUIApplication, as name: String) {
        guard let folder = ProcessInfo.processInfo.environment["AUDIT_PICTURES"] else { return }
        let file = name.replacingOccurrences(of: "[^A-Za-z0-9]+", with: "-", options: .regularExpression)
        let url = URL(filePath: folder, directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: url.appending(path: "\(file).png"))
    }
}
#endif
