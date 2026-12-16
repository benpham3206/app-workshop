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
        cutAt: CGFloat? = nil, cutRight: CGFloat? = nil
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
            if let cutRight { context.cgContext.clip(to: CGRect(x: 0, y: 0, width: cutRight, height: height)) }
            text.draw(in: area, withAttributes: attributes)
        }
        return image.cgImage!
    }

    /// Text with colors of its own, on white.
    private func picture(_ drawn: NSAttributedString, width: CGFloat, height: CGFloat, scale: CGFloat = 3) -> CGImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { context in
            white().setFill()
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            drawn.draw(at: CGPoint(x: 8, y: 6))
        }
        return image.cgImage!
    }

    private func contrast(_ image: CGImage) throws -> Measure.ContrastReading {
        let picture = try XCTUnwrap(Picture(image))
        return try XCTUnwrap(Measure.contrast(of: picture), "a reading was made")
    }

    /// The lines of the text in a picture, read as the audit reads them.
    private func textLines(_ image: CGImage) throws -> [Measure.Line] {
        try XCTUnwrap(Measure.textLines(in: image), "Vision read text in the picture")
    }

    private func height(_ image: CGImage) throws -> Int {
        try XCTUnwrap(Measure.tallest(try textLines(image)), "a line was found")
    }

    /// Whether the text of `second` grew as much as the slowest of Apple's styles does, from `first`.
    private func grows(_ first: CGImage, _ second: CGImage, label: String) throws -> Bool {
        Measure.grows(from: try textLines(first), to: try textLines(second), bar: Measure.slowestGrowth(of: label))
    }

    /// Several texts and marks in one picture, each at its own place, size and color. A shape is a filled circle.
    private func composite(
        _ parts: [(text: String, size: CGFloat, ink: UIColor, at: CGPoint)], shapes: [(rect: CGRect, ink: UIColor)] = [],
        width: CGFloat = 320, height: CGFloat = 80
    ) -> CGImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { context in
            white().setFill()
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            for shape in shapes {
                shape.ink.setFill()
                context.cgContext.fillEllipse(in: shape.rect)
            }
            for part in parts {
                part.text.draw(
                    at: part.at, withAttributes: [.font: UIFont.systemFont(ofSize: part.size), .foregroundColor: part.ink])
            }
        }
        return image.cgImage!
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

    /// Black on a ground that runs from white to #C7C7CC has no one luminance that most of the picture shares, so there is no
    /// ground to read the text against. The reading refuses, and the finding it was asked about stays a finding.
    func testAGradientHasNoGroundToReadSoItHasNoReading() throws {
        let gradient = try XCTUnwrap(Picture(picture("Sample text", ink: black(), ground: white(), gradient: gray(0xC7))))
        XCTAssertNil(Measure.contrast(of: gradient))
        XCTAssertNil(Measure.textLines(in: picture("Sample text", ink: black(), ground: white(), gradient: gray(0xC7))))
    }

    /// Faint text on a ground that runs from white to black never passes, whatever it would be taken for.
    func testAGroundThatRunsFromWhiteToBlackNeverPasses() throws {
        let picture = try XCTUnwrap(Picture(self.picture("Sample text", ink: gray(0x80), ground: white(), gradient: black())))
        XCTAssertFalse(Measure.contrast(of: picture)?.passes ?? false)
    }

    /// An element can hold two texts, such as a row with a title and a fainter value. The black one must not stand for the
    /// grey one: #999999 on white is 2.85 to 1.
    func testABlackWordBesideAGreyWordReadsAsTheGreyOne() throws {
        let side = composite([("Title", 17, black(), CGPoint(x: 8, y: 8)), ("Value", 17, gray(0x99), CGPoint(x: 120, y: 8))], height: 40)
        let reading = try contrast(side)
        XCTAssertFalse(reading.passes)
        XCTAssertEqual(reading.ratio, Measure.contrastRatio(0.3185, 1), accuracy: 0.1, "the grey one's ratio")
        let stacked = composite([("Title", 17, black(), CGPoint(x: 8, y: 4)), ("A fainter line", 14, gray(0x99), CGPoint(x: 8, y: 30))], height: 56)
        XCTAssertFalse(try contrast(stacked).passes)
    }

    /// A word can change color partway, as a highlighted first letter does. Its letters stand closer together than words
    /// do, and the darkest of them must not stand for the rest.
    func testABlackFirstLetterDoesNotStandForTheGreyLettersAfterIt() throws {
        for size: CGFloat in [11, 17, 28, 53] {
            for word in ["Total", "Today", "Minimum"] {
                let drawn = NSMutableAttributedString(
                    string: word, attributes: [.font: UIFont.systemFont(ofSize: size), .foregroundColor: gray(0x99)])
                drawn.addAttribute(.foregroundColor, value: black(), range: NSRange(location: 0, length: 1))
                let reading = try contrast(picture(drawn, width: size * 8, height: size * 2))
                XCTAssertFalse(reading.passes, "\(word) at \(size) pt reads \(reading.ratio)")
            }
        }
    }

    /// Letters can touch, as two italic capitals do, and then they are one mark with two inks. #999999 on white is 2.85 to 1.
    func testALetterThatTouchesADarkerOneIsReadWithItsOwnInk() throws {
        for (word, size, scale): (String, CGFloat, CGFloat) in [("TT", 17, 2), ("TT", 17, 3), ("TT", 34, 3), ("TT", 28, 3)] {
            let font = UIFont.italicSystemFont(ofSize: size)
            for (first, rest) in [(black(), gray(0x99)), (gray(0x99), black())] {
                // Kerned until the letters touch at every size.
                let drawn = NSMutableAttributedString(string: word, attributes: [.font: font, .foregroundColor: rest, .kern: -size / 17])
                drawn.addAttribute(.foregroundColor, value: first, range: NSRange(location: 0, length: 1))
                let image = picture(drawn, width: size * 5, height: size * 2, scale: scale)
                let whole = try XCTUnwrap(Picture(image))
                let marks = whole.clusters(of: try XCTUnwrap(whole.separate()).isDeviating, within: 0).filter { $0.count >= 8 }
                XCTAssertLessThan(marks.count, word.count, "two letters of \(word) at \(size) pt touch")
                let reading = try contrast(image)
                XCTAssertFalse(reading.passes, "\(word) at \(size) pt reads \(reading.ratio)")
                XCTAssertEqual(reading.ratio, 2.85, accuracy: 0.15, "\(word) at \(size) pt")
            }
            let single = NSAttributedString(string: word, attributes: [.font: font, .foregroundColor: gray(0x70), .kern: -size / 17])
            XCTAssertTrue(try contrast(picture(single, width: size * 5, height: size * 2, scale: scale)).passes, "\(word) in one ink, 4.95 to 1")
        }
    }

    /// The accent of a thin letter is narrower than a pixel, so it never shows its ink. It is part of the letter under it.
    /// Where it blends so far that nothing tells it from a fainter one, as a dot or a small accent can at two pixels to a
    /// point, it is read as it looks. That is less than it has and never more.
    func testAThinAccentIsReadWithItsLetter() throws {
        let truth = Measure.contrastRatio(0.0844, 1)
        let font = UIFont.systemFont(ofSize: 11, weight: .thin)
        func reading(_ word: String, _ scale: CGFloat) throws -> Measure.ContrastReading {
            let drawn = NSAttributedString(string: word, attributes: [.font: font, .foregroundColor: gray(0x52)])
            return try contrast(picture(drawn, width: 80, height: 24, scale: scale))
        }
        func ratio(_ word: String, _ scale: CGFloat) throws -> Double { try reading(word, scale).ratio }
        for (word, scale) in [("Résumé", 2), ("Résumé", 3), ("résumé", 3)] as [(String, CGFloat)] {
            XCTAssertGreaterThanOrEqual(try ratio(word, scale), Measure.minimumContrast, "\(word) at \(scale)x, and #525252 on white is \(truth)")
        }
        for word in ["Résumé", "résumé", "Möjlig", "Ýmir"] {
            XCTAssertLessThanOrEqual(try ratio(word, 2), truth * 1.01, word)
            XCTAssertLessThanOrEqual(try ratio(word, 3), truth * 1.01, word)
        }
        // An accent that blends to under the minimum is named and never cleared, because nothing in the picture shows that it
        // has the letter's ink, and no mark is named that is not under the minimum.
        for word in ["Résumé", "résumé", "Möjlig", "Ýmir"] {
            for scale in [2, 3] as [CGFloat] {
                for mark in try reading(word, scale).undecided {
                    XCTAssertLessThan(mark.ratio, Measure.minimumContrast, "\(word) at \(scale)x names \(mark.words)")
                }
            }
        }
    }

    /// A picture drawn a pixel at a time at scale 1 with no smoothing, so that every pixel has the ink that was asked for.
    private func pixels(_ parts: [(rect: CGRect, ink: UIColor)], width: Int = 64, height: Int = 64) -> CGImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { context in
            context.cgContext.setShouldAntialias(false)
            white().setFill()
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            for part in parts {
                part.ink.setFill()
                context.fill(part.rect)
            }
        }
        return image.cgImage!
    }

    /// A black stem 4 pixels wide and 20 tall on white, and 3 pixels above it a mark 8 pixels wide and 1 tall. The mark is thin,
    /// so it never shows its ink, and it lies above the stem, so it is read as part of it. A mark of relative luminance 0.20
    /// is 4.2 to 1 on white, under the minimum. Nothing in the picture tells it from the stem's own ink drawn finer than a
    /// pixel, and nothing tells it from a fainter ink of its own. So the reading names it, and does not clear it.
    func testAFaintMarkBesideADarkLetterIsNamedAndNotCleared() throws {
        let stem = (rect: CGRect(x: 30, y: 30, width: 4, height: 20), ink: black())
        func mark(_ ink: UIColor, gap: CGFloat = 3) -> (rect: CGRect, ink: UIColor) {
            (rect: CGRect(x: 28, y: 30 - gap - 1, width: 8, height: 1), ink: ink)
        }
        let faint = try contrast(pixels([stem, mark(gray(123))]))
        XCTAssertTrue(faint.passes, "the stem has 21 to 1")
        XCTAssertEqual(faint.undecided.count, 1, "the mark is named")
        let named = try XCTUnwrap(faint.undecided.first)
        XCTAssertEqual(named.ratio, Measure.contrastRatio(0.198, 1), accuracy: 0.05)
        XCTAssertEqual(named.ratio, 4.23, accuracy: 0.05)
        XCTAssertEqual([named.width, named.height], [8, 1])
        XCTAssertTrue(named.words.contains("8 by 1 pixels at 4.2"), named.words)

        // As far from the ground as the minimum asks, or as dark as the stem: nothing is left to decide.
        for ink in [black(), gray(60), gray(100)] {
            XCTAssertTrue(try contrast(pixels([stem, mark(ink)])).undecided.isEmpty, "a mark of \(ink)")
        }
        // Fainter than a fifth of the stem's difference from the ground is a letter of its own, read and failed.
        let alone = try contrast(pixels([stem, mark(gray(150))]))
        XCTAssertFalse(alone.passes, "relative luminance 0.30 is 3 to 1")
        XCTAssertTrue(alone.undecided.isEmpty, "it was read, so it is not left")
        // A stem that only just passes, and a mark within a twentieth of its ink: the same ink, so decided.
        let near = try contrast(pixels([(rect: stem.rect, ink: gray(0x76)), mark(gray(123))]))
        XCTAssertTrue(near.passes)
        XCTAssertTrue(near.undecided.isEmpty, "\(near.undecided.map(\.words))")
        // And it is named wherever it lies above or below the stem that is near enough to take it for a part.
        for gap in [1, 2, 4, 8] as [CGFloat] {
            XCTAssertEqual(try contrast(pixels([stem, mark(gray(123), gap: gap)])).undecided.count, 1, "\(gap) pixels above")
        }
        XCTAssertTrue(try contrast(pixels([stem, mark(gray(123), gap: 12)])).undecided.isEmpty, "farther than half of the stem is not part of it")
    }

    /// A dot that has an ink of its own is not cleared by the letter under it, and neither is a thin accent that is fainter,
    /// as near to the letter as a dot or an accent lies.
    func testADotOfAnotherInkIsReadOnItsOwn() throws {
        let letter = [(text: "ı", size: CGFloat(28), ink: black(), at: CGPoint(x: 20, y: 10))]
        let top = CGFloat(
            try XCTUnwrap(
                Picture(composite(letter, width: 60, height: 60)).flatMap { whole in
                    whole.separate()?.isDeviating.firstIndex(of: true).map { $0 / whole.width }
                }))
        for gap in [2, 4, 8, 12] as [CGFloat] {
            for (ink, passes) in [(gray(0x99), false), (gray(0x85), false), (gray(0x70), true)] {
                let dot = (rect: CGRect(x: 22, y: (top - gap - 10) / 3, width: 10 / 3, height: 10 / 3), ink: ink)
                let reading = try contrast(composite(letter, shapes: [dot], width: 60, height: 60))
                XCTAssertEqual(reading.passes, passes, "a dot \(gap) pixels above its letter reads \(reading.ratio)")
            }
            let hairline = (rect: CGRect(x: 21, y: (top - gap - 1.5) / 3, width: 5, height: 0.5), ink: gray(0x99))
            XCTAssertFalse(try contrast(composite(letter, shapes: [hairline], width: 60, height: 60)).passes, "a hairline \(gap) pixels above it")
        }
    }

    /// One ink stays one ink, in every weight and in a serif, whose hairlines are thinner than its stems.
    func testOneInkIsNotTakenForTwo() throws {
        for size: CGFloat in [11, 17, 28, 53] {
            for weight: UIFont.Weight in [.regular, .semibold, .black] {
                let plain = UIFont.systemFont(ofSize: size, weight: weight)
                for font in [plain, plain.fontDescriptor.withDesign(.serif).map { UIFont(descriptor: $0, size: size) } ?? plain] {
                    let drawn = NSAttributedString(string: "NAMe fjord", attributes: [.font: font, .foregroundColor: gray(0x6A)])
                    let reading = try contrast(picture(drawn, width: size * 8, height: size * 2))
                    XCTAssertTrue(reading.passes, "\(font.fontName) at \(size) pt reads \(reading.ratio), and #6A6A6A on white is 5.4 to 1")
                }
            }
        }
    }

    func testTwoWordsThatBothPassReadAsTheWorseOfTheTwo() throws {
        let both = composite([("Title", 17, black(), CGPoint(x: 8, y: 8)), ("Value", 17, gray(0x76), CGPoint(x: 120, y: 8))], height: 40)
        let reading = try contrast(both)
        XCTAssertEqual(reading.ratio, 4.54, accuracy: 0.05, "#767676, the fainter of the two")
        XCTAssertTrue(reading.passes)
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

    /// `make readings` measures on a Mac, where the fonts come from the table and not from the system's text sizes. The
    /// pictures of each style, drawn both ways, have the same height within a pixel and a half, so the two bars are one.
    func testAStyleDrawnAtTheSizesOfTheTableIsAsTallAsTheSystemDrawsIt() throws {
        for (name, style, _, _) in Measure.textStyles {
            for traits in [Measure.standardSize, Measure.largestSize] {
                for bold in [false, true] {
                    let own = try XCTUnwrap(Measure.sample("Hxgp Kdy", UIFont.preferredFont(forTextStyle: style, compatibleWith: traits), bold: bold))
                    let table = try XCTUnwrap(Measure.sample("Hxgp Kdy", Measure.fontFromTable(style, in: traits), bold: bold))
                    let heights = (try XCTUnwrap(Measure.tallest(Measure.lines(of: own))), try XCTUnwrap(Measure.tallest(Measure.lines(of: table))))
                    XCTAssertLessThanOrEqual(abs(heights.0 - heights.1), 1, "\(name)\(bold ? ", bold" : "")")
                }
            }
        }
    }

    func testTextGrowsWhenItsLineGrowsAsAppleSizesDo() throws {
        let title34 = picture("Neutral Preview", size: 34, weight: .bold, ink: black(), ground: white(), height: 70)
        let title60 = picture("Neutral Preview", size: 60, weight: .bold, ink: black(), ground: white(), width: 560, height: 100)
        XCTAssertTrue(try grows(title34, title60, label: "Neutral Preview"), "Large Title at Large and at the largest size")
        let body17 = picture("Export Your Data", size: 17, ink: black(), ground: white())
        let body53 = picture("Export Your Data", size: 53, ink: black(), ground: white(), width: 560, height: 90)
        XCTAssertTrue(try grows(body17, body53, label: "Export Your Data"), "Body")
    }

    func testTextThatKeepsItsSizeDoesNotGrow() throws {
        let first = picture("Export Your Data", size: 17, ink: black(), ground: white())
        let second = picture("Export Your Data", size: 17, ink: black(), ground: white(), height: 90)
        XCTAssertFalse(try grows(first, second, label: "Export Your Data"))
    }

    /// Text that grows, but stops at the largest of the ordinary sizes (Body goes from 17 points to 23), is under the bar.
    func testTextCappedBelowTheAccessibilitySizesDoesNotGrowEnough() throws {
        let first = picture("Export Your Data", size: 17, ink: black(), ground: white())
        let capped = picture("Export Your Data", size: 23, ink: black(), ground: white(), height: 60)
        XCTAssertFalse(try grows(first, capped, label: "Export Your Data"))
    }

    func testAWrappedTextIsReadByItsTallestLine() throws {
        let one = picture("Export Your Data", size: 13, ink: black(), ground: white())
        let wrapped = picture("Export Your Data", size: 44, ink: black(), ground: white(), width: 220, height: 160, wrap: true)
        XCTAssertTrue(try grows(one, wrapped, label: "Export Your Data"))
    }

    /// An element can hold two texts, as a row with a title and a smaller line under it does. The title that grows must
    /// not stand for the line that keeps its size.
    func testATitleThatGrowsDoesNotStandForALineUnderItThatKeepsItsSize() throws {
        let label = "Export Your Data, Last export Sep 15"
        let default28 = composite([("Export Your Data", 28, black(), CGPoint(x: 8, y: 4)), ("Last export Sep 15", 14, black(), CGPoint(x: 8, y: 44))])
        let largest = composite(
            [("Export Your Data", 56, black(), CGPoint(x: 8, y: 4)), ("Last export Sep 15", 14, black(), CGPoint(x: 8, y: 80))],
            width: 560, height: 120)
        XCTAssertFalse(try grows(default28, largest, label: label), "the first line grew twice, and the second did not")
        let same = composite([("Export Your Data", 17, black(), CGPoint(x: 8, y: 4)), ("Last export Sep 15", 17, black(), CGPoint(x: 8, y: 30))])
        let one = composite(
            [("Export Your Data", 53, black(), CGPoint(x: 8, y: 4)), ("Last export Sep 15", 17, black(), CGPoint(x: 8, y: 70))],
            width: 560, height: 110)
        XCTAssertFalse(try grows(same, one, label: label), "two texts of one size at the default, and one of them grew")
        let both = composite(
            [("Export Your Data", 53, black(), CGPoint(x: 8, y: 4)), ("Last export Sep 15", 53, black(), CGPoint(x: 8, y: 70))],
            width: 560, height: 140)
        XCTAssertTrue(try grows(same, both, label: label), "two texts that both grew are two texts that grew")
    }

    /// The lines of one text that wraps are one text, though one line has descenders, one has capitals only, and one has
    /// the shortest letters only.
    func testTheLinesOfOneTextThatWrapsAreOneText() throws {
        let sentence = picture(
            "Dew is the character on the empty screens.", size: 53, ink: gray(0x60), ground: white(), width: 560, height: 360,
            wrap: true)
        let sentenceLines = try textLines(sentence)
        XCTAssertTrue(Measure.isOneText(sentenceLines), "\(sentenceLines)")
        let date = picture("Sep 15, 2026", size: 53, ink: black(), ground: white(), width: 300, height: 190, wrap: true)
        let dateLines = try textLines(date)
        XCTAssertTrue(Measure.isOneText(dateLines), "\(dateLines)")
        let short = picture("Show it on a", size: 53, ink: black(), ground: white(), width: 280, height: 260, wrap: true)
        let shortLines = try textLines(short)
        XCTAssertTrue(Measure.isOneText(shortLines), "\(shortLines)")
    }

    /// An icon beside the words, one that grows with the text size while the words keep theirs, must not stand for them.
    func testAnIconThatGrowsBesideWordsThatKeepTheirSizeDoesNotStandForThem() throws {
        let label = "Export Your Data"
        let first = composite(
            [(label, 17, black(), CGPoint(x: 40, y: 12))], shapes: [(CGRect(x: 8, y: 8, width: 24, height: 24), black())])
        let second = composite(
            [(label, 17, black(), CGPoint(x: 90, y: 12))], shapes: [(CGRect(x: 8, y: 4, width: 72, height: 72), black())])
        XCTAssertFalse(try grows(first, second, label: label))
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

    /// A text cut through its lower part by a frame that is too short. Vision must not read the whole of a line that the
    /// frame took the bottom of, and must not read the last letter that the frame took the right half of.
    func testALineWhoseBottomIsCutOffIsNotShownWhole() throws {
        let label = "Planted long label that does not fit in the height it is given"
        let whole = picture(label, size: 28, ink: black(), ground: white(), width: 900, height: 50)
        let rows = try XCTUnwrap(Measure.lines(of: try XCTUnwrap(Picture(whole))).first)
        let top = try XCTUnwrap(inkTop(of: whole))
        XCTAssertTrue(Measure.showsWhole(label, in: try lines(whole)), "the uncut line is read whole")
        for share in [0.2, 0.35, 0.5] {
            let cutAt = (CGFloat(top) + CGFloat(rows.height) * (1 - share)) / 3
            let cut = picture(label, size: 28, ink: black(), ground: white(), width: 900, height: 50, cutAt: cutAt)
            XCTAssertFalse(Measure.showsWhole(label, in: try lines(cut)), "the bottom \(Int(share * 100)) percent of the line is cut off")
        }
    }

    func testALineWhoseLastLetterIsCutThroughIsNotShownWhole() throws {
        let label = "Planted long label that does not fit in the height it is given"
        let width = (label as NSString).size(withAttributes: [.font: UIFont.systemFont(ofSize: 28)]).width
        let last = (String(label.last!) as NSString).size(withAttributes: [.font: UIFont.systemFont(ofSize: 28)]).width
        let cut = picture(label, size: 28, ink: black(), ground: white(), width: 900, height: 50, cutRight: 8 + width - last / 2)
        XCTAssertFalse(Measure.showsWhole(label, in: try lines(cut)), "half of the last letter is cut off")
    }

    private func inkTop(of image: CGImage) -> Int? {
        guard let picture = Picture(image), let found = picture.separate() else { return nil }
        return (0..<picture.height).first { row in
            (0..<picture.width).contains { found.isDeviating[row * picture.width + $0] }
        }
    }

    /// The second line of a label with an icon starts to the left of the frame the system reports for it, so the frame cuts
    /// its first letter. On 2026-12-15 the audit read "Your Data" as "rour Data" there and called it a fault.
    func testALetterThatTheFrameCutsIsReadWholeAndTheTextBesideItIsNot() throws {
        let text = ("Your Data", CGFloat(53), black(), CGPoint(x: 70, y: 8))
        func columns(_ image: CGImage) throws -> ClosedRange<Int> {
            let picture = try XCTUnwrap(Picture(image))
            let deviating = try XCTUnwrap(picture.separate()).isDeviating
            let marked = deviating.indices.filter { deviating[$0] }.map { $0 % picture.width }
            return try XCTUnwrap(marked.min())...XCTUnwrap(marked.max())
        }
        // The text beside it ends four pixels before the Y, and the frame starts in the middle of the Y.
        let atTheEdge = composite([("Hi", 53, black(), CGPoint(x: 0, y: 8))], width: 350, height: 80)
        let gap = try columns(composite([text], width: 350, height: 80)).lowerBound - columns(atTheEdge).upperBound
        let beside = ("Hi", CGFloat(53), black(), CGPoint(x: CGFloat(gap - 4) / 3, y: 8))
        let frame = CGRect(x: 70 * 3 + 50, y: 0, width: 260 * 3, height: 80 * 3)
        func ink(_ image: CGImage) throws -> (count: Int, isCut: Bool) {
            let picture = try XCTUnwrap(Picture(image))
            let deviating = try XCTUnwrap(picture.separate()).isDeviating
            return (deviating.count { $0 }, picture.clusters(of: deviating, within: 0).contains(where: picture.touchesEdge))
        }
        let whole = try ink(composite([text], width: 350, height: 80))
        let both = composite([text, beside], width: 350, height: 80)
        let cut = try ink(try XCTUnwrap(Picture.crop(both, to: frame)))
        XCTAssertTrue(cut.isCut && cut.count < whole.count, "the frame does cut the Y")
        let completed = try XCTUnwrap(Picture.crop(both, completing: frame))
        XCTAssertFalse(try ink(completed).isCut)
        XCTAssertEqual(try ink(completed).count, whole.count, "all the ink of this text, and none of the text beside it")
        XCTAssertTrue(Measure.showsWhole("Your Data", in: try lines(completed)))
    }

    /// Completing a letter adds nothing to a text that is cut on the screen, because the rest of it is not there.
    func testATextThatTheScreenCutsStaysCut() throws {
        let label = "Planted long label that does not fit in the height it is given"
        let width = (label as NSString).size(withAttributes: [.font: UIFont.systemFont(ofSize: 28)]).width
        let image = picture(label, size: 28, ink: black(), ground: white(), width: 900, height: 50, cutRight: 8 + width * 0.8)
        let frame = CGRect(x: 8 * 3, y: 0, width: width * 0.8 * 3, height: 50 * 3)
        XCTAssertFalse(Measure.showsWhole(label, in: try lines(try XCTUnwrap(Picture.crop(image, completing: frame)))))
    }

    /// A picture of one word holds slices of the lines above and below it. A slice has less ink than its letter, and only
    /// the word itself says what its contrast is.
    func testASliceOfTheNextLineIsNotReadAsTheWord() throws {
        let stacked = composite([("backups", 13, black(), CGPoint(x: 8, y: 8)), ("You choose", 13, black(), CGPoint(x: 8, y: 24))], width: 120, height: 48)
        var lowest = (plain: Double.infinity, trimmed: Double.infinity)
        for bottom in 76...96 {
            let word = try XCTUnwrap(Picture(try XCTUnwrap(Picture.crop(stacked, to: CGRect(x: 12, y: 12, width: 300, height: bottom - 12)))))
            lowest.plain = min(lowest.plain, Measure.contrast(of: word)?.ratio ?? .infinity)
            lowest.trimmed = min(lowest.trimmed, try XCTUnwrap(Measure.contrast(of: word, trimmingEdges: true)).ratio)
        }
        XCTAssertLessThan(lowest.plain, 20, "a slice does read as fainter")
        XCTAssertEqual(lowest.trimmed, 21, accuracy: 0.1)
        let faint = composite([("Faint", 17, gray(0x95), CGPoint(x: 20, y: 8))], width: 120, height: 40)
        XCTAssertFalse(try XCTUnwrap(Measure.contrast(of: try XCTUnwrap(Picture(faint)), trimmingEdges: true)).passes, "a faint word still fails")
    }

    /// A sign can be all that a label says, or the part that changes what it says.
    func testASignThatWasNotReadLeavesTheLabelUnread() throws {
        for (label, read) in [("50%", "50"), ("C++", "C"), ("$20", "20"), ("#1", "1"), ("3 + 4", "3 4")] {
            XCTAssertFalse(Measure.showsWhole(label, in: [read]), "\(label) read as \(read)")
            XCTAssertFalse(Measure.covers(label, by: [[read]]), "\(label) read as \(read)")
            XCTAssertTrue(Measure.showsWhole(label, in: [label]), label)
            XCTAssertTrue(Measure.covers(label, by: [[label]]), label)
        }
        for label in ["$", "+", "—", ""] {
            XCTAssertFalse(Measure.showsWhole(label, in: []), "nothing was read for '\(label)'")
            XCTAssertFalse(Measure.covers(label, by: []), "nothing was read for '\(label)'")
        }
        // Marks that only punctuate are read unevenly, and the words say the same without them.
        XCTAssertTrue(Measure.showsWhole("Saved, and up to date.", in: ["Saved and up to date"]))
        XCTAssertTrue(Measure.showsWhole("50% off", in: try lines(picture("50% off", size: 28, ink: black(), ground: white()))))
    }

    /// A sign or a point inside a number is part of the number. Without it the label says something else.
    func testAMarkThatChangesANumberIsPartOfIt() throws {
        let changed = [
            ("-10", "10"), ("10°", "10"), ("3.5", "35"), ("3,5", "35"), ("1,000", "1000"), ("9:41", "941"), ("1/2", "12"), ("3–5", "35"), ("-$5", "$5"),
            (".5", "5"), ("±2", "2"), ("-0.5°", "0.5°"), ("2026-12-15", "20261215"), ("It is -10 outside", "It is 10 outside"),
        ]
        for (label, read) in changed {
            for (one, other) in [(label, read), (read, label)] {
                XCTAssertFalse(Measure.showsWhole(one, in: [other]), "\(one) read as \(other)")
                XCTAssertFalse(Measure.covers(one, by: [[other]]), "\(one) read as \(other)")
            }
            XCTAssertTrue(Measure.showsWhole(label, in: [label]), label)
            XCTAssertTrue(Measure.covers(label, by: [[label]]), label)
        }
        // The same number in other signs, and marks beside a number that are not part of it.
        let same = [
            ("-10", "–10"), ("3–5", "3-5"), ("Version 1.0.", "Version 1.0"), ("10, 20", "10 20"), ("(5)", "5"), ("At 9:41.", "At 9:41"),
        ]
        for (label, read) in same { XCTAssertTrue(Measure.showsWhole(label, in: [read]), "\(label) read as \(read)") }
        for number in ["-10", "10°", "3.5", "1,000", "9:41"] {
            let image = picture("Now \(number) here", size: 28, ink: black(), ground: white())
            let read = try lines(image)
            XCTAssertTrue(Measure.showsWhole("Now \(number) here", in: read), "Vision read \(read)")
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
