#if os(iOS)
import CoreGraphics
import Foundation
import Synchronization
import UIKit
import Vision

/// What a finding of Apple's accessibility audit is measured with. The audit says that text "may be clipped",
/// "will not grow", or "failed contrast", and it can say so of text that does none of the three. Each reading here is
/// taken from the element's own picture and gives a number, so a finding ends by what is on the screen and not by
/// anyone's say-so. `AuditMeasurementTests` runs each one on pictures whose answer is known, before the audit
/// trusts it.
nonisolated enum Measure {
    /// WCAG 2.2, success criterion 1.4.3 (https://www.w3.org/TR/WCAG22/#contrast-minimum, read 2026-12-15): "The
    /// visual presentation of text and images of text has a contrast ratio of at least 4.5:1", except large text,
    /// which needs 3:1. The audit asks for the first for every text, because it cannot tell which text is large.
    static let minimumContrast = 4.5

    /// WCAG 2.2's contrast ratio, (L1 + 0.05) / (L2 + 0.05) for the lighter and the darker relative luminance
    /// (https://www.w3.org/TR/WCAG22/#dfn-contrast-ratio, read 2026-12-15).
    static func contrastRatio(_ first: Double, _ second: Double) -> Double {
        (max(first, second) + 0.05) / (min(first, second) + 0.05)
    }

    /// Apple's Dynamic Type sizes for iOS and iPadOS, in points, at Large (the default) and at the largest
    /// accessibility size, which `UICTContentSizeCategoryAccessibilityXXXL` sets: the "iOS, iPadOS Dynamic Type
    /// sizes" and "iOS, iPadOS larger accessibility type sizes" tables on the Typography page of the Human Interface
    /// Guidelines, read 2026-12-15 (https://developer.apple.com/design/human-interface-guidelines/typography).
    /// `AuditMeasurementTests` checks them against the sizes the system itself gives each style.
    static let textStyles: [(name: String, style: UIFont.TextStyle, standard: Double, largest: Double)] = [
        ("Large Title", .largeTitle, 34, 60), ("Title 1", .title1, 28, 58), ("Title 2", .title2, 22, 56),
        ("Title 3", .title3, 20, 55), ("Headline", .headline, 17, 53), ("Body", .body, 17, 53),
        ("Callout", .callout, 16, 51), ("Subhead", .subheadline, 15, 49), ("Footnote", .footnote, 13, 44),
        ("Caption 1", .caption1, 12, 43), ("Caption 2", .caption2, 11, 40),
    ]

    static let standardSize = UITraitCollection(preferredContentSizeCategory: .large)
    static let largestSize = UITraitCollection(preferredContentSizeCategory: .accessibilityExtraExtraExtraLarge)

    /// How much a text must grow between the default size and the largest. The page gives a size per text style, and a
    /// finding does not say which style an element uses, so the bar is the slowest growth any of Apple's own styles has
    /// for these words. Each style is drawn by the system at both sizes with the element's own label, and its tallest
    /// line is measured by `lines`, so the pixels the system rounds to, and the letters the label has, are in the
    /// bar. Each style is drawn in its regular weight and in bold, because the page gives an emphasized weight for each
    /// and the heavier letters grow a little more slowly in height. The slowest is Large Title, 34 points to 60, which
    /// comes to about 1.7. A text that grows less than that grows less than every style the system has.
    static func slowestGrowth(of label: String) -> Double {
        if let known = knownGrowth.withLock({ $0[label] }) { return known }
        var slowest = Double.infinity
        for entry in textStyles {
            for bold in [false, true] {
                guard let small = tallestLine(of: sample(label, entry.style, bold: bold, in: standardSize)),
                    let large = tallestLine(of: sample(label, entry.style, bold: bold, in: largestSize))
                else { continue }
                slowest = min(slowest, Double(large) / Double(small))
            }
        }
        let found = slowest.isFinite ? slowest : 1
        knownGrowth.withLock { $0[label] = found }
        return found
    }

    /// The bar for each label asked about so far. Each takes 44 drawings, and the same words are asked about often.
    private static let knownGrowth = Mutex<[String: Double]>([:])

    private static func tallestLine(of picture: Picture?) -> Int? {
        picture.flatMap { tallest(lines(of: $0)) }
    }

    /// The picture of `text` on one line, drawn in the system's font for `style` at the size category of `traits`.
    static func sample(
        _ text: String, _ style: UIFont.TextStyle, bold: Bool, in traits: UITraitCollection
    ) -> Picture? {
        #if targetEnvironment(macCatalyst)
        return sample(text, fontFromTable(style, in: traits), bold: bold)
        #else
        return sample(text, UIFont.preferredFont(forTextStyle: style, compatibleWith: traits), bold: bold)
        #endif
    }

    /// The font of `style` at the size the table gives. A Mac draws every Dynamic Type size at one size, so there this
    /// stands for the system's own, and `AuditMeasurementTests` compares the two on an iPhone.
    static func fontFromTable(_ style: UIFont.TextStyle, in traits: UITraitCollection) -> UIFont {
        let sizes = textStyles.first { $0.style == style }
        let isLargest = traits.preferredContentSizeCategory == largestSize.preferredContentSizeCategory
        return UIFont.systemFont(ofSize: (isLargest ? sizes?.largest : sizes?.standard) ?? 17, weight: style == .headline ? .semibold : .regular)
    }

    static func sample(_ text: String, _ plain: UIFont, bold: Bool) -> Picture? {
        var font = plain
        if bold, let heavier = font.fontDescriptor.withSymbolicTraits(.traitBold) {
            font = UIFont(descriptor: heavier, size: font.pointSize)
        }
        let drawn = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: UIColor.black])
        let size = drawn.size()
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: CGSize(width: size.width + 16, height: size.height + 16), format: format)
            .image { context in
                UIColor.white.setFill()
                context.fill(CGRect(origin: .zero, size: context.format.bounds.size))
                drawn.draw(at: CGPoint(x: 8, y: 8))
            }
        return image.cgImage.flatMap(Picture.init)
    }

    /// Whether a text grew at least `bar` times between the default size and the largest. The lines of each picture
    /// must be one text (`isOneText`), or the growth of one text cannot be told from the growth of another, and the
    /// answer is no. Each height is read to a whole pixel, so the larger is allowed one pixel more, and the smaller one less.
    static func grows(from standard: [Line], to largest: [Line], bar: Double) -> Bool {
        guard isOneText(standard), isOneText(largest), let before = tallest(standard), let after = tallest(largest),
            before > 1
        else { return false }
        return Double(after + 1) / Double(before - 1) >= bar
    }

    // MARK: Contrast

    /// The ratio between a text's ink and the ground around it, read from the picture of the element.
    struct ContrastReading {
        let ratio: Double
        let ink: Double
        /// The ground pixel nearest the ink in luminance, among those that border the ink. It sets the ratio.
        let ground: Double
        /// The widest the ground varies in the ring around the ink. Over a flat ground this is near zero. Over glass or
        /// a gradient it is not, and a reading below the minimum there is not proof that the text fails.
        let spread: Double
        /// The marks that were read as part of a letter, that are below the minimum on their own, and that nothing shows
        /// to be the letter's ink. A reading that has some is not proof that the text passes.
        var undecided: [Undecided] = []

        var passes: Bool { ratio >= Measure.minimumContrast }
    }

    /// A mark that `contrast(of:)` read as part of the letter beside it, and that is below the minimum when read as it looks.
    /// A thin accent shows only a blend of its ink and the ground, so it can be the letter's ink drawn finer than a pixel,
    /// or a fainter ink of its own, and the picture cannot tell the two apart.
    struct Undecided {
        /// The contrast of the mark's ink against the ground, as it looks.
        let ratio: Double
        let width: Int
        let height: Int

        var words: String {
            "a mark \(width) by \(height) pixels at \(String(format: "%.2f", ratio)):1, under the minimum \(Measure.minimumContrast):1"
        }
    }

    /// How far from the ink, in pixels at the scale of the picture, the ground is read: past the blended edge of a
    /// letter, which is a mix of the two, and no farther than a stroke's width of ground.
    private static let edge = 3
    private static let reach = 8

    /// The contrast of the text in `picture`, or nil when the picture has no flat ground or too little ground lies beside
    /// some text in it to read.
    ///
    /// The ground is the most common luminance, and at least two fifths of the picture must share it. Every pixel that
    /// differs from it is part of some mark, and a mark is the pixels that touch: a letter, or a part of one such as the
    /// dot of an i. Each mark is read on its own, and the reading is the worst of them. So a black word beside a grey
    /// one reads as the grey one, and so does a black letter at the start of a grey word. Two letters that touch are one
    /// mark, and `inks` reads each of them. A dot or an accent too thin to show its ink is part of its letter
    /// (`isPart`). A mark's ink is its third-farthest pixel from the ground, so a stray pixel is not taken for ink. The ground that counts for it is the
    /// ring of ground pixels beside it, beyond its blended edge, and the ratio is the one for the ring pixel nearest the
    /// ink in luminance. A mark of a ground that is not flat, such as a gradient, has
    /// no ground pixels beside it, because they all differ from the most common one, and has no reading. The pictures
    /// of text thinner than a pixel never reach the ink's color, so they read as less contrast than they have and
    /// never as more.
    ///
    /// A part is left out of the reading, so a faint mark beside a dark letter would read as the letter. A part that is below
    /// the minimum as it looks, and whose ink is not within a twentieth of the letter's, is named in `undecided`, because
    /// nothing tells the blend of a thin accent from a fainter ink of its own.
    ///
    /// Set `trimmingEdges` for a picture of one word with some room around it. A mark that touches the edge of such a
    /// picture is a letter of the line above or below, cut through, and the slice that is left has less ink than the
    /// letter has. The result is nil when every mark is cut, because then the word itself was not in the picture.
    static func contrast(of picture: Picture, trimmingEdges: Bool = false) -> ContrastReading? {
        guard let found = picture.separate(), found.isFlat else { return nil }
        let every = picture.clusters(of: found.isDeviating, within: 0).filter { $0.count >= 8 }
        let marks = trimmingEdges ? every.filter { !picture.touchesEdge($0) } : every
        if marks.isEmpty, !every.isEmpty { return nil }
        guard !marks.isEmpty else {
            return ContrastReading(ratio: 1, ink: found.mode, ground: found.mode, spread: 0)
        }
        let blocked = picture.grow(zip(found.isDeviating, found.isIgnored).map { $0 || $1 }, by: 1)
        var worst: ContrastReading?
        let shapes = marks.map { Shape($0, in: picture, mode: found.mode) }
        let whole = shapes.indices.filter { part in !shapes.indices.contains { $0 != part && shapes[part].isPart(of: shapes[$0]) } }
        for mark in whole.flatMap({ inks(of: marks[$0], in: picture, mode: found.mode) }) {
            guard let reading = reading(of: mark, in: picture, mode: found.mode, blocked: blocked) else { return nil }
            if reading.ratio < (worst?.ratio ?? .infinity) { worst = reading }
        }
        worst?.undecided = shapes.indices.filter { !whole.contains($0) }.compactMap { part in
            guard let letter = shapes.indices.first(where: { $0 != part && shapes[part].isPart(of: shapes[$0]) }) else { return nil }
            let own = contrastRatio(ink(of: marks[part], in: picture, mode: found.mode).ink, found.mode)
            guard own < minimumContrast, abs(shapes[part].difference) < abs(shapes[letter].difference) * Shape.sameInk else { return nil }
            return Undecided(ratio: own, width: shapes[part].columns.count, height: shapes[part].rows.count)
        }
        return worst
    }

    /// A mark's ink, and the pixels of it that have at least four fifths of the ink's difference from the ground.
    private static func ink(of mark: [Int], in picture: Picture, mode: Double) -> (ink: Double, core: [Int]) {
        let farthest = mark.sorted { abs(picture.luminance[$0] - mode) > abs(picture.luminance[$1] - mode) }
        let ink = picture.luminance[farthest[2]]
        let direction = ink < mode ? -1.0 : 1.0
        return (ink, mark.filter { (picture.luminance[$0] - mode) * direction >= abs(ink - mode) * 0.8 })
    }

    /// `mark`, and each part of it that has an ink of its own. What lies past the blended edge of the darkest ink is not a
    /// blend of it, so a piece there that is at least half as tall as the mark is a letter in another ink. A shorter piece
    /// is a hairline of the same letter, such as the bar of an e.
    private static func inks(of mark: [Int], in picture: Picture, mode: Double) -> [[Int]] {
        var found = [mark]
        for piece in picture.pieces(of: mark, beyond: edge, from: ink(of: mark, in: picture, mode: mode).core)
        where piece.count >= 8 && picture.rows(of: piece).count * 2 >= picture.rows(of: mark).count {
            found += inks(of: piece, in: picture, mode: mode)
        }
        return found
    }

    /// Where a mark is, and how much of its ink it shows.
    private struct Shape {
        let rows: ClosedRange<Int>
        let columns: ClosedRange<Int>
        /// The ink's difference from the ground, with its sign.
        let difference: Double
        /// Whether a pixel of it has its ink on all four sides, so that the ink is not blended with the ground.
        let showsItsInk: Bool
        /// How much of the letter's difference from the ground a mark must have to be taken for the letter's ink.
        static let sameInk = 0.95

        init(_ mark: [Int], in picture: Picture, mode: Double) {
            let (ink, core) = Measure.ink(of: mark, in: picture, mode: mode)
            rows = picture.rows(of: mark)
            columns = picture.columns(of: mark)
            difference = ink - mode
            let solid = Set(core.filter { abs(picture.luminance[$0] - ink) <= abs(ink - mode) * 0.1 })
            showsItsInk = solid.contains { pixel in
                [pixel - 1, pixel + 1, pixel - picture.width, pixel + picture.width].allSatisfy(solid.contains)
            }
        }

        /// Whether this is a dot or an accent of `letter` that is too thin to show its ink. It lies above or below the letter,
        /// nearer than half of its height, and it is smaller. What it shows is a blend of its ink and the ground, so its own
        /// reading would be less than its contrast. It must still agree with the letter's ink to within a fifth, and a mark that
        /// shows its ink is read by itself whatever the letter's is.
        func isPart(of letter: Shape) -> Bool {
            let gap = max(letter.rows.lowerBound - rows.upperBound, rows.lowerBound - letter.rows.upperBound)
            return !showsItsInk && rows.count < letter.rows.count && columns.overlaps(letter.columns)
                && gap > 0 && gap * 2 <= letter.rows.count
                && difference * letter.difference > 0 && abs(difference) >= abs(letter.difference) * 0.8
        }
    }

    private static func reading(of mark: [Int], in picture: Picture, mode: Double, blocked: [Bool]) -> ContrastReading? {
        let (ink, core) = ink(of: mark, in: picture, mode: mode)
        var nearest = mode
        var gap = Double.infinity
        var low = Double.infinity
        var high = -Double.infinity
        var count = 0
        for index in picture.ring(of: core, from: edge, to: edge + reach) where !blocked[index] {
            let value = picture.luminance[index]
            low = min(low, value)
            high = max(high, value)
            if abs(value - ink) < gap {
                gap = abs(value - ink)
                nearest = value
            }
            count += 1
        }
        guard count >= 20 else { return nil }
        return ContrastReading(ratio: contrastRatio(ink, nearest), ink: ink, ground: nearest, spread: high - low)
    }

    // MARK: Dark

    /// The share of a word's marks in light that dark may lack before the word counts as cut or hidden in dark. One letter
    /// of a word of forty is more than this.
    static let cutShare = 0.02

    /// The share of the marks of `light`, a picture of some words, that `dark` does not have. `dark` is the same words in the
    /// same place in the dark look, so each mark of `light` has a mark of `dark` within `within` pixels unless dark draws
    /// the text cut, or with an ink that cannot be told from its ground. The marks of the two looks differ by the weight that
    /// a light letter on dark takes, and that is under `within`. Nil when the pictures are not of one size, or one has no
    /// flat ground to read marks against, or `light` has too few marks to say.
    ///
    /// The same words drawn in both looks, at every size and weight tried from 11 to 34 points, differ by none of their marks.
    /// A word with a glyph of eight missing differs by about an eighth, and a word cut in half by about a half.
    static func share(of light: Picture, missingFrom dark: Picture, within: Int = 2) -> Double? {
        guard light.width == dark.width, light.height == dark.height, let before = light.separate(), before.isFlat,
            let after = dark.separate(), after.isFlat
        else { return nil }
        let marks = before.isDeviating.filter { $0 }.count
        guard marks >= 8 else { return nil }
        let near = dark.grow(after.isDeviating, by: within)
        let missing = before.isDeviating.indices.filter { before.isDeviating[$0] && !near[$0] }.count
        return Double(missing) / Double(marks)
    }

    // MARK: Growth

    /// One line of text in a picture: a run of rows that have a mark in them.
    struct Line {
        /// The rows from its highest pixel to its lowest.
        let height: Int
        /// The rows of its body: from the top of its ascenders and capitals to the baseline, which is the last row that
        /// holds at least three tenths as many marked pixels as its fullest row. A descender is a few pixels in a few
        /// columns and is not in it. The body is what stays the same between the lines of one text, whether the line
        /// has a descender or not.
        let body: Int
    }

    /// The lines of `picture`, top to bottom. A line that touches the top or the bottom of the picture is left out when
    /// `trimmingEdges` is set, because a picture of part of a text is cut through the lines at its ends.
    static func lines(of picture: Picture, trimmingEdges: Bool = false) -> [Line] {
        guard let found = picture.separate(), found.isFlat else { return [] }
        var counts = [Int](repeating: 0, count: picture.height)
        for row in 0..<picture.height {
            for column in 0..<picture.width where found.isDeviating[row * picture.width + column] {
                counts[row] += 1
            }
        }
        var lines: [Line] = []
        var row = 0
        while row < picture.height {
            guard counts[row] > 0 else {
                row += 1
                continue
            }
            let start = row
            while row < picture.height, counts[row] > 0 { row += 1 }
            let fullest = counts[start..<row].max() ?? 0
            if trimmingEdges, start == 0 || row == picture.height { continue }
            let baseline = (start..<row).last { counts[$0] * 10 >= fullest * 3 } ?? start
            lines.append(Line(height: row - start, body: baseline - start + 1))
        }
        return lines
    }

    /// The lines of the text in the picture `image`, with only the part that Vision reads as text, so that an icon beside
    /// the words, or a mark that is not text, is not a line of it. Nil when Vision reads no text there, because then it
    /// cannot be told what is text.
    static func textLines(in image: CGImage, trimmingEdges: Bool = false) -> [Line]? {
        let margin = 24
        guard let padded = withMargin(image, of: margin) else { return nil }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        guard (try? VNImageRequestHandler(cgImage: padded).perform([request])) != nil,
            let found = request.results, !found.isEmpty
        else { return nil }
        var area = CGRect.null
        for observation in found {
            let box = observation.boundingBox
            area = area.union(
                CGRect(
                    x: box.minX * CGFloat(padded.width), y: (1 - box.maxY) * CGFloat(padded.height),
                    width: box.width * CGFloat(padded.width), height: box.height * CGFloat(padded.height)))
        }
        let own = area.offsetBy(dx: CGFloat(-margin), dy: CGFloat(-margin)).insetBy(dx: -4, dy: -4)
        guard let cut = Picture.crop(image, to: own), let picture = Picture(cut) else { return nil }
        let read = lines(of: picture, trimmingEdges: trimmingEdges)
        return read.isEmpty ? nil : read
    }

    /// The height, in pixels, of the tallest line of text, or nil when there is none. The tallest is the one read,
    /// because a text that wraps at the largest size has lines of different letters, and the line with the tallest
    /// letters is the one that is the same text at both sizes.
    static func tallest(_ lines: [Line]) -> Int? { lines.map(\.height).max() }

    /// Whether the lines are of one text. The body of every line of one text is the same, within the little that
    /// letters differ, so a picture with a line whose body is under two thirds of another's holds two sizes of text, such
    /// as a title and a smaller line under it. The growth of the taller one would hide the growth of the other, so the
    /// growth of such a picture is not read. Apple's slowest text style grows 1.7 times, so a line that kept its size
    /// beside one that grew is under two thirds of it at the largest size.
    static func isOneText(_ lines: [Line]) -> Bool {
        guard let smallest = lines.map(\.body).min(), let largest = lines.map(\.body).max() else { return false }
        return smallest * 3 >= largest * 2
    }

    // MARK: Clipping

    /// What the picture says, read by Vision, one string per line it found. The picture of an element is cut at its
    /// frame, so a letter that touches the frame is read badly: Vision read "Your" as "rour". It is read with a margin
    /// of its own ground around it, which adds no letters.
    static func recognizedLines(in image: CGImage) -> [String]? {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        do {
            try VNImageRequestHandler(cgImage: withMargin(image, of: 24) ?? image).perform([request])
        } catch {
            return nil
        }
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
    }

    /// `image` inside a border of `margin` pixels in the color that is most common along its own edge.
    static func withMargin(_ image: CGImage, of margin: Int) -> CGImage? {
        let width = image.width
        let height = image.height
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil, width: width + 2 * margin, height: height + 2 * margin, bitsPerComponent: 8,
                bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
            let source = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
            let memory = source.data
        else { return nil }
        source.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let bytes = memory.bindMemory(to: UInt8.self, capacity: width * height * 4)
        var counts: [UInt32: Int] = [:]
        func count(_ column: Int, _ row: Int) {
            let at = (row * width + column) * 4
            let packed = UInt32(bytes[at]) << 24 | UInt32(bytes[at + 1]) << 16 | UInt32(bytes[at + 2]) << 8 | UInt32(bytes[at + 3])
            counts[packed, default: 0] += 1
        }
        for column in 0..<width {
            count(column, 0)
            count(column, height - 1)
        }
        for row in 0..<height {
            count(0, row)
            count(width - 1, row)
        }
        guard let ground = counts.max(by: { $0.value < $1.value })?.key else { return nil }
        context.setFillColor(
            red: CGFloat(ground >> 24 & 255) / 255, green: CGFloat(ground >> 16 & 255) / 255,
            blue: CGFloat(ground >> 8 & 255) / 255, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width + 2 * margin, height: height + 2 * margin))
        context.draw(image, in: CGRect(x: margin, y: margin, width: width, height: height))
        return context.makeImage()
    }

    /// The words of `text` in lower case: its letters, its digits, and the signs that change what it says, as in 50%,
    /// C++, $20, -10, 3.5, and 10°. A mark that only punctuates is left out, because Vision reads those unevenly.
    static func words(_ text: String) -> [String] {
        text.split(whereSeparator: { $0.isWhitespace }).compactMap { word in
            let signs = Array(word.lowercased())
            let kept = signs.indices.compactMap { place -> Character? in
                let sign = signs[place]
                if sign.isLetter || sign.isNumber || sign.isMathSymbol || sign.isCurrencySymbol || "%‰#&@*°".contains(sign) { return sign }
                guard let digit = signs[(place + 1)...].first(where: { !$0.isCurrencySymbol && $0 != "." && $0 != "," }), digit.isNumber else { return nil }
                // Dashes and minus signs are told apart by their length alone, and Vision does not always agree.
                if "-\u{2010}\u{2011}\u{2012}\u{2013}".contains(sign) { return "-" }
                guard place + 1 < signs.count, signs[place + 1].isNumber else { return nil }
                let follows = place > 0 && signs[place - 1].isNumber
                // Between two digits these separate the parts of a number. At the start only a decimal point does.
                return ".,:/'’٫٬".contains(sign) && (follows || sign == "." || sign == ",") ? (sign == "’" ? "'" : sign) : nil
            }
            return kept.isEmpty ? nil : String(kept)
        }
    }

    /// Whether a text that is longer than the screen was read whole across the screens that show it. Each reading is the
    /// lines of one screen, and the words of the label are matched to the words of that reading in order, the most that
    /// can be matched. Every word of the label must be matched in at least one reading, and no reading may hold an
    /// ellipsis that the label does not. A word that no screen showed is not matched by an equal word that another
    /// screen showed in another place, because the match keeps the order of the label.
    static func covers(_ label: String, by readings: [[String]]) -> Bool {
        let target = words(label)
        guard !target.isEmpty else { return false }
        var read = [Bool](repeating: false, count: target.count)
        for lines in readings {
            let seen = lines.flatMap(words)
            var table = [[Int]](repeating: [Int](repeating: 0, count: seen.count + 1), count: target.count + 1)
            for row in stride(from: target.count - 1, through: 0, by: -1) {
                for column in stride(from: seen.count - 1, through: 0, by: -1) {
                    table[row][column] =
                        target[row] == seen[column]
                        ? table[row + 1][column + 1] + 1 : max(table[row + 1][column], table[row][column + 1])
                }
            }
            var row = 0
            var column = 0
            while row < target.count, column < seen.count {
                if target[row] == seen[column] {
                    read[row] = true
                    row += 1
                    column += 1
                } else if table[row + 1][column] >= table[row][column + 1] {
                    row += 1
                } else {
                    column += 1
                }
            }
        }
        let truncated = readings.contains { $0.contains { $0.contains("…") || $0.contains("...") } }
        return read.allSatisfy { $0 } && (!truncated || label.contains("…") || label.contains("..."))
    }

    /// Whether the picture shows the whole of `label`: every one of its words is read, as many times as the label has
    /// it, and no ellipsis is read that the label does not have. A word cut through is not read, and a word replaced
    /// by an ellipsis is not read either. A label with no word to read is never shown to be whole.
    static func showsWhole(_ label: String, in lines: [String]) -> Bool {
        let target = words(label)
        guard !target.isEmpty else { return false }
        var available: [String: Int] = [:]
        for word in lines.flatMap(words) { available[word, default: 0] += 1 }
        for word in target {
            guard let left = available[word], left > 0 else { return false }
            available[word] = left - 1
        }
        let truncated = lines.contains { $0.contains("…") || $0.contains("...") }
        return !truncated || label.contains("…") || label.contains("...")
    }
}

/// A picture as numbers: the relative luminance of each pixel by WCAG 2.2's formula
/// (https://www.w3.org/TR/WCAG22/#dfn-relative-luminance, read 2026-12-15), rows from the top.
nonisolated struct Picture {
    let width: Int
    let height: Int
    let luminance: [Double]

    private static let channel: [Double] = (0...255).map { value in
        let encoded = Double(value) / 255
        return encoded <= 0.04045 ? encoded / 12.92 : pow((encoded + 0.055) / 1.055, 2.4)
    }

    init?(_ image: CGImage) {
        let width = image.width
        let height = image.height
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
            let memory = context.data
        else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let bytes = memory.bindMemory(to: UInt8.self, capacity: width * height * 4)
        var values = [Double](repeating: 0, count: width * height)
        for index in 0..<width * height {
            values[index] =
                0.2126 * Self.channel[Int(bytes[index * 4])] + 0.7152 * Self.channel[Int(bytes[index * 4 + 1])]
                + 0.0722 * Self.channel[Int(bytes[index * 4 + 2])]
        }
        self.width = width
        self.height = height
        self.luminance = values
    }

    /// How far a pixel's luminance must be from the ground's to be part of a mark.
    static let deviation = 0.02

    /// The ground, and which pixels are not it.
    struct Separation {
        /// The most common luminance.
        let mode: Double
        /// Pixels in a row or a column that differs from the ground along nearly all of its length: a rule or an edge,
        /// which is not text.
        let isIgnored: [Bool]
        /// Pixels that differ from the ground by more than `deviation`, other than a rule or an edge.
        let isDeviating: [Bool]
        /// The share of the picture that is ground. Text lies on a ground that most of the picture shows.
        let groundShare: Double
        /// Whether the picture has a ground to read marks against: one luminance that at least two fifths of it share.
        /// A gradient, a photo, or glass has none.
        var isFlat: Bool { groundShare >= 0.4 }
    }

    /// Where the ground is and where the marks are, or nil for an empty picture.
    func separate() -> Separation? {
        let count = luminance.count
        guard count > 0 else { return nil }
        // Luminance is bunched toward black, so the bins follow the value the eye sees.
        func bin(_ value: Double) -> Int { min(255, Int(pow(max(value, 0), 1 / 2.4) * 255)) }
        var population = [Int](repeating: 0, count: 256)
        var sums = [Double](repeating: 0, count: 256)
        for value in luminance {
            population[bin(value)] += 1
            sums[bin(value)] += value
        }
        let modal = population.indices.max { population[$0] < population[$1] } ?? 0
        let mode = sums[modal] / Double(max(population[modal], 1))

        var ignored = [Bool](repeating: false, count: count)
        var rows = [Int](repeating: 0, count: height)
        var columns = [Int](repeating: 0, count: width)
        for row in 0..<height {
            for column in 0..<width where abs(luminance[row * width + column] - mode) > Self.deviation {
                rows[row] += 1
                columns[column] += 1
            }
        }
        // A rule is a thin run of rows or columns that differ from the ground along nearly all of their length. A
        // gradient makes thick runs, which are ground.
        let ruleRows = Self.thinRuns(rows.map { $0 * 10 > width * 9 && width > 20 })
        let ruleColumns = Self.thinRuns(columns.map { $0 * 10 > height * 9 && height > 20 })
        var deviating = [Bool](repeating: false, count: count)
        var onGround = 0
        for row in 0..<height {
            for column in 0..<width {
                let index = row * width + column
                ignored[index] = ruleRows[row] || ruleColumns[column]
                deviating[index] = !ignored[index] && abs(luminance[index] - mode) > Self.deviation
                if abs(luminance[index] - mode) <= Self.deviation { onGround += 1 }
            }
        }
        return Separation(
            mode: mode, isIgnored: ignored, isDeviating: deviating, groundShare: Double(onGround) / Double(count))
    }

    /// The pixels of `mask`, in groups: pixels that lie within `distance` pixels of each other, one step after another,
    /// are in one group.
    func clusters(of mask: [Bool], within distance: Int) -> [[Int]] {
        let joined = grow(mask, by: distance)
        var group = [Int](repeating: -1, count: mask.count)
        var groups: [[Int]] = []
        for start in 0..<mask.count where joined[start] && group[start] < 0 {
            var members: [Int] = []
            var stack = [start]
            group[start] = groups.count
            while let index = stack.popLast() {
                if mask[index] { members.append(index) }
                let row = index / width
                let column = index % width
                for (nextRow, nextColumn) in [(row - 1, column), (row + 1, column), (row, column - 1), (row, column + 1)]
                where nextRow >= 0 && nextRow < height && nextColumn >= 0 && nextColumn < width {
                    let next = nextRow * width + nextColumn
                    if joined[next], group[next] < 0 {
                        group[next] = groups.count
                        stack.append(next)
                    }
                }
            }
            groups.append(members)
        }
        return groups
    }

    /// The rows from the highest of `members` to the lowest.
    func rows(of members: [Int]) -> ClosedRange<Int> { (members.min() ?? 0) / width...(members.max() ?? 0) / width }

    /// The columns from the leftmost of `members` to the rightmost.
    func columns(of members: [Int]) -> ClosedRange<Int> {
        let columns = members.map { $0 % width }
        return (columns.min() ?? 0)...(columns.max() ?? 0)
    }

    /// The pixels of `members` that are farther than `distance` from every pixel of `core`, in groups that touch.
    func pieces(of members: [Int], beyond distance: Int, from core: [Int]) -> [[Int]] {
        let rows = rows(of: members)
        let columns = columns(of: members)
        let box = columns.count
        func place(_ index: Int) -> Int { (index / width - rows.lowerBound) * box + index % width - columns.lowerBound }
        var dark = [Bool](repeating: false, count: box * rows.count)
        for index in core { dark[place(index)] = true }
        let near = Self.dilate(dark, width: box, height: rows.count, by: distance)
        var left = Set(members.filter { !near[place($0)] })
        var pieces: [[Int]] = []
        while let start = left.popFirst() {
            var piece = [start]
            var stack = [start]
            while let index = stack.popLast() {
                for next in [index - 1, index + 1, index - width, index + width] where left.remove(next) != nil {
                    piece.append(next)
                    stack.append(next)
                }
            }
            pieces.append(piece)
        }
        return pieces
    }

    /// Whether any of `members` lies on the first or the last row or column.
    func touchesEdge(_ members: [Int]) -> Bool {
        members.contains { $0 < width || $0 >= width * (height - 1) || $0 % width == 0 || $0 % width == width - 1 }
    }

    /// The pixels farther than `inner` and no farther than `outer` pixels from every pixel of `members`, as indices.
    func ring(of members: [Int], from inner: Int, to outer: Int) -> [Int] {
        guard !members.isEmpty else { return [] }
        let rows = members.map { $0 / width }
        let columns = members.map { $0 % width }
        let top = max(0, rows.min()! - outer)
        let left = max(0, columns.min()! - outer)
        let bottom = min(height - 1, rows.max()! + outer)
        let right = min(width - 1, columns.max()! + outer)
        let box = (width: right - left + 1, height: bottom - top + 1)
        var mask = [Bool](repeating: false, count: box.width * box.height)
        for (row, column) in zip(rows, columns) { mask[(row - top) * box.width + column - left] = true }
        let near = Self.dilate(mask, width: box.width, height: box.height, by: inner)
        let far = Self.dilate(mask, width: box.width, height: box.height, by: outer)
        var found: [Int] = []
        for row in 0..<box.height {
            for column in 0..<box.width where far[row * box.width + column] && !near[row * box.width + column] {
                found.append((row + top) * width + column + left)
            }
        }
        return found
    }

    /// `flags` with every run of true that is longer than four set back to false: lines of a pixel or two, not areas.
    private static func thinRuns(_ flags: [Bool]) -> [Bool] {
        var result = flags
        var start = 0
        while start < flags.count {
            guard flags[start] else {
                start += 1
                continue
            }
            var end = start
            while end < flags.count, flags[end] { end += 1 }
            if end - start > 4 {
                for index in start..<end { result[index] = false }
            }
            start = end
        }
        return result
    }

    /// `mask` with each true pixel's neighbours within `distance` pixels set as well.
    func grow(_ mask: [Bool], by distance: Int) -> [Bool] {
        Self.dilate(mask, width: width, height: height, by: distance)
    }

    private static func dilate(_ mask: [Bool], width: Int, height: Int, by distance: Int) -> [Bool] {
        var across = mask
        for row in 0..<height {
            for column in 0..<width where mask[row * width + column] {
                for near in max(0, column - distance)...min(width - 1, column + distance) {
                    across[row * width + near] = true
                }
            }
        }
        var down = across
        for row in 0..<height {
            for column in 0..<width where across[row * width + column] {
                for near in max(0, row - distance)...min(height - 1, row + distance) {
                    down[near * width + column] = true
                }
            }
        }
        return down
    }

    /// The part of `image` at `rect`, and with it the rest of each letter that the sides of `rect` cut. An element's frame
    /// can be narrower than what it draws: the second line of a label with an icon starts under the icon, to the left of the
    /// frame the system reports, and its first letter was cut in half there (2026-12-15). Vision read that Y as an r. What
    /// lies wholly outside `rect` is painted in the ground's color, so another text beside it is never read as part of it.
    static func crop(_ image: CGImage, completing rect: CGRect, within reach: Int = 60) -> CGImage? {
        let inner = rect.integral
        let outer = inner.insetBy(dx: -CGFloat(reach), dy: 0).intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard let exact = crop(image, to: inner) else { return nil }
        guard let wide = crop(image, to: outer), let picture = Picture(wide), let found = picture.separate(), found.isFlat else { return exact }
        let left = Int(inner.minX - outer.minX)
        let right = left + exact.width - 1
        let width = picture.width
        func isInside(_ index: Int) -> Bool { index % width >= left && index % width <= right }
        var kept = [Bool](repeating: false, count: width * picture.height)
        var reaches = (low: left, high: right)
        for mark in picture.clusters(of: found.isDeviating, within: 0) where mark.contains(where: isInside) && !mark.allSatisfy(isInside) {
            let columns = mark.map { $0 % width }
            // A mark that goes on past the reach is a rule or a shape behind the text, and not a letter.
            guard let low = columns.min(), let high = columns.max(), low > 0, high < width - 1 else { continue }
            for index in mark { kept[index] = true }
            reaches = (min(reaches.low, low), max(reaches.high, high))
        }
        guard reaches.low < left || reaches.high > right else { return exact }
        // A little of the ground beside the letter, and the blended edge of the letter with it.
        let low = max(0, reaches.low - 6)
        let high = min(width - 1, reaches.high + 6)
        let near = picture.grow(kept, by: 2)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil, width: width, height: picture.height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
            let memory = context.data,
            let plain = picture.luminance.firstIndex(where: { abs($0 - found.mode) <= 0.002 })
        else { return exact }
        context.draw(wide, in: CGRect(x: 0, y: 0, width: width, height: picture.height))
        let pixels = memory.bindMemory(to: UInt32.self, capacity: width * picture.height)
        let ground = pixels[plain]
        for index in kept.indices where !isInside(index) && !near[index] { pixels[index] = ground }
        return context.makeImage()?.cropping(to: CGRect(x: low, y: 0, width: high - low + 1, height: picture.height))
    }

    /// The part of `image` at `rect`, in pixels, trimmed to the image.
    static func crop(_ image: CGImage, to rect: CGRect) -> CGImage? {
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let inside = rect.integral.intersection(bounds)
        guard !inside.isNull, inside.width >= 1, inside.height >= 1 else { return nil }
        return image.cropping(to: inside)
    }
}
#endif
