#if os(iOS)
import UIKit
import XCTest

/// One text of a screen as the person sees it: its label, where it is, and its pixels.
struct DrawnText {
    let label: String
    let frame: CGRect
    /// Whether the whole text lies on the screen below the bar. A text longer than the screen, such as a footer at the
    /// largest text size, never does, and its picture is the part that shows.
    let whole: Bool
    /// The picture of the whole screen, and the pixels of it that this text has.
    let screen: CGImage
    let pixels: CGRect

    /// Its own picture, cut out when a finding needs it. Most texts are never suspected.
    var image: CGImage { Picture.crop(screen, completing: pixels) ?? screen }
    var picture: Picture? { Picture(image) }

    /// Its lines, top to bottom, of the part that Vision reads as text, or nil when it reads none. A text that is cut by
    /// the screen leaves out the lines at the cut.
    var lines: [Measure.Line]? { Measure.textLines(in: image, trimmingEdges: !whole) }
}

/// The texts of a screen that are not in a bar, whole or in part, taken before the audit runs, so that they are
/// measured as they were first drawn. The audit changes the text size to test it, and that can move the screen.
struct AuditSurvey {
    let texts: [DrawnText]

    /// The text with this label that lies whole on the screen, and the one nearest `frame` when several have it.
    func text(labeled label: String, near frame: CGRect) -> DrawnText? {
        texts.filter { $0.label == label && $0.whole }.min {
            hypot($0.frame.minX - frame.minX, $0.frame.minY - frame.minY)
                < hypot($1.frame.minX - frame.minX, $1.frame.minY - frame.minY)
        }
    }

    /// The labelled texts and buttons in a picture of the screen that are text, not symbols: those that are not
    /// in a navigation bar, a toolbar, or a tab bar, whose label is what is drawn. A text that the edge of the screen or
    /// the bar cuts is kept with the part that shows, and a button is kept only whole.
    @MainActor init(of snapshot: any XCUIElementSnapshot, in image: CGImage, below top: CGFloat?) {
        let screen = snapshot.frame
        let scale = CGFloat(image.width) / screen.width
        var found: [DrawnText] = []
        func hasChild(labeled label: String, in node: any XCUIElementSnapshot) -> Bool {
            node.children.contains { $0.label == label || hasChild(labeled: label, in: $0) }
        }
        let top = max(0, top ?? 0)
        let visible = CGRect(x: 0, y: top, width: screen.width, height: screen.maxY - top)
        func walk(_ node: any XCUIElementSnapshot, inBar: Bool) {
            let type = node.elementType
            let barred = inBar || type == .navigationBar || type == .toolbar || type == .tabBar
            let frame = node.frame
            let whole =
                frame.width > 0 && frame.height > 0 && frame.minX >= 0 && frame.maxX <= screen.maxX
                && frame.minY >= top && frame.maxY <= screen.maxY
            let shown = frame.intersection(visible)
            let readable = whole || (type == .staticText && !shown.isNull && shown.width >= 12 && shown.height >= 12)
            if !barred, readable, type == .staticText || type == .button, !node.label.isEmpty,
                !(type == .button && hasChild(labeled: node.label, in: node))
            {
                let part = whole ? frame : shown
                let pixels = CGRect(x: part.minX * scale, y: part.minY * scale, width: part.width * scale, height: part.height * scale)
                found.append(DrawnText(label: node.label, frame: frame, whole: whole, screen: image, pixels: pixels))
            }
            for child in node.children { walk(child, inBar: barred) }
        }
        walk(snapshot, inBar: false)
        texts = found
    }
}

/// What the tests of one screen learn across their looks, and how each finding of the audit ends.
///
/// A finding ends in one of three ways, and none of them is that someone said it is fine. It is fixed, so the audit
/// does not report it. It is disproved by a measurement made here, on that element, in this run, and the log prints
/// the finding, the measurement, and the number. Or it is exempt by a page, in `isNotAFault`. A finding that none of
/// these settles fails.
@MainActor final class AuditRun {
    /// The lines of each label at the default size and at the largest. A text that lay whole on the screen is read at
    /// both. A text longer than the screen at the largest size is read in the part of it that shows, so its height there
    /// is at most the true one, and it is used only when none lay whole.
    private var standard: [String: [DrawnText]] = [:]
    private var largest: [String: [DrawnText]] = [:]
    private var largestInPart: [String: [DrawnText]] = [:]
    /// Every picture of each label at the largest size, for the reading of whether it is cut off.
    private var largestPictures: [String: [DrawnText]] = [:]
    private var largestClipping: [String: Verdict] = [:]
    private var growthVerdicts: [String: Verdict] = [:]

    /// A finding that waits for the readings of both sizes.
    private struct Waiting {
        let line: String
        let type: XCUIAccessibilityAuditType
        let label: String?
        let survey: AuditSurvey
        let screen: String
    }
    private var waiting: [Waiting] = []
    private(set) var disproved = 0

    func countDisproved() { disproved += 1 }

    /// Reads every text of the screen at its look. The default size comes first in each test, so a finding at the
    /// largest size has its comparison.
    func record(_ survey: AuditSurvey, largestText: Bool) {
        for text in survey.texts {
            keep(text, largestText: largestText)
            if largestText {
                largestPictures[text.label, default: []].append(text)
                if text.whole {
                    largest[text.label, default: []].append(text)
                } else {
                    largestInPart[text.label, default: []].append(text)
                }
            } else if text.whole {
                standard[text.label, default: []].append(text)
            }
        }
        growthVerdicts = [:]
    }

    enum Verdict {
        /// Waits for the readings of the other size.
        case waits
        case disproved(String)
        case fails(String)
    }

    /// What the finding comes to now, or `.waits` for a finding about text growth, which needs the readings of both
    /// sizes and is settled by `settle()`.
    func judge(_ issue: XCUIAccessibilityAuditIssue, line: String, screen: String, survey: AuditSurvey) -> Verdict {
        let element = issue.element
        let label = element?.label ?? ""
        switch issue.auditType {
        case .contrast:
            if let element, !label.isEmpty {
                guard let text = survey.text(labeled: label, near: element.frame) else {
                    return .fails("it is not a text this test can read as drawn: it is not whole on the screen or it is a symbol")
                }
                return contrast(of: text)
            }
            return .fails("no element is named, so no picture of it can be read")
        case .textClipped:
            if let element, !label.isEmpty {
                guard let text = survey.text(labeled: label, near: element.frame) else {
                    return .fails("it is not a text this test can read as drawn: it is not whole on the screen or it is a symbol")
                }
                return clipping(of: text)
            }
            waiting.append(Waiting(line: line, type: issue.auditType, label: nil, survey: survey, screen: screen))
            return .waits
        case .dynamicType:
            let named = !label.isEmpty
            waiting.append(
                Waiting(line: line, type: issue.auditType, label: named ? label : nil, survey: survey, screen: screen))
            return .waits
        default:
            return .fails("this kind of finding has no measurement, so it stays a finding")
        }
    }

    private func contrast(of text: DrawnText) -> Verdict {
        guard let reading = text.picture.flatMap({ Measure.contrast(of: $0) }) else {
            return .fails("no ground to compare with was found in the picture of '\(text.label)'")
        }
        let numbers =
            "'\(text.label)': ink \(format(reading.ink)) on ground \(format(reading.ground)) is \(format(reading.ratio, 2)):1, minimum \(Measure.minimumContrast):1, ground varies by \(format(reading.spread))"
        if reading.passes, !reading.undecided.isEmpty {
            let marks = reading.undecided.map(\.words).joined(separator: "; ")
            return .fails("\(numbers). The picture is not proof that it passes: it reads \(marks) as part of a letter, and nothing shows that it has the letter's ink")
        }
        if reading.passes { return .disproved(numbers) }
        if reading.spread > 0.05 {
            return .fails("\(numbers). The ground is not flat, so this reading is the worst end of it and a fail here is not proof")
        }
        return .fails(numbers)
    }

    private func clipping(of text: DrawnText) -> Verdict {
        guard let lines = Measure.recognizedLines(in: text.image) else {
            return .fails("Vision could not read the picture of '\(text.label)'")
        }
        let words = Measure.words(text.label).count
        if Measure.showsWhole(text.label, in: lines) {
            return .disproved("Vision read all \(words) words of '\(text.label)' and no ellipsis: \(lines.joined(separator: " / "))")
        }
        return .fails("Vision read \(lines.joined(separator: " / ")) for '\(text.label)', which is not all of its \(words) words")
    }

    /// Saves the picture of a text, the first time it is read at each size, into the folder in AUDIT_PICTURES when it is
    /// set, so that what a reading measured can be looked at.
    private func keep(_ text: DrawnText, largestText: Bool) {
        guard let folder = ProcessInfo.processInfo.environment["AUDIT_PICTURES"], text.whole else { return }
        let name = text.label.replacingOccurrences(of: "[^A-Za-z0-9]+", with: "-", options: .regularExpression).prefix(60)
        let url = URL(filePath: folder, directoryHint: .isDirectory).appending(path: "texts")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let file = url.appending(path: "\(largestText ? "largest" : "default")-\(name).png")
        guard !FileManager.default.fileExists(atPath: file.path) else { return }
        try? UIImage(cgImage: text.image).pngData()?.write(to: file)
    }

    private func growth(of label: String) -> Verdict {
        if let known = growthVerdicts[label] { return known }
        let verdict = measureGrowth(of: label)
        growthVerdicts[label] = verdict
        return verdict
    }

    private func measureGrowth(of label: String) -> Verdict {
        /// The lines of each picture. A picture that lay whole must be read as text, or nothing is read. A picture of the
        /// part of a text that shows may show too little to read, and then it is left out: the others are lower bounds of
        /// the same text, and at least one must be read.
        func readings(_ texts: [DrawnText]?) -> [[Measure.Line]]? {
            guard let texts, !texts.isEmpty else { return nil }
            var read: [[Measure.Line]] = []
            for text in texts {
                guard let lines = text.lines else {
                    if text.whole { return [] }
                    continue
                }
                read.append(lines)
            }
            return read
        }
        func taller(_ first: [Measure.Line], _ second: [Measure.Line]) -> Bool {
            (Measure.tallest(first) ?? 0) < (Measure.tallest(second) ?? 0)
        }
        guard let before = readings(standard[label]), let whole = readings(largest[label]) ?? readings(largestInPart[label]),
            !before.isEmpty, !whole.isEmpty
        else {
            return .fails("'\(label)' was not read as text at both the default size and the largest")
        }
        if let mixed = (before + whole).first(where: { !Measure.isOneText($0) }) {
            return .fails(
                "the picture of '\(label)' holds texts of more than one size, with line bodies \(mixed.map(\.body)) px, so the growth of one cannot be told from the growth of the other"
            )
        }
        let small = before.max(by: taller) ?? []
        let large = largest[label] != nil ? (whole.min(by: taller) ?? []) : (whole.max(by: taller) ?? [])
        let heights = (Measure.tallest(small) ?? 0, Measure.tallest(large) ?? 0)
        let needed = Measure.slowestGrowth(of: label)
        let numbers =
            "'\(label)': its tallest line is \(heights.0) px at the default size and \(heights.1) px at the largest, \(format(Double(heights.1) / Double(max(heights.0, 1)), 2))x, and the slowest of Apple's text styles for these words grows \(format(needed, 2))x"
        return Measure.grows(from: small, to: large, bar: needed) ? .disproved(numbers) : .fails(numbers)
    }

    /// Settles every finding that waited. A finding that names a text is settled by that text's growth. A finding with
    /// no element is set aside only if every text on its screen grew as much and was read whole, and the log says so.
    func settle() {
        for finding in waiting {
            let verdict: Verdict
            if let label = finding.label {
                verdict = growth(of: label)
            } else {
                verdict = wholeScreen(finding)
            }
            switch verdict {
            case .disproved(let measurement):
                disproved += 1
                print("DISPROVED \(finding.line) | measured: \(measurement)")
            case .fails(let why):
                print("AUDIT \(finding.line) | measured: \(why)")
                XCTFail("\(finding.line) | measured: \(why)")
            case .waits:
                break
            }
        }
        waiting = []
    }

    /// Whether a text is cut off at the largest size, read from every picture of it taken there. When it lay whole on
    /// a screen, each such picture must show all its words and no ellipsis. A text longer than the screen is never whole,
    /// and the audit scrolls past it one screenful at a time, so its words are read in each part and every word of the
    /// label must be read in at least one part, in order (`Measure.covers`).
    private func clippingAtLargest(of label: String) -> Verdict {
        if let known = largestClipping[label] { return known }
        let verdict = readAtLargest(label)
        largestClipping[label] = verdict
        return verdict
    }

    private func readAtLargest(_ label: String) -> Verdict {
        guard let pictures = largestPictures[label], !pictures.isEmpty else {
            return .fails("'\(label)' was not read at the largest size")
        }
        let whole = pictures.filter(\.whole)
        if !whole.isEmpty {
            for text in whole {
                if case .fails(let why) = clipping(of: text) { return .fails(why) }
            }
            return .disproved("read whole at the largest size")
        }
        var readings: [[String]] = []
        for text in pictures {
            guard let lines = Measure.recognizedLines(in: text.image) else {
                return .fails("Vision could not read the picture of '\(label)'")
            }
            readings.append(lines)
        }
        let words = Measure.words(label).count
        if Measure.covers(label, by: readings) {
            return .disproved("all \(words) words read across \(readings.count) screens")
        }
        return .fails("not all of its \(words) words were read across \(readings.count) screens, or an ellipsis was read")
    }

    private func wholeScreen(_ finding: Waiting) -> Verdict {
        let texts = finding.survey.texts
        guard !texts.isEmpty else { return .fails("no text of the screen could be read, so none of it passed") }
        for text in texts {
            if case .fails(let why) = growth(of: text.label) {
                return .fails("'\(text.label)' on the same screen did not pass the growth reading: \(why)")
            }
            if text.whole, case .fails(let why) = clipping(of: text) {
                return .fails("'\(text.label)' on the same screen did not pass the clipping reading: \(why)")
            }
            if case .fails(let why) = clippingAtLargest(of: text.label) {
                return .fails("'\(text.label)' on the same screen did not pass the clipping reading at the largest size: \(why)")
            }
        }
        return .disproved(
            "no element is named. All \(texts.count) texts on \(finding.screen) grew by at least the slowest of Apple's text styles for the same words and were read whole, or across the screens that show them when one is longer than the screen: \(texts.map(\.label).joined(separator: " | "))"
        )
    }

    private func format(_ value: Double, _ places: Int = 3) -> String {
        value.formatted(.number.precision(.fractionLength(places)).grouping(.never))
    }
}
#endif
