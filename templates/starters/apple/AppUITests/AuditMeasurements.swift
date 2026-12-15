#if os(iOS)
import CoreGraphics
import Foundation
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
    static let textStyles: [(name: String, standard: Double, largest: Double)] = [
        ("Large Title", 34, 60), ("Title 1", 28, 58), ("Title 2", 22, 56), ("Title 3", 20, 55),
        ("Headline", 17, 53), ("Body", 17, 53), ("Callout", 16, 51), ("Subhead", 15, 49),
        ("Footnote", 13, 44), ("Caption 1", 12, 43), ("Caption 2", 11, 40),
    ]

    /// How much text must grow between the default size and the largest. The page gives a size per text style, and a
    /// finding does not say which style an element uses, so the bar is the slowest growth any of Apple's own styles
    /// has: Large Title, 34 points to 60. A text that grows less than that grows less than every style the system
    /// has.
    static let slowestGrowth: Double = textStyles.map { $0.largest / $0.standard }.min() ?? 1

    /// The least a text must grow, given the pixels one reading can be off by. The tallest line is read to the whole
    /// pixel, so the bar is lowered by one pixel of the larger reading.
    static func grows(from standard: Int, to largest: Int) -> Bool {
        guard standard > 0 else { return false }
        return Double(largest + 1) / Double(standard) >= slowestGrowth
    }

    // MARK: Contrast

    /// The ratio between a text's ink and the ground around it, read from the picture of the element.
    struct ContrastReading {
        let ratio: Double
        let ink: Double
        /// The ground nearest the ink in luminance, which is the one that sets the ratio. On a flat ground it is the
        /// ground. On a gradient it is the end of the gradient that is worst for this ink.
        let ground: Double
        /// The widest the ground varies across the picture. Over a flat ground this is near zero. Over glass or a
        /// gradient it is not, and a reading below the minimum there is not proof that the text fails.
        let spread: Double

        var passes: Bool { ratio >= Measure.minimumContrast }
    }

    /// The contrast of the text in `picture`, or nil when there is no text in it or too little ground to compare with.
    ///
    /// The ground is the most common luminance. The ink is the luminance farthest from it that at least three pixels
    /// share, so a stray pixel is not taken for ink. The pixels within two of the ink's own are set aside, because the
    /// edge of a letter is a blend of the two. The ground that counts is the pixel farthest from the ground's mode
    /// toward the ink, so a gradient is read at its worst end. The pictures of text thinner than a pixel never reach
    /// the ink's colour, so they read as less contrast than they have and never as more.
    static func contrast(of picture: Picture) -> ContrastReading? {
        guard let found = picture.separate() else { return nil }
        guard found.spreadOfInk > 0.01 else {
            return ContrastReading(ratio: 1, ink: found.mode, ground: found.mode, spread: 0)
        }
        let grown = picture.grow(found.isInk, by: 2)
        var worst = found.mode
        var low = Double.infinity
        var high = -Double.infinity
        var count = 0
        for index in 0..<picture.luminance.count where !grown[index] && !found.isIgnored[index] {
            let value = picture.luminance[index]
            low = min(low, value)
            high = max(high, value)
            count += 1
        }
        guard count * 5 >= picture.luminance.count else { return nil }
        worst = found.ink < found.mode ? low : high
        return ContrastReading(
            ratio: contrastRatio(found.ink, worst), ink: found.ink, ground: worst, spread: high - low)
    }

    // MARK: Growth

    /// The height, in pixels, of the tallest line of text in `picture`, or nil when it holds no text. Lines are the
    /// runs of rows that have ink in them. The tallest is the one read, because a text that wraps at the largest size
    /// has lines of different letters, and the line with the tallest letters is the one that is the same text at
    /// both sizes.
    static func lineHeight(of picture: Picture) -> Int? {
        guard let found = picture.separate(), found.spreadOfInk > 0.01 else { return nil }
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

    /// What the picture says, read by Vision, one string per line it found.
    static func recognizedLines(in image: CGImage) -> [String]? {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        do {
            try VNImageRequestHandler(cgImage: image).perform([request])
        } catch {
            return nil
        }
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
    }

    /// The words of `text` as letters and digits in lower case.
    static func words(_ text: String) -> [String] {
        text.split(whereSeparator: { $0.isWhitespace }).compactMap { word in
            let kept = word.lowercased().filter { $0.isLetter || $0.isNumber }
            return kept.isEmpty ? nil : String(kept)
        }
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
        var spreadOfInk: Double { abs(ink - mode) }
        /// Pixels nearer the ink than the ground by more than halfway.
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
        for row in 0..<height {
            for column in 0..<width
            where (rows[row] * 10 > width * 9 && width > 20) || (columns[column] * 10 > height * 9 && height > 20) {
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
            for index in 0..<count where !ignored[index] && abs(luminance[index] - mode) > farthest / 2 {
                isInk[index] = true
            }
        }
        return Separation(mode: mode, ink: ink, isInk: isInk, isIgnored: ignored)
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
