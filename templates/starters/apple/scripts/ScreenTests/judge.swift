// Reads the pictures that AppTests/ScreenDrawing.swift drew, on the Mac, and says what a person could not read in them.
// It uses the measurements in AppUITests/AuditMeasurements.swift, which Apple's audit on the simulator uses too.
// scripts/readings.sh compiles both files for Mac Catalyst, which has the same UIKit and Vision calls.
//
// Every text is measured, and not only the ones Apple's audit suspects: its contrast in each look, whether all of its
// words are on the screen, and whether it grows between the default text size and the largest. A line that starts with
// AUDIT is a fault. A line that starts with LEFT names something that these pictures cannot decide. Apple's audit reads it
// when it is on a screen that the audit walks: a first-run question, the first screen, or Settings.
import CoreML
import Foundation
import Synchronization
import UIKit
import Vision

struct Drawn: Decodable, Sendable {
    let screen: String
    let look: String
    let isDark: Bool
    let isLargest: Bool
    let picture: String
    let scale: Double
    let saysMore: [String]
    let elements: [Element]
    let left: [CGRect]
}

struct Element: Decodable, Equatable, Sendable {
    let label: String
    let identifier: String
    let frame: CGRect
    let kind: String
    let isEnabled: Bool
}

/// One line of words that Vision read, and where it is, in pixels of the whole picture.
struct ReadLine: Sendable {
    let text: String
    let box: CGRect
    let words: [(text: String, box: CGRect)]
}

struct Failure: Error, CustomStringConvertible {
    let description: String
}

/// One picture, and the lines read in it once Vision has read them.
struct Page: Sendable {
    let drawn: Drawn
    let image: CGImage
    let lines: [ReadLine]
    /// The numbers of the lines that some element names.
    let named: Set<Int>

    init(_ drawn: Drawn, in folder: URL) throws {
        guard let image = UIImage(contentsOfFile: folder.appending(path: drawn.picture).path)?.cgImage else {
            throw Failure(description: "there is no picture \(drawn.picture)")
        }
        self.init(drawn, image, lines: [])
    }

    init(_ drawn: Drawn, _ image: CGImage, lines: [ReadLine]) {
        self.drawn = drawn
        self.image = image
        self.lines = lines
        named = Set(drawn.elements.flatMap { Self.numbers(of: $0, in: lines, scale: drawn.scale) })
    }

    func pixels(_ frame: CGRect) -> CGRect { Self.pixels(frame, scale: drawn.scale) }

    private static func pixels(_ frame: CGRect, scale: Double) -> CGRect {
        CGRect(x: frame.minX * scale, y: frame.minY * scale, width: frame.width * scale, height: frame.height * scale)
    }

    private static func numbers(of element: Element, in lines: [ReadLine], scale: Double) -> [Int] {
        let frame = pixels(element.frame, scale: scale).insetBy(dx: -9, dy: -9)
        return lines.indices.filter { frame.contains(CGPoint(x: lines[$0].box.midX, y: lines[$0].box.midY)) }
    }

    /// The numbers of the lines that lie in an element.
    func lines(of element: Element) -> [Int] { Self.numbers(of: element, in: lines, scale: drawn.scale) }

    /// The lines Vision reads in one slice of the picture.
    func read(_ slice: Range<Int>) throws -> [ReadLine] {
        guard let cut = image.cropping(to: CGRect(x: 0, y: slice.lowerBound, width: image.width, height: slice.count)) else {
            throw Failure(description: "rows \(slice) could not be cut out")
        }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        do {
            try VNImageRequestHandler(cgImage: cut).perform([request])
        } catch {
            // A virtual Mac, such as GitHub's, has no Neural Engine, and Vision then ends with an error that says nothing
            // (macOS 27.0.1, 2026-12-15). The processor reads the same text, more slowly.
            for (stage, devices) in try request.supportedComputeStageDevices {
                let processor = devices.first { if case .cpu = $0 { true } else { false } }
                if let processor { request.setComputeDevice(processor, for: stage) }
            }
            try VNImageRequestHandler(cgImage: cut).perform([request])
        }
        func place(_ box: CGRect) -> CGRect {
            CGRect(
                x: box.minX * CGFloat(cut.width), y: CGFloat(slice.lowerBound) + (1 - box.maxY) * CGFloat(cut.height),
                width: box.width * CGFloat(cut.width), height: box.height * CGFloat(cut.height))
        }
        return (request.results ?? []).compactMap { observation in
            guard let best = observation.topCandidates(1).first else { return nil }
            var words: [(String, CGRect)] = []
            best.string.enumerateSubstrings(in: best.string.startIndex..., options: .byWords) { word, range, _, _ in
                if let word, let box = try? best.boundingBox(for: range) { words.append((word, place(box.boundingBox))) }
            }
            return ReadLine(text: best.string, box: place(observation.boundingBox), words: words)
        }
    }

    private static let slice = 2_400

    /// The picture in slices cut where no row has a mark, because Vision makes a tall picture smaller to read it.
    func slices() throws -> [Range<Int>] {
        guard image.height > Self.slice else { return [0..<image.height] }
        guard let picture = Picture(image) else { throw Failure(description: "\(drawn.picture) cannot be read as pixels") }
        let slice = Self.slice
        var cuts: [Range<Int>] = []
        var start = 0
        while picture.height - start > slice {
            // The lowest row in the last half of the slice whose pixels are all nearly alike, side by side.
            var end = start + slice
            while end > start + slice / 2, !picture.isEven(row: end) { end -= 1 }
            if end == start + slice / 2 { end = start + slice }
            cuts.append(start..<end)
            start = end
        }
        cuts.append(start..<picture.height)
        return cuts
    }

    /// Whether the line lies in one of the system's bars or pickers, which these pictures do not show as they are.
    func isLeft(_ line: ReadLine) -> Bool {
        drawn.left.contains { pixels($0).insetBy(dx: -6, dy: -6).contains(CGPoint(x: line.box.midX, y: line.box.midY)) }
    }
}

extension Picture {
    func isEven(row: Int) -> Bool {
        let start = row * width
        for index in start + 1..<start + width where abs(luminance[index] - luminance[index - 1]) > Picture.deviation { return false }
        return true
    }
}

/// What the readings found, gathered from many threads.
final class Report: Sendable {
    private struct Found {
        var faults: Set<String> = []
        var left: Set<String> = []
        var read = 0
    }
    private let found = Mutex(Found())

    func fault(_ page: Page, _ what: String, _ name: String, _ measured: String) {
        let line = "AUDIT \(page.drawn.screen), \(page.drawn.look), Increase Contrast on: \(what) | element: '\(name)' | measured: \(measured)"
        found.withLock { _ = $0.faults.insert(line) }
    }
    func leave(_ page: Page, _ name: String, _ why: String) {
        let line = "LEFT \(page.drawn.screen), \(page.drawn.look): '\(name)' \(why)"
        found.withLock { _ = $0.left.insert(line) }
    }
    func count() { found.withLock { $0.read += 1 } }

    func finish(pages: Int, seconds: Double) -> Never {
        let (faults, left, read) = found.withLock { ($0.faults.sorted(), $0.left.sorted(), $0.read) }
        for line in left + faults { print(line) }
        guard read > 0 else {
            print("NOT READ: no text was read on \(pages) pictures, so nothing was checked.")
            exit(3)
        }
        let time = String(format: "%.1f", seconds)
        let rest = left.isEmpty ? "" : " \(left.count) could not be decided."
        print("READ \(read) texts on \(pages) pictures in \(time) seconds: \(faults.isEmpty ? "each can be read" : "\(faults.count) faults").\(rest)")
        exit(faults.isEmpty ? 0 : 1)
    }
}

func number(_ value: Double, _ places: Int = 2) -> String { String(format: "%.\(places)f", value) }

/// The contrast of each word of a line, read from the pixels around it, worst first. An icon or a chevron beside the words
/// is not a word, so it is not read.
func checkContrast(_ page: Page, _ line: ReadLine, _ report: Report) {
    var worst: (Measure.ContrastReading, String)?
    var isLeft = false
    var undecided: [String] = []
    for word in line.words {
        func reading(_ margin: CGFloat) -> (isFlat: Bool, Measure.ContrastReading?) {
            guard let crop = Picture.crop(page.image, to: word.box.insetBy(dx: -12, dy: -margin)), let picture = Picture(crop) else { return (false, nil) }
            return (picture.separate()?.isFlat ?? false, Measure.contrast(of: picture, trimmingEdges: true))
        }
        // A word that fills its box, or a box that is not quite on a short word, needs more room than the first margin gives.
        let first = reading(6)
        var found = first.1 ?? reading(18).1
        if found == nil, first.isFlat, let crop = Picture.crop(page.image, to: line.box.insetBy(dx: -12, dy: -6)), let picture = Picture(crop) {
            found = Measure.contrast(of: picture, trimmingEdges: true)
        }
        if let found {
            undecided += found.undecided.map { "'\(word.text)' has \($0.words)" }
            if found.ratio < (worst?.0.ratio ?? .infinity) { worst = (found, word.text) }
        } else if first.isFlat {
            report.fault(page, "Contrast was not read", line.text, "the letters of '\(word.text)' were not found in its own picture")
        } else {
            isLeft = true
        }
    }
    if isLeft { report.leave(page, line.text, "lies on a ground that is not flat, so its contrast has no one number") }
    if !undecided.isEmpty { report.leave(page, line.text, "has a mark that is part of a letter and that nothing shows to be its ink: \(undecided.joined(separator: "; "))") }
    guard let (reading, word) = worst, !reading.passes else { return }
    report.fault(
        page, "Contrast failed", line.text,
        "'\(word)': ink \(number(reading.ink, 3)) on ground \(number(reading.ground, 3)) is \(number(reading.ratio)):1, minimum \(Measure.minimumContrast):1")
}

/// A dark picture is measured at the places that were read in light, so the words it holds are the light ones, and a word
/// that dark draws cut or hides would be read whole. Each word is compared with its light picture instead: the marks it has
/// in light must be there in dark, to within two pixels. A word that is not, such as the last words of a line that dark
/// clips, or an ink that dark does not tell from its ground, is a fault.
func checkDarkIsWhole(_ page: Page, light: CGImage, _ report: Report) {
    for line in page.lines where !page.isLeft(line) {
        var worst: (word: String, share: Double)?
        var unread: [String] = []
        for word in line.words {
            let box = word.box.insetBy(dx: -6, dy: -4)
            guard let before = Picture.crop(light, to: box).flatMap(Picture.init), let after = Picture.crop(page.image, to: box).flatMap(Picture.init),
                let share = Measure.share(of: before, missingFrom: after)
            else {
                unread.append("'\(word.text)'")
                continue
            }
            if share > Measure.cutShare, share > (worst?.share ?? 0) { worst = (word.text, share) }
        }
        if !unread.isEmpty { report.leave(page, line.text, "could not be compared with its light picture, so whether dark shows all of it is not known: \(unread.joined(separator: ", "))") }
        if let (word, share) = worst {
            report.fault(
                page, "Text cut in dark", line.text,
                "\(number(share * 100, 0)) percent of the marks of '\(word)' in light are not there in dark, so dark clips it or does not show it")
        }
    }
}

/// The contrast of a button or a picture with a name that is drawn with no words. It is held to the minimum for text, as
/// Apple's audit holds it, which is above the 3 to 1 that WCAG 2.2, success criterion 1.4.11, asks of a symbol.
func checkSymbol(_ page: Page, _ element: Element, _ report: Report) {
    guard element.isEnabled, let crop = Picture.crop(page.image, to: page.pixels(element.frame).insetBy(dx: -12, dy: -12)), let picture = Picture(crop) else { return }
    guard let reading = Measure.contrast(of: picture, trimmingEdges: true) else {
        report.leave(page, element.label, "is drawn with no words, on a ground that is not flat or cut by its frame")
        return
    }
    report.count()
    if !reading.undecided.isEmpty {
        report.leave(page, element.label, "has a mark that is part of a letter and that nothing shows to be its ink: \(reading.undecided.map(\.words).joined(separator: "; "))")
    }
    if !reading.passes {
        report.fault(
            page, "Contrast failed", element.label,
            "ink \(number(reading.ink, 3)) on ground \(number(reading.ground, 3)) is \(number(reading.ratio)):1, minimum \(Measure.minimumContrast):1")
    }
}

/// The heights of the lines in `box`, without one that the edge of the box cuts.
func heights(_ page: Page, _ box: CGRect) -> [Measure.Line] {
    guard let crop = Picture.crop(page.image, to: box.insetBy(dx: -4, dy: -10)), let picture = Picture(crop) else { return [] }
    return Measure.lines(of: picture, trimmingEdges: true)
}

/// Whether each word of `small` grew by the time it was read in `large`. Nil when one of them could not be measured.
func growth(of small: [(text: String, box: CGRect)], on first: Page, in large: [(text: String, box: CGRect)], on second: Page) -> (Bool, String)? {
    var slowest: (Bool, String)?
    var worst = Double.infinity
    for word in small where word.text.count > 1 {
        guard let found = large.first(where: { $0.text.lowercased() == word.text.lowercased() }),
            let before = Measure.tallest(heights(first, word.box)), let after = Measure.tallest(heights(second, found.box)), before > 1
        else { continue }
        let bar = Measure.slowestGrowth(of: word.text)
        let allowed = Double(after + 1) / Double(before - 1)
        if allowed / bar < worst {
            worst = allowed / bar
            slowest = (
                allowed >= bar,
                "'\(word.text)' is \(before) px at the default size and \(after) px at the largest, \(number(Double(after) / Double(before)))x, and the slowest of Apple's text styles grows \(number(bar))x"
            )
        }
    }
    return slowest
}

func checkElement(_ element: Element, on page: Page, _ report: Report) {
    if element.label.isEmpty {
        let place = "\(Int(element.frame.minX)), \(Int(element.frame.minY)), \(Int(element.frame.width)) by \(Int(element.frame.height)) points"
        report.fault(page, "Element has no description", element.identifier, "the \(element.kind) at \(place) has no label, so VoiceOver has nothing to say for it")
        return
    }
    let found = page.lines(of: element)
    if element.kind == "image" {
        if found.isEmpty { checkSymbol(page, element, report) }
        return
    }
    guard !Measure.words(element.label).isEmpty else { return }
    guard !found.isEmpty else {
        if element.kind == "text" {
            report.fault(page, "Text cannot be seen", element.label, "no word was read where it is")
        } else {
            checkSymbol(page, element, report)
        }
        return
    }
    report.count()
    if page.drawn.saysMore.contains(element.label) {
        let drawn = found.flatMap { Measure.words(page.lines[$0].text) }
        if !drawn.allSatisfy(Measure.words(element.label).contains) {
            report.fault(page, "Label does not hold the words drawn", element.label, "it draws \(drawn.joined(separator: " "))")
        }
    } else if !Measure.showsWhole(element.label, in: found.map { page.lines[$0].text }) {
        // A second look at the element alone, larger to Vision than on the whole page.
        let alone = Picture.crop(page.image, to: page.pixels(element.frame).insetBy(dx: -24, dy: -6)).flatMap(Measure.recognizedLines(in:)) ?? []
        if !Measure.showsWhole(element.label, in: alone) {
            report.fault(
                page, "Text clipped", element.label,
                "read \((alone.isEmpty ? found.map { page.lines[$0].text } : alone).joined(separator: " / ")), which is not all of its \(Measure.words(element.label).count) words")
        }
    }
}

func checkPage(_ page: Page, _ report: Report) {
    for element in page.drawn.elements { checkElement(element, on: page, report) }
    let exempt = Set(page.drawn.elements.filter { !$0.isEnabled }.flatMap { page.lines(of: $0) })
    for (number, line) in page.lines.enumerated() where !page.isLeft(line) {
        if !page.named.contains(number) { report.count() }
        // WCAG 2.2, success criterion 1.4.3 (https://www.w3.org/WAI/WCAG22/Understanding/contrast-minimum.html, read
        // 2026-12-14): a control that cannot be used now has no contrast requirement.
        if !exempt.contains(number) { checkContrast(page, line, report) }
        // A line that an element names is compared with its label. One that no element names has only itself to go by.
        if !page.named.contains(number), line.text.contains("…") || line.text.contains("...") {
            report.fault(page, "Text clipped", line.text, "it ends in an ellipsis, and no element has a label to compare it with")
        }
    }
}

func checkGrowth(from page: Page, to larger: Page, _ report: Report) {
    func words(_ page: Page, _ numbers: [Int]) -> [(text: String, box: CGRect)] { numbers.flatMap { page.lines[$0].words } }
    for element in page.drawn.elements where !Measure.words(element.label).isEmpty && element.kind != "image" {
        // Another text can lie inside the frame of an element that fills the screen, so only the element's own words count.
        let own = page.drawn.saysMore.contains(element.label) ? nil : Set(Measure.words(element.label))
        let small = words(page, page.lines(of: element)).filter { word in own.map { !$0.isDisjoint(with: Measure.words(word.text)) } ?? true }
        guard !small.isEmpty else { continue }
        let others = larger.drawn.elements.filter { $0.label == element.label }
        // At the largest size the element may be inside a scroll view, where only the picture says what is there.
        let large = others.isEmpty ? words(larger, Array(larger.lines.indices)) : words(larger, others.flatMap { larger.lines(of: $0) })
        guard let (grows, measured) = growth(of: small, on: page, in: large, on: larger) else {
            if !element.isEnabled {
                report.leave(page, element.label, "cannot be used now and is too faint for Vision to read at both sizes")
                continue
            }
            report.fault(page, "Dynamic Type font sizes were not read", element.label, "none of its words was read at both the default size and the largest")
            continue
        }
        if !grows { report.fault(page, "Dynamic Type font sizes are unsupported", element.label, measured) }
    }
    // The words that no element names must still be there at the largest size, and larger.
    let everyWord = words(larger, Array(larger.lines.indices))
    for number in page.lines.indices where !page.named.contains(number) && !page.isLeft(page.lines[number]) {
        let line = page.lines[number]
        guard let (grows, measured) = growth(of: line.words, on: page, in: everyWord, on: larger) else {
            report.fault(page, "Text is gone at the largest size", line.text, "none of its words was read there")
            continue
        }
        if !grows { report.fault(page, "Dynamic Type font sizes are unsupported", line.text, measured) }
    }
}

/// `body` for each item, side by side. The results keep the order of the items.
func sideBySide<Item: Sendable, Result: Sendable>(_ items: [Item], _ body: @Sendable (Item) throws -> Result) throws -> [Result] {
    let found = Mutex<[Int: Swift.Result<Result, any Error>]>([:])
    DispatchQueue.concurrentPerform(iterations: items.count) { index in
        let result = Swift.Result { try body(items[index]) }
        found.withLock { $0[index] = result }
    }
    return try found.withLock { found in try items.indices.map { try found[$0]!.get() } }
}

func main() throws {
    let started = Date()
    let folder = URL(filePath: CommandLine.arguments[1], directoryHint: .isDirectory)
    // Each look was drawn by a process of its own, and each wrote its list last. A look with no list was not drawn.
    let looks = 4
    let drawn = try (0..<looks).flatMap { number in
        try JSONDecoder().decode([Drawn].self, from: Data(contentsOf: folder.appending(path: "look-\(number).json")))
    }
    let screens = Set(drawn.map(\.screen))
    for look in Set(drawn.map(\.look)) where Set(drawn.filter { $0.look == look }.map(\.screen)) != screens {
        throw Failure(description: "not every screen was drawn in \(look)")
    }
    guard !drawn.isEmpty, Set(drawn.map(\.look)).count == looks else { throw Failure(description: "there are not \(looks) looks") }

    let pictures = try sideBySide(drawn) { try Page($0, in: folder) }
    func find(_ page: Page, in pages: [Page], isDark: Bool, isLargest: Bool) -> Page? {
        pages.first { $0.drawn.screen == page.drawn.screen && $0.drawn.isDark == isDark && $0.drawn.isLargest == isLargest }
    }
    // Vision takes longer than everything else here. A dark picture with every element where light has it holds the same
    // words in the same places, so it is measured at the places that were read in light. A word that is not there in dark,
    // or cannot be told from its ground, has no marks at its place, and that is a fault.
    func twin(_ page: Page) -> Page? {
        guard page.drawn.isDark, !page.drawn.elements.isEmpty,
            let light = find(page, in: pictures, isDark: false, isLargest: page.drawn.isLargest),
            light.drawn.elements == page.drawn.elements, light.image.height == page.image.height
        else { return nil }
        return light
    }
    let parts = try pictures.filter { twin($0) == nil }.flatMap { page in try page.slices().map { (page: page, rows: $0) } }
    let read = try sideBySide(parts) { part in (part.page.drawn.picture, try part.page.read(part.rows)) }
    let lines = Dictionary(grouping: read, by: \.0).mapValues { $0.flatMap(\.1) }
    let pages = pictures.map { page in Page(page.drawn, page.image, lines: lines[(twin(page) ?? page).drawn.picture] ?? []) }

    let report = Report()
    let lightOf = Dictionary(pictures.compactMap { page in twin(page).map { (page.drawn.picture, $0.image) } }, uniquingKeysWith: { first, _ in first })
    _ = try sideBySide(pages) { page in
        checkPage(page, report)
        if let light = lightOf[page.drawn.picture] { checkDarkIsWhole(page, light: light, report) }
    }
    let first = pages.filter { !$0.drawn.isDark && !$0.drawn.isLargest }
    let words = Array(Set(first.flatMap { $0.lines.flatMap { $0.words.map(\.text) } }))
    _ = try sideBySide(words) { Measure.slowestGrowth(of: $0) }
    let pairs = try first.map { page in
        guard let larger = find(page, in: pages, isDark: false, isLargest: true) else {
            throw Failure(description: "there is no picture of \(page.drawn.screen) at the largest size")
        }
        return (page, larger)
    }
    _ = try sideBySide(pairs) { checkGrowth(from: $0.0, to: $0.1, report) }
    report.finish(pages: pages.count, seconds: Date().timeIntervalSince(started))
}

do { try main() } catch {
    print("NOT READ: \(error)")
    exit(3)
}
