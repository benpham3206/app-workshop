#if os(iOS)
import UIKit
import XCTest

/// The audit's readings of contrast, text growth, and clipping, tried on pictures whose answer is known, so a finding is
/// never settled by an instrument that was not. `make audit` runs these before it reads the app. Each one draws its
/// own pictures, so no app starts.
nonisolated final class AuditMeasurementTests: XCTestCase {
    private func black() -> UIColor { UIColor(red: 0, green: 0, blue: 0, alpha: 1) }
    private func white() -> UIColor { UIColor(red: 1, green: 1, blue: 1, alpha: 1) }
    private func gray(_ value: Int) -> UIColor {
        UIColor(red: CGFloat(value) / 255, green: CGFloat(value) / 255, blue: CGFloat(value) / 255, alpha: 1)
    }

    /// Text drawn at the scale of an iPhone's screen. `gradient` runs from the top to the bottom of the picture.
    private func picture(
        _ text: String, size: CGFloat = 17, weight: UIFont.Weight = .regular, ink: UIColor, ground: UIColor,
        gradient: UIColor? = nil, width: CGFloat = 320, height: CGFloat = 44, wrap: Bool = false, truncate: Bool = false,
        cutAt: CGFloat? = nil
    ) -> CGImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { context in
            let bounds = CGRect(x: 0, y: 0, width: width, height: height)
            if let gradient, let colors = [ground.cgColor, gradient.cgColor] as CFArray?,
                let ramp = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors, locations: [0, 1])
            {
                context.cgContext.drawLinearGradient(
                    ramp, start: .zero, end: CGPoint(x: 0, y: height), options: [])
            } else {
                ground.setFill()
                context.fill(bounds)
            }
            let style = NSMutableParagraphStyle()
            style.lineBreakMode = truncate ? .byTruncatingTail : .byWordWrapping
            let attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: size, weight: weight), .foregroundColor: ink, .paragraphStyle: style,
            ]
            var area = bounds.insetBy(dx: 8, dy: 6)
            if !wrap { area.size.height = size * 1.4 }
            if let cutAt { context.cgContext.clip(to: CGRect(x: 0, y: 0, width: width, height: cutAt)) }
            text.draw(in: area, withAttributes: attributes)
        }
        return image.cgImage!
    }

    private func contrast(_ image: CGImage) throws -> Measure.ContrastReading {
        let picture = try XCTUnwrap(Picture(image))
        return try XCTUnwrap(Measure.contrast(of: picture), "a reading was made")
    }

    private func height(_ image: CGImage) throws -> Int {
        try XCTUnwrap(Measure.lineHeight(of: try XCTUnwrap(Picture(image))), "a line was found")
    }

    // MARK: Contrast

    func testBlackOnWhiteReadsTwentyOneToOne() throws {
        let reading = try contrast(picture("Sample text", ink: black(), ground: white()))
        XCTAssertEqual(reading.ratio, 21, accuracy: 0.1, "the largest ratio there is")
        XCTAssertTrue(reading.passes)
    }

    /// The two grays that WebAIM's checker gives: 4.54:1 on white for #767676, the lightest gray that passes, and
    /// 4.48:1 for #777777, which does not.
    func testTheLightestGrayThatPassesPassesAndTheNextOneFails() throws {
        let passing = try contrast(picture("Sample text", ink: gray(0x76), ground: white()))
        XCTAssertEqual(passing.ratio, 4.54, accuracy: 0.03)
        XCTAssertTrue(passing.passes)
        let failing = try contrast(picture("Sample text", ink: gray(0x77), ground: white()))
        XCTAssertEqual(failing.ratio, 4.48, accuracy: 0.03)
        XCTAssertFalse(failing.passes)
    }

    func testThreeToOneFailsAndATextWithNoInkAtAllReadsOneToOne() throws {
        // Relative luminance 0.30 on white is (1 + 0.05) / (0.30 + 0.05) = 3.0:1. Its sRGB value is 0x95.
        let three = try contrast(picture("Sample text", ink: gray(0x95), ground: white()))
        XCTAssertEqual(three.ratio, 3, accuracy: 0.05)
        XCTAssertFalse(three.passes)
        let none = try contrast(picture("", ink: black(), ground: white()))
        XCTAssertEqual(none.ratio, 1)
        XCTAssertFalse(none.passes, "text that cannot be seen fails")
    }

    /// Light text on a dark ground, as in a dark appearance. White on #1C1C1E, a ground Apple's dark appearance
    /// uses, is 17.0:1 by the formula.
    func testLightOnDarkIsReadTheSameAsDarkOnLight() throws {
        let dark = UIColor(red: 0x1C / 255.0, green: 0x1C / 255.0, blue: 0x1E / 255.0, alpha: 1)
        let reading = try contrast(picture("Sample text", ink: white(), ground: dark))
        let expected = Measure.contrastRatio(1, 0.0116)
        XCTAssertEqual(reading.ratio, expected, accuracy: expected * 0.03)
        let fainter = try contrast(picture("Sample text", ink: gray(0x6E), ground: dark))
        XCTAssertLessThan(fainter.ratio, reading.ratio)
        XCTAssertGreaterThan(fainter.ratio, 3)
    }

    /// Black on a ground that runs from white to #C7C7CC. The reading is the ground beside the text, at its worst place,
    /// so it is below the ratio for the lightest ground and not below the one for the darkest end of the picture, which
    /// the text does not reach.
    func testAGradientIsReadWhereTheTextIs() throws {
        let end = gray(0xC7)
        let reading = try contrast(picture("Sample text", ink: black(), ground: white(), gradient: end))
        let lightEnd = Measure.contrastRatio(0, 1)
        let darkEnd = Measure.contrastRatio(0, 0.571)
        XCTAssertLessThan(reading.ratio, lightEnd - 1)
        XCTAssertGreaterThanOrEqual(reading.ratio, darkEnd, "ground \(reading.ground), ink \(reading.ink)")
        XCTAssertGreaterThan(reading.spread, 0.05, "the reading says its ground is not flat")
    }

    /// A gradient behind faint text does not pass, whatever the reading takes for ink: a ground that runs from white
    /// to black has next to every one of its pixels a pixel of nearly the same luminance.
    func testAGroundThatRunsFromWhiteToBlackNeverPasses() throws {
        let picture = try XCTUnwrap(Picture(self.picture("Sample text", ink: gray(0x80), ground: white(), gradient: black())))
        XCTAssertFalse(Measure.contrast(of: picture)?.passes ?? false)
    }

    /// Text thinner than a pixel never reaches its ink's colour, so its reading is less than its true ratio and never
    /// more. A finding on it that the reading cannot clear stays a finding.
    func testThinTextIsNeverReadAsMoreContrastThanItHas() throws {
        let truth = Measure.contrastRatio(0.18, 1)
        let reading = try contrast(picture("Sample text", size: 11, weight: .ultraLight, ink: gray(0x76), ground: white()))
        XCTAssertLessThanOrEqual(reading.ratio, Measure.contrastRatio(0.181, 1) * 1.02, "not more than the truth (\(truth))")
        XCTAssertGreaterThan(reading.ratio, 1)
    }

    // MARK: Growth

    /// The sizes on Apple's page are the sizes the system gives each style at Large and at the largest accessibility size.
    func testTheTableOfSizesIsTheSystemsOwn() {
        for entry in Measure.textStyles {
            let standard = UIFont.preferredFont(forTextStyle: entry.style, compatibleWith: Measure.standardSize).pointSize
            let largest = UIFont.preferredFont(forTextStyle: entry.style, compatibleWith: Measure.largestSize).pointSize
            XCTAssertEqual(standard, entry.standard, accuracy: 0.5, "\(entry.name) at Large")
            XCTAssertEqual(largest, entry.largest, accuracy: 0.5, "\(entry.name) at the largest accessibility size")
        }
    }

    /// What the check lets through is the growth of the slowest text style Apple has, read as an element is.
    func testTheBarForGrowthIsTheSlowestOfAppleStylesReadAsAnElementIs() {
        for label in ["Neutral Preview", "Export Your Data", "Hxgp Kdy"] {
            let bar = Measure.slowestGrowth(of: label)
            XCTAssertGreaterThan(bar, 1.6, label)
            XCTAssertLessThan(bar, 1.85, "\(label): Large Title, 34 points to 60, is the slowest")
        }
    }

    func testTextGrowsWhenItsLineGrowsAsAppleSizesDo() throws {
        let title34 = try height(picture("Neutral Preview", size: 34, weight: .bold, ink: black(), ground: white(), height: 70))
        let title60 = try height(picture("Neutral Preview", size: 60, weight: .bold, ink: black(), ground: white(), width: 560, height: 100))
        XCTAssertTrue(
            Measure.grows(from: title34, to: title60, label: "Neutral Preview"),
            "Large Title at Large and at the largest accessibility size: \(title34) px to \(title60) px")
        let body17 = try height(picture("Export Your Data", size: 17, ink: black(), ground: white()))
        let body53 = try height(picture("Export Your Data", size: 53, ink: black(), ground: white(), width: 560, height: 90))
        XCTAssertTrue(Measure.grows(from: body17, to: body53, label: "Export Your Data"), "Body")
    }

    func testTextThatKeepsItsSizeDoesNotGrow() throws {
        let first = try height(picture("Export Your Data", size: 17, ink: black(), ground: white()))
        let second = try height(picture("Export Your Data", size: 17, ink: black(), ground: white(), height: 90))
        XCTAssertFalse(Measure.grows(from: first, to: second, label: "Export Your Data"))
    }

    /// Text that grows, but stops at the largest of the ordinary sizes (Body goes from 17 points to 23), is under the bar.
    func testTextCappedBelowTheAccessibilitySizesDoesNotGrowEnough() throws {
        let first = try height(picture("Export Your Data", size: 17, ink: black(), ground: white()))
        let capped = try height(picture("Export Your Data", size: 23, ink: black(), ground: white(), height: 60))
        XCTAssertFalse(Measure.grows(from: first, to: capped, label: "Export Your Data"))
    }

    func testAWrappedTextIsReadByItsTallestLine() throws {
        let one = try height(picture("Export Your Data", size: 13, ink: black(), ground: white()))
        let wrapped = try height(
            picture("Export Your Data", size: 44, ink: black(), ground: white(), width: 220, height: 160, wrap: true))
        XCTAssertTrue(Measure.grows(from: one, to: wrapped, label: "Export Your Data"))
    }

    // MARK: Clipping

    private func lines(_ image: CGImage) throws -> [String] {
        try XCTUnwrap(Measure.recognizedLines(in: image), "Vision read the picture")
    }

    func testAWholeLabelIsShownWholeOnOneLineAndWrapped() throws {
        let label = "Planted long label that does not fit"
        XCTAssertTrue(Measure.showsWhole(label, in: try lines(picture(label, size: 17, ink: black(), ground: white(), width: 360))))
        let wrapped = picture(label, size: 28, ink: black(), ground: white(), width: 220, height: 160, wrap: true)
        XCTAssertTrue(Measure.showsWhole(label, in: try lines(wrapped)))
    }

    func testALabelCutOffByAnEllipsisIsNotShownWhole() throws {
        let label = "Planted long label that does not fit in its height"
        let cut = picture(label, size: 28, ink: black(), ground: white(), width: 260, height: 50, truncate: true)
        XCTAssertFalse(Measure.showsWhole(label, in: try lines(cut)))
    }

    func testALabelWhoseLastLineIsCutOffByItsHeightIsNotShownWhole() throws {
        let label = "Planted long label that does not fit in its height"
        let cut = picture(label, size: 28, ink: black(), ground: white(), width: 220, height: 160, wrap: true, cutAt: 70)
        XCTAssertFalse(Measure.showsWhole(label, in: try lines(cut)))
    }

    func testALongTextIsReadWholeWhenEachOfItsWordsIsReadOnSomeScreen() {
        let label = "Turning this on adds the title and date of each result to the index, so you can find it"
        let screens = [
            ["Turning this on adds the", "title and date of each"], ["date of each result to the", "index, so you can"],
            ["so you can find it"],
        ]
        XCTAssertTrue(Measure.covers(label, by: screens))
        XCTAssertFalse(Measure.covers(label, by: Array(screens.dropLast())), "its last words were never shown")
        XCTAssertFalse(Measure.covers(label, by: [screens[0], screens[2]]), "its middle was never shown")
    }

    func testAWordThatNoScreenShowedIsNotMadeUpByAnEqualWordElsewhere() {
        // "to be or not to be": the last "be" is not read in any screen, and "be" is read on the first one.
        let label = "to be or not to be"
        XCTAssertFalse(Measure.covers(label, by: [["to be or"], ["not to"]]))
        XCTAssertTrue(Measure.covers(label, by: [["to be or"], ["not to be"]]))
        XCTAssertFalse(Measure.covers(label, by: [["to be or not to be…"]]), "an ellipsis the label does not have")
    }

    /// The picture of an element is cut at its frame, so its first letter can touch the edge.
    func testALabelCutExactlyAtItsFrameIsStillReadWhole() throws {
        for size: CGFloat in [17, 28, 44, 53] {
            let drawn = NSAttributedString(
                string: "Export Your Data",
                attributes: [.font: UIFont.systemFont(ofSize: size), .foregroundColor: black()])
            let format = UIGraphicsImageRendererFormat()
            format.scale = 3
            format.opaque = true
            let image = UIGraphicsImageRenderer(size: drawn.size(), format: format).image { context in
                white().setFill()
                context.fill(CGRect(origin: .zero, size: drawn.size()))
                drawn.draw(at: .zero)
            }
            XCTAssertTrue(Measure.showsWhole("Export Your Data", in: try lines(try XCTUnwrap(image.cgImage))), "\(size) pt")
        }
    }

    func testAWordThatTheLabelHasTwiceMustBeReadTwice() {
        XCTAssertFalse(Measure.showsWhole("to be to", in: ["to be"]))
        XCTAssertTrue(Measure.showsWhole("to be to", in: ["to be", "to"]))
        XCTAssertTrue(Measure.showsWhole("What brings you here?", in: ["What brings", "you here?"]))
        XCTAssertFalse(Measure.showsWhole("What brings you here?", in: ["What brings", "you h…"]))
    }
}
#endif
