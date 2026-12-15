#if os(iOS)
import CoreGraphics
import Foundation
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
    /// line is measured by `lineHeight`, so the pixels the system rounds to, and the letters the label has, are in the
    /// bar. Each style is drawn in its regular weight and in bold, because the page gives an emphasized weight for each
    /// and the heavier letters grow a little more slowly in height. The slowest is Large Title, 34 points to 60, which
    /// comes to about 1.7. A text that grows less than that grows less than every style the system has.
    static func slowestGrowth(of label: String) -> Double {
        if let known = growthCache[label] { return known }
        var slowest = Double.infinity
        for entry in textStyles {
            for bold in [false, true] {
                guard let small = sample(label, entry.style, bold: bold, in: standardSize).flatMap(lineHeight),
                    let large = sample(label, entry.style, bold: bold, in: largestSize).flatMap(lineHeight)
                else { continue }
                slowest = min(slowest, Double(large) / Double(small))
            }
        }
        let bar = slowest.isFinite ? slowest : 1
        growthCache[label] = bar
        return bar
    }

    /// Bars already worked out. The audit runs its tests one at a time on the main thread.
    nonisolated(unsafe) private static var growthCache: [String: Double] = [:]

    /// The picture of `text` on one line, drawn in the system's font for `style` at the size category of `traits`.
    static func sample(
        _ text: String, _ style: UIFont.TextStyle, bold: Bool, in traits: UITraitCollection
    ) -> Picture? {
        var font = UIFont.preferredFont(forTextStyle: style, compatibleWith: traits)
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

    /// Whether a text grew enough between the default size and the largest, given that each height is read to a whole
    /// pixel: the larger is allowed one pixel more, and the smaller one less.
    static func grows(from standard: Int, to largest: Int, label: String) -> Bool {
        guard standard > 1 else { return false }
        return Double(largest + 1) / Double(standard - 1) >= slowestGrowth(of: label)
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

        var passes: Bool { ratio >= Measure.minimumContrast }
    }

    /// How far from the ink, in pixels at the scale of the picture, the ground is read: past the blended edge of a
    /// letter, which is a mix of the two, and no farther than a stroke's width of ground.
    private static let edge = 3
    private static let reach = 8

    /// The contrast of the text in `picture`, or nil when there is no text in it, or too little ground beside it to read.
    ///
    /// The ground is the most common luminance. The ink is the luminance farthest from it that at least three pixels
    /// share, so a stray pixel is not taken for ink. A pixel is ink when it is four fifths of the way from the ground to
    /// the ink. The ground that counts is the ring of pixels around the ink, beyond its blended edge, and the ratio is
    /// the one for the ring pixel nearest the ink in luminance. So a gradient is read where the text is, at its worst
    /// place, and a block of ground that was mistaken for ink has next to it ground of nearly its own luminance, which
    /// reads as a ratio near 1 and fails. The pictures of text thinner than a pixel never reach the ink's color, so they
    /// read as less contrast than they have and never as more.
    static func contrast(of picture: Picture) -> ContrastReading? {
        guard let found = picture.separate() else { return nil }
        guard found.distanceToInk > 0.01 else {
            return ContrastReading(ratio: 1, ink: found.mode, ground: found.mode, spread: 0)
        }
        let beside = picture.grow(found.isInk, by: edge)
        let reached = picture.grow(found.isInk, by: edge + reach)
        var nearest = found.mode
        var gap = Double.infinity
        var low = Double.infinity
        var high = -Double.infinity
        var count = 0
        for index in 0..<picture.luminance.count where reached[index] && !beside[index] && !found.isIgnored[index] {
            let value = picture.luminance[index]
            low = min(low, value)
            high = max(high, value)
            if abs(value - found.ink) < gap {
                gap = abs(value - found.ink)
                nearest = value
            }
            count += 1
        }
        guard count >= 20 else { return nil }
        return ContrastReading(
            ratio: contrastRatio(found.ink, nearest), ink: found.ink, ground: nearest, spread: high - low)
    }

    // MARK: Growth

    /// The height, in pixels, of the tallest line of text in `picture`, or nil when it holds no text. Lines are the
    /// runs of rows that have ink in them. The tallest is the one read, because a text that wraps at the largest size
    /// has lines of different letters, and the line with the tallest letters is the one that is the same text at
    /// both sizes.
    static func lineHeight(of picture: Picture) -> Int? {
        guard let found = picture.separate(), found.distanceToInk > 0.01 else { return nil }
        var tallest = 0
        var run = 0
        for row in 0..<picture.height {
            var inked = false
            for column in 0..<picture.width where found.isInk[row * picture.width + column] {
                inked = true
                break
            }
            if inked {
                run += 1
                tallest = max(tallest, run)
            } else {
                run = 0
            }
        }
        return tallest > 0 ? tallest : nil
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

    /// The words of `text` as letters and digits in lower case.
    static func words(_ text: String) -> [String] {
        text.split(whereSeparator: { $0.isWhitespace }).compactMap { word in
            let kept = word.lowercased().filter { $0.isLetter || $0.isNumber }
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
    /// by an ellipsis is not read either.
    static func showsWhole(_ label: String, in lines: [String]) -> Bool {
        var available: [String: Int] = [:]
        for word in lines.flatMap(words) { available[word, default: 0] += 1 }
        for word in words(label) {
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

    /// The ground, the ink, and which pixels are which.
    struct Separation {
        /// The most common luminance.
        let mode: Double
        /// The luminance farthest from the mode that at least three pixels share.
        let ink: Double
        var distanceToInk: Double { abs(ink - mode) }
        /// Pixels four fifths of the way from the ground to the ink, or farther.
        let isInk: [Bool]
        /// Pixels in a row or a column that differs from the ground along nearly all of its length: a rule or an edge,
        /// which is not text.
        let isIgnored: [Bool]
    }

    /// Where the ink is, or nil for an empty picture.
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
            for column in 0..<width where abs(luminance[row * width + column] - mode) > 0.02 {
                rows[row] += 1
                columns[column] += 1
            }
        }
        // A rule is a thin run of rows or columns that differ from the ground along nearly all of their length. A
        // gradient makes thick runs, which are ground.
        let ruleRows = Self.thinRuns(rows.map { $0 * 10 > width * 9 && width > 20 })
        let ruleColumns = Self.thinRuns(columns.map { $0 * 10 > height * 9 && height > 20 })
        for row in 0..<height {
            for column in 0..<width where ruleRows[row] || ruleColumns[column] {
                ignored[row * width + column] = true
            }
        }
        var ink = mode
        var farthest = 0.0
        for index in 0..<count where !ignored[index] {
            let distance = abs(luminance[index] - mode)
            if distance > farthest, population[bin(luminance[index])] >= 3 {
                farthest = distance
                ink = luminance[index]
            }
        }
        var isInk = [Bool](repeating: false, count: count)
        if farthest > 0.01 {
            let direction = ink < mode ? -1.0 : 1.0
            for index in 0..<count where !ignored[index] && (luminance[index] - mode) * direction > farthest * 0.8 {
                isInk[index] = true
            }
        }
        return Separation(mode: mode, ink: ink, isInk: isInk, isIgnored: ignored)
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

    /// The part of `image` at `rect`, in pixels, trimmed to the image.
    static func crop(_ image: CGImage, to rect: CGRect) -> CGImage? {
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let inside = rect.integral.intersection(bounds)
        guard !inside.isNull, inside.width >= 1, inside.height >= 1 else { return nil }
        return image.cropping(to: inside)
    }
}
#endif
