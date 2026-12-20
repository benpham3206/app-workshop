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
/// - `make readings` measures the contrast, the growth, and the whole words of every text on these screens, and of more
///   screens, in all four looks, and the contrast of every button that is drawn with no words. So this audit is here for
///   what those pictures cannot show: whether an element can be found at all, is large enough to hit, says what it is,
///   and has the right traits, and what lies on glass.
/// - Those types run in light, at the default text size and at the largest, on every part of every screen. They read the
///   layout and the text, and neither the appearance nor Increase Contrast changes those. In the log of 2026-12-15 their
///   findings were the same, element for element, in light and in dark and with Increase Contrast on and off.
/// - Contrast, Dynamic Type, and clipped text run on the first part of each screen, at both sizes, and contrast runs there
///   in dark too. The bar of the screen is in that part, and the bar is what the readings leave out. Dynamic Type and
///   clipping change the text size to test it, which moves a list. Contrast makes one color object for each pixel of each
///   element, in a process of the simulator that goes on with it after a call has run out of time, so on a long screen it
///   took longer than everything else and then failed (Xcode 27.3, iOS 27.2, seen 2026-12-15).
/// - Increase Contrast is on for all of it. Apple's Accessibility page (Human Interface Guidelines, read 2026-12-14)
///   says: "If your app doesn't provide this minimum contrast by default, ensure it at least provides a higher
///   contrast color scheme when the system setting Increase Contrast is turned on." So the run with it on is the
///   strict one, and a run with it off could only record what the run with it on holds to the minimum.
///
/// An issue is not recorded when a measurement made here settles it (`AuditRun`), or when it is not a fault and
/// `isNotAFault` names the exact element and audit type with the page that says so. A filter on a whole audit type
/// would hide the next real fault of that type.
nonisolated final class AccessibilityAuditTests: XCTestCase {
    /// One text size a screen is audited at. The default size comes first, so a finding about growth has both readings by
    /// the end.
    enum Size: String, CaseIterable {
        case standard = "default"
        case largest

        /// The name a look has in the log, such as "dark, largest text". `make readings` uses the same names.
        func look(dark: Bool) -> String { (dark ? "dark" : "light") + (self == .largest ? ", largest text" : "") }
    }

    /// Set this to false for an app that keeps one appearance on purpose. Otherwise a run in which dark looks like light
    /// fails, because nobody has looked at dark then. On 2026-12-15 51 pictures that a run had named dark were light.
    static let drawsDark = true

    /// The types that say what an element is. They run on every part of a long screen.
    static let everyPart: XCUIAccessibilityAuditType = [.elementDetection, .hitRegion, .sufficientElementDescription, .trait]

    /// Every screen in one walk at each size: the first-run questions, when the app has them, then the first screen, then
    /// Settings from its first row to its last. One walk starts the app twice. A test for each screen started it six times
    /// and answered the questions again each time.
    ///
    /// AUDIT_SCREENS can ask for one half of the walk, `start` or `settings`, so that two machines can share it.
    ///
    /// The log has a line that starts with AUDITED for each screen in each look, and `scripts/run.sh` looks for each of them.
    @MainActor func testEveryScreen() throws {
        let asked = ProcessInfo.processInfo.environment["AUDIT_SCREENS"] ?? ""
        XCTAssertTrue(["", "start", "settings"].contains(asked), "AUDIT_SCREENS is start, settings, or not set, and not \(asked)")
        try eachSize { size, app, run in
            #if MODULE_FIRST_RUN
            if asked == "settings" {
                while try Self.opens(app) == .question {
                    guard try Self.answerAndProceed(in: app) else { throw Missing(what: "an answer it can give to a first-run question") }
                }
            } else {
                try Self.auditQuestions(in: app, size: size, run: run)
            }
            #endif
            XCTAssertEqual(try Self.opens(app), .app, "the first screen appears")
            if asked != "settings" {
                try Self.audit(app, screen: "the first screen", size: size, run: run, types: .all)
                if size == .standard, ProcessInfo.processInfo.environment["AUDIT_MOTION_TOKEN"] != nil {
                    let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.32))
                    let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.67))
                    start.press(forDuration: 0.1, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.7)
                }
            }
            if asked != "start" {
                try Self.openSettings(in: app)
                try Self.auditSettings(in: app, size: size, run: run)
            }
            #if MODULE_FIRST_RUN
            // The next size starts on the first question.
            if asked != "settings", size != Size.allCases.last {
                try asked == "start" ? Self.openSettings(in: app) : Self.reopenSettings(in: app)
                try Self.deleteAnswers(in: app)
            }
            #endif
        }
    }

    #if MODULE_FIRST_RUN
    /// Audits each question, and answers it to reach the next. An app that has its answers asks them again first.
    @MainActor private static func auditQuestions(in app: XCUIApplication, size: Size, run: AuditRun) throws {
        if try opens(app) == .app {
            try openSettings(in: app)
            try expandSheet(in: app)
            try deleteAnswers(in: app)
        }
        var audited = 0
        while try opens(app) == .question, audited < 20 {
            try audit(app, screen: "first-run question \(audited + 1)", size: size, run: run, types: .all)
            audited += 1
            guard try answerAndProceed(in: app) else {
                throw Missing(what: "an answer to question \(audited) that it can give, so it read no screen after it")
            }
        }
        XCTAssertGreaterThan(audited, 0, "the first run showed a question to audit")
        print("QUESTIONS \(audited)")
    }

    /// Deletes the answers in Settings, which is open, and waits for the first question.
    @MainActor private static func deleteAnswers(in app: XCUIApplication) throws {
        try reveal("Delete Answers", in: app)
        app.buttons["Delete Answers"].firstMatch.tap()
        try wait(in: app, for: "the confirmation") { $0.first(labeled: "Delete Your Answers?", .staticText) == nil ? nil : true }
        // The confirmation shows a button of the same name over the one in Settings, and it is the last match.
        let buttons = app.buttons.matching(identifier: "Delete Answers")
        buttons.element(boundBy: buttons.count - 1).tap()
        try wait(in: app, for: "the first question") { $0.proceed == nil ? nil : true }
    }
    #endif

    // MARK: Reaching a screen

    /// What the app shows when it is ready: a first-run question, or its own first screen.
    enum Opening { case question, app }

    /// Waits for either one. Waiting for a question that is not there would cost the whole wait on every launch.
    @MainActor private static func opens(_ app: XCUIApplication) throws -> Opening {
        try wait(in: app, for: "the first screen or a first-run question", seconds: 30) { tree in
            if tree.proceed != nil { return .question }
            return tree.first(labeled: "Start", .button) == nil ? nil : .app
        }
    }

    /// Gives a sample answer to the question on screen and goes on: text typed, or the first choice picked. A date question
    /// already holds the day its picker shows. False when the answer does not let the person go on.
    @MainActor private static func answerAndProceed(in app: XCUIApplication) throws -> Bool {
        let before = try Tree(of: app)
        if before.first(.textField) != nil {
            // Typing fails the test when the field has no keyboard yet. Run 49931960091 stopped here on a slow simulator.
            let field = app.textFields.firstMatch
            let focused = app.textFields.matching(NSPredicate(format: "hasKeyboardFocus == true")).firstMatch
            for _ in 0..<3 where !focused.exists {
                field.tap()
                _ = focused.waitForExistence(timeout: 10)
            }
            field.typeText("Sample")
        } else if before.proceed?.isEnabled == false {
            let choices = app.cells.matching(NSPredicate(format: "traits != 0 AND NOT (label BEGINSWITH 'Next')"))
            if choices.count > 1 { choices.element(boundBy: 1).tap() }
        }
        guard let proceed = try Tree(of: app).proceed, proceed.isEnabled else { return false }
        let title = before.title
        app.buttons[proceed.label].firstMatch.tap()
        try wait(in: app, for: "the screen after this question") { $0.proceed == nil || $0.title != title ? true : nil }
        return true
    }

    @MainActor private static func openSettings(in app: XCUIApplication) throws {
        let menu = app.buttons["Menu"].firstMatch
        if menu.exists {
            menu.tap()
            if (try? wait(in: app, for: "Settings to open directly", seconds: 2) { $0.sheetBar }) != nil { return }
            let footer = try wait(in: app, for: "the Settings row to slide onto the screen") {
                tree
                    -> (settings: CGRect, results: CGRect, screen: CGRect)? in
                guard let settings = tree.first(labeled: "Settings", .button),
                    let results = tree.first(labeled: "Results", .button),
                    tree.frame.contains(settings.frame), settings.frame.width >= 44
                else { return nil }
                return (settings.frame, results.frame, tree.frame)
            }
            XCTAssertGreaterThan(footer.settings.minY, footer.results.maxY, "Settings sits below Results")
            XCTAssertGreaterThan(footer.settings.maxY, footer.screen.maxY - 100, "Settings sits near the bottom edge")
        }
        app.buttons["Settings"].firstMatch.tap()
        _ = try wait(in: app, for: "Settings to open") { $0.sheetBar }
    }

    /// Settings opens at half height, and the audit sees only what is on screen. Dragging the sheet up takes it to full
    /// height. At the largest text size a drag that starts on the bar did not move the sheet on 2026-12-15, and one that
    /// starts at the sheet's handle did. So the drag is tried from the handle, then the bar, then the list, and the log
    /// says which one worked.
    @MainActor private static func expandSheet(in app: XCUIApplication) throws {
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let start = try Tree(of: app)
        guard let bar = start.sheetBar?.frame, let form = start.form?.frame else { throw Missing(what: "the Settings sheet") }
        let top = origin.withOffset(CGVector(dx: bar.midX, dy: start.frame.height * 0.02))
        let grabs = [
            ("the handle", CGVector(dx: bar.midX, dy: bar.minY - 12)), ("the bar", CGVector(dx: bar.midX, dy: bar.midY)),
            ("the list", CGVector(dx: form.midX, dy: form.midY)),
        ]
        for (name, place) in grabs {
            origin.withOffset(place).press(forDuration: 0.1, thenDragTo: top)
            if (try? wait(in: app, for: "the sheet to move", seconds: 2) { ($0.sheetBar?.frame.minY ?? bar.minY) < bar.minY ? true : nil }) != nil {
                print("EXPANDED Settings by dragging from \(name)")
                return
            }
        }
        XCTFail("Settings opens to full height")
    }

    /// Drags Settings up by a little over half a screenful, so the part below shares some of the part above.
    @MainActor private static func scrollSettings(in app: XCUIApplication) throws {
        guard let form = try Tree(of: app).form?.frame else { throw Missing(what: "the list in Settings") }
        let origin = app.coordinate(withNormalizedOffset: .zero)
        func place(_ share: CGFloat) -> XCUICoordinate { origin.withOffset(CGVector(dx: form.midX, dy: form.minY + form.height * share)) }
        // It stops under the finger before the finger lifts, so the list does not glide on.
        place(0.8).press(forDuration: 0.05, thenDragTo: place(0.25), withVelocity: .default, thenHoldForDuration: 0.1)
    }

    /// Takes Settings back to its first row by closing the sheet and opening it again, which starts a new list at its
    /// top. A drag down cannot do it, because a drag down on a list that is already at its top moves the sheet.
    @MainActor private static func reopenSettings(in app: XCUIApplication) throws {
        app.navigationBars.containing(NSPredicate(format: "label IN {'Close', 'Done'}")).firstMatch.buttons.firstMatch.tap()
        _ = try wait(in: app, for: "Settings to close") { $0.sheetBar == nil ? true : nil }
        try openSettings(in: app)
        try expandSheet(in: app)
    }

    /// Scrolls Settings until a button of this name lies on the screen. A list builds its rows as they come into view, so at
    /// the largest text size a row lower down does not exist until then.
    @MainActor private static func reveal(_ label: String, in app: XCUIApplication) throws {
        for _ in 0..<15 {
            let tree = try Tree(of: app)
            if let button = tree.first(labeled: label, .button), button.frame.maxY <= tree.frame.maxY, button.frame.minY >= tree.sheetBar?.frame.maxY ?? 0 {
                return
            }
            try scrollSettings(in: app)
        }
        throw Missing(what: label)
    }

    // MARK: Auditing a screen

    /// Runs `body` once at each text size, on a fresh launch, and leaves the device in the appearance it had. When both are
    /// done, the findings that waited for both sizes are settled.
    @MainActor private func eachSize(_ body: (Size, XCUIApplication, AuditRun) throws -> Void) throws {
        let original = XCUIDevice.shared.appearance
        defer { XCUIDevice.shared.appearance = original }
        // The audit reads every contrast issue under the rule for Increase Contrast on, so it stops if that is not the
        // setting the system reports.
        XCTAssertTrue(Self.increaseContrast, "Increase Contrast is on. `make audit` turns it on in the simulator.")
        let run = AuditRun()
        for size in Size.allCases {
            XCUIDevice.shared.appearance = .light
            Self.shown = .light
            let app = XCUIApplication()
            if size == .largest {
                app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
            }
            if let token = ProcessInfo.processInfo.environment["AUDIT_MOTION_TOKEN"] {
                app.launchArguments.append("-watch-motion-jumps")
                app.launchEnvironment["MOTION_AUDIT_TOKEN"] = token
            }
            app.launch()
            try body(size, app, run)
            app.terminate()
        }
        run.settle()
        print("MEASURED \(run.disproved) findings of this test were disproved by what each element's picture measured")
    }

    /// Audits Settings at full height from the top, then again after each drag of a little over half a screenful, until a
    /// drag moves nothing. Each section is audited, the last one too, and the log names what each part held.
    ///
    /// The audit of the first part changes the text size to test it, and that can leave the list somewhere else. Then
    /// Settings is opened again, and dragged to the next part from its top.
    ///
    /// The bar is translucent and the rows scroll under it, so an element under the bar is drawn through the bar's
    /// material, and its contrast says what the bar does to it. The audit of a part does not record an issue on an
    /// element under the bar, and the audit of the part where the element lies whole does. The test fails if an
    /// element was under the bar and never lay whole below it.
    @MainActor private static func auditSettings(in app: XCUIApplication, size: Size, run: AuditRun) throws {
        try expandSheet(in: app)
        var seen: Set<String> = []
        var whole: Set<String> = []
        var covered: Set<String> = []
        var previous: [String]?
        var displaced = false
        for part in 1...40 {
            if displaced { try reopenSettings(in: app) }
            if part > 1 { try scrollSettings(in: app) }
            let tree = try Tree(of: app)
            guard let bar = tree.bar else { throw Missing(what: "the bar of Settings") }
            let places = tree.places
            // A list at its end does not move. At the largest text size one section footer fills the screen, so the names of
            // the rows can stay the same while the list moves, and their places cannot.
            if places == previous { break }
            let rows = tree.rows
            seen.formUnion(rows)
            whole.formUnion(tree.wholeRows(below: bar))
            print("AUDITING Settings part \(part), \(size.look(dark: false)): \(rows.joined(separator: " | "))")
            covered.formUnion(
                try audit(app, screen: "Settings part \(part)", size: size, run: run, types: part == 1 ? .all : everyPart, bar: bar))
            previous = places
            displaced = try part == 1 && Tree(of: app).places != places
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

    /// Audits the current screen in light for `types`, and in dark for contrast when `types` has it. It starts in the
    /// appearance that the screen before it ended in, because each change takes a second to settle. Returns the labels of the elements whose issues were not recorded because
    /// the bar or the edge of the screen covered them.
    @MainActor @discardableResult
    private static func audit(
        _ app: XCUIApplication, screen: String, size: Size, run: AuditRun, types: XCUIAccessibilityAuditType, bar: Tree.Bar? = nil
    ) throws -> Set<String> {
        var covered: Set<String> = []
        let hasDark = drawsDark && types.contains(.contrast)
        // A part of Settings ends in light, for the parts after it that run in light alone.
        let looks: [XCUIDevice.Appearance] = !hasDark ? [.light] : bar != nil || shown == .dark ? [.dark, .light] : [.light, .dark]
        for look in looks {
            let name = "\(screen), \(size.look(dark: look == .dark)), Increase Contrast on"
            let settled: CGImage? = if shown != look { try show(look, on: name) } else { nil }
            covered.formUnion(
                try audit(app, named: name, screen: screen, size: size, run: run, types: look == .dark ? .contrast : types, bar: bar, image: settled))
        }
        return covered
    }

    /// The appearance the screen was last seen in.
    @MainActor private static var shown = XCUIDevice.Appearance.light

    /// Returns the picture that proves the new appearance has settled, so the audit can measure those same pixels.
    @MainActor private static func show(_ appearance: XCUIDevice.Appearance, on screen: String) throws -> CGImage {
        let started = ContinuousClock.now
        defer { print("WAITED for the appearance on \(screen) in \(elapsed(since: started))") }
        guard let image = XCUIScreen.main.screenshot().image.cgImage, let before = ground(in: image) else {
            throw Missing(what: "the luminance before changing appearance on \(screen)")
        }
        XCUIDevice.shared.appearance = appearance
        // On a busy Mac a simulator took ten seconds to draw one frame.
        let deadline = Date(timeIntervalSinceNow: 30)
        var last: Double?
        while Date.now < deadline {
            if let current = XCUIScreen.main.screenshot().image.cgImage, let now = ground(in: current),
                appearance == .dark ? now < before - 0.1 : now > before + 0.1
            {
                // The change fades in. Two consecutive pictures must have the same ground.
                if now == last {
                    shown = appearance
                    return current
                }
                last = now
            } else {
                last = nil
            }
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
        }
        throw Missing(
            what: "a settled appearance on \(screen) after changing from luminance \(before). "
                + "Restart the simulator and try again. If the app keeps one appearance on purpose, set drawsDark to false")
    }

    /// The luminance that most of the screen has.
    private static func ground(in image: CGImage) -> Double? {
        guard
            let small = CGContext(
                data: nil, width: image.width / 12, height: image.height / 12, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        small.draw(image, in: CGRect(x: 0, y: 0, width: small.width, height: small.height))
        return small.makeImage().flatMap(Picture.init)?.separate()?.mode
    }

    /// Runs `types` on the current screen as it looks now. A filtered issue is not recorded. With a `bar`, an issue on an
    /// element under it, or cut by the bottom of the screen, is not recorded either, and the labels of those elements are
    /// returned: no picture of a cut element can be read, and the part where it lies whole is audited as well. Every other
    /// issue is measured by `AuditRun` and is recorded unless the measurement disproves it.
    @MainActor private static func audit(
        _ app: XCUIApplication, named name: String, screen: String, size: Size, run: AuditRun, types: XCUIAccessibilityAuditType, bar: Tree.Bar?,
        image: CGImage?
    ) throws -> Set<String> {
        let started = ContinuousClock.now
        guard let image = image ?? XCUIScreen.main.screenshot().image.cgImage else { throw Missing(what: "a picture of \(name)") }
        save(image, as: name)
        // The texts as they are drawn now, before the audit changes the text size to test it.
        let snapshot = try app.snapshot()
        let survey = AuditSurvey(of: snapshot, in: image, below: bar?.bottom)
        run.record(survey, largestText: size == .largest)
        if size == .largest {
            // What the audit below does not report: text over text, and text outside the screen or its row.
            for fault in TextLayout.faults(in: TextLayout.texts(in: snapshot), screen: snapshot.frame) {
                XCTFail("\(name): \(fault)")
            }
        }
        let screenEnd = snapshot.frame.maxY
        var covered: Set<String> = []
        defer { print("AUDITED \(name) in \(elapsed(since: started))") }
        func look() throws {
            try app.performAccessibilityAudit(for: types) { issue in
                if isNotAFault(issue) { return true }
                // The command reads the log line by line, so a finding has one line. The first line of what Xcode says about an
                // element has its type, its place, and its label. The rest is how the query found it.
                let detail = issue.detailedDescription.replacingOccurrences(of: "\n", with: " ")
                let found = issue.element?.debugDescription.split(whereSeparator: \.isNewline).first.map(String.init) ?? "none"
                let line = "\(name): \(issue.auditType.rawValue) \(issue.compactDescription) (\(detail)) | element: \(found)"
                if let bar, let element = issue.element, !bar.frames.contains(element.frame) {
                    if element.frame.minY < bar.bottom {
                        print("UNDER THE BAR \(line)")
                        covered.insert(element.label)
                        return true
                    }
                    if element.frame.maxY > screenEnd {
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
        }
        do {
            try look()
        } catch let error as NSError where error.domain == "com.apple.xcode.xctest.accessibilityAudit" && error.code == -56 {
            // "Audit failed to complete in time" says the simulator was slow and nothing about the screen. Run 49898255110
            // met it on a busy Mac. An issue found before that is already recorded. A second one in a row fails the test.
            print("OUT OF TIME on \(name). The audit runs once more.")
            try look()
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
    @MainActor private static func save(_ image: CGImage, as name: String) {
        guard let folder = ProcessInfo.processInfo.environment["AUDIT_PICTURES"] else { return }
        let file = name.replacingOccurrences(of: "[^A-Za-z0-9]+", with: "-", options: .regularExpression)
        let url = URL(filePath: folder, directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try? UIImage(cgImage: image).pngData()?.write(to: url.appending(path: "\(file).png"))
    }

    // MARK: What is on the screen

    struct Missing: Error, CustomStringConvertible {
        let what: String
        var description: String { "The audit did not find \(what)." }
    }

    private static func elapsed(since started: ContinuousClock.Instant) -> String {
        (ContinuousClock.now - started).formatted(.units(allowed: [.seconds], fractionalPart: .show(length: 1)))
    }

    /// Reads the screen again and again until `found` finds what it looks for. XCTest's own wait looks once a second.
    @MainActor @discardableResult
    private static func wait<Found>(
        in app: XCUIApplication, for what: String, seconds: Double = 10, until found: (Tree) -> Found?
    ) throws -> Found {
        let started = ContinuousClock.now
        defer { print("WAITED for \(what) in \(elapsed(since: started))") }
        let deadline = Date(timeIntervalSinceNow: seconds)
        var seen = "It could not be read at all."
        repeat {
            do {
                let tree = try Tree(of: app)
                if let result = found(tree) { return result }
                seen = tree.description
            } catch {
                seen = "\(error)"
            }
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
        } while Date.now < deadline
        throw Missing(what: "\(what) within \(Int(seconds)) seconds. The screen held:\n\(seen)")
    }

    /// Every element of the app, read once. A question asked of `XCUIElement` goes to the app each time, for each element,
    /// and on 2026-12-15 those questions were two thirds of the audit's time.
    @MainActor struct Tree {
        let root: any XCUIElementSnapshot
        private let every: [any XCUIElementSnapshot]

        init(of app: XCUIApplication) throws {
            root = try app.snapshot()
            every = Self.flat(root)
        }

        private static func flat(_ node: any XCUIElementSnapshot) -> [any XCUIElementSnapshot] { [node] + node.children.flatMap(flat) }

        var frame: CGRect { root.frame }

        /// Each element with a name, for a failure to show what was there.
        var description: String {
            every.filter { !$0.label.isEmpty }.map { "  type \($0.elementType.rawValue) '\($0.label)' \($0.frame)" }.joined(separator: "\n")
        }

        func first(labeled label: String, _ type: XCUIElement.ElementType) -> (any XCUIElementSnapshot)? {
            every.first { $0.elementType == type && $0.label == label }
        }
        func first(_ type: XCUIElement.ElementType) -> (any XCUIElementSnapshot)? { every.first { $0.elementType == type } }

        /// The button at the bottom of a first-run question, or nil when no question is on screen.
        var proceed: (any XCUIElementSnapshot)? { first(labeled: "Next", .button) ?? first(labeled: "Done", .button) }
        /// The first text on the screen, which is a question's title.
        var title: String? { first(.staticText)?.label }

        /// The navigation bar of the Settings sheet: the one that holds the standard Close button, or a Done button.
        var sheetBar: (any XCUIElementSnapshot)? {
            every.first { $0.elementType == .navigationBar && Self.flat($0).contains { ["Close", "Done"].contains($0.label) } }
        }

        /// The sheet's navigation bar as the audit finds it: where it ends, and the frames of what it holds.
        struct Bar {
            let bottom: CGFloat
            let frames: [CGRect]
        }
        var bar: Bar? { sheetBar.map { bar in Bar(bottom: bar.frame.maxY, frames: Self.flat(bar).dropFirst().map(\.frame)) } }

        /// The list in the Settings sheet: the list that starts lowest on screen, because the sheet is presented over the
        /// app's own list and starts below the top of the screen. A list builds its rows as they come into view, so no
        /// row can be asked for to find it.
        var form: (any XCUIElementSnapshot)? { every.filter { $0.elementType == .collectionView }.max { $0.frame.minY < $1.frame.minY } }

        private func inForm(_ types: [XCUIElement.ElementType]) -> [any XCUIElementSnapshot] {
            form.map { Self.flat($0).filter { types.contains($0.elementType) } } ?? []
        }

        /// The labels of the rows and section titles on screen in Settings.
        var rows: [String] { inForm([.cell, .staticText]).map(\.label) }
        /// What each element in Settings is called and where it is.
        var places: [String] { inForm([.cell, .staticText, .button, .switch]).map { "\($0.label) \($0.frame)" } }

        /// The labels of the elements in Settings that lie wholly below the bar and wholly on screen. The audit of
        /// that part reads each of them as it is drawn, with nothing over it.
        func wholeRows(below bar: Bar) -> Set<String> {
            Set(inForm([.cell, .staticText, .button, .switch]).filter { $0.frame.minY >= bar.bottom && $0.frame.maxY <= frame.maxY }.map(\.label))
        }
    }
}
#endif
