// The rules of the photos and scans modules that need no screen, run on the Mac with the files the app is built from.
// tests/generation/test_photos_scans.py compiles them with this file and runs it. Each line it prints is `ok name` or
// `FAIL name: why`. Seven checks, each for a way a person would lose a picture, a video, or their privacy, or be locked out.
// The three faults in tests/generation/mutants-swift.json each have to turn one of them into a FAIL.

import CoreGraphics
import Foundation
import ImageIO
import PDFKit
import Synchronization
import UniformTypeIdentifiers

struct Failed: Error, CustomStringConvertible {
    let description: String
}

func expect(_ condition: Bool, _ why: @autoclosure () -> String) throws {
    if !condition { throw Failed(description: why()) }
}

var checks: [(name: String, body: () async throws -> Void)] = []

func check(_ name: String, _ body: @escaping () async throws -> Void) {
    checks.append((name, body))
}

// MARK: Fixtures

/// A folder of its own under the temporary folder, which the caller removes.
func scratch() throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appending(path: "photos-scans-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
}

func picture(red: CGFloat, width: Int = 600, height: Int = 800) -> CGImage {
    let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    context.setFillColor(CGColor(red: red, green: 0.6, blue: 0.9, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    return context.makeImage()!
}

/// A reader that gives the lines of one page for each call, in order, as Vision would for three pages.
final class PagesReader: TextReader, @unchecked Sendable {
    private let pages: Mutex<[[RecognizedLine]]>
    init(_ pages: [[RecognizedLine]]) { self.pages = Mutex(pages) }
    func lines(in image: CGImage) async throws -> [RecognizedLine] {
        pages.withLock { $0.isEmpty ? [] : $0.removeFirst() }
    }
}

func write(_ image: CGImage, as type: UTType, gps: Bool, to url: URL) throws {
    let destination = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil)!
    var properties: [CFString: Any] = [kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2026:12:15 14:30:05"]]
    if gps {
        properties[kCGImagePropertyGPSDictionary] = [
            kCGImagePropertyGPSLatitude: 37.33, kCGImagePropertyGPSLatitudeRef: "N",
            kCGImagePropertyGPSLongitude: 122.03, kCGImagePropertyGPSLongitudeRef: "W",
        ]
    }
    CGImageDestinationAddImage(destination, image, properties as CFDictionary)
    try expect(CGImageDestinationFinalize(destination), "the fixture picture was not written")
}

// MARK: Several at once

check("one-that-fails-among-several-leaves-the-others") {
    var tried: [Int] = []
    let report = await Intake.run(count: 4) { index in
        tried.append(index)
        if index == 1 { throw CocoaError(.fileReadCorruptFile) }
    }
    try expect(tried == [0, 1, 2, 3], "every item was tried in order: \(tried)")
    try expect(report == Intake.Report(added: 3, failed: 1, untried: 0), "three added and one failed: \(report)")
}

// MARK: The camera

final class Log {
    var events: [String] = []
    var camera = DeviceAccess.notDetermined
    var microphone = DeviceAccess.notDetermined
    var allowsCamera = true
    var allowsMicrophone = true
    var hasCamera = true
    var namesMicrophone = true

    func access() -> CameraAccess {
        CameraAccess(
            CameraAccess.Source(
                hasCamera: { self.hasCamera }, isCameraNamed: { true },
                camera: { self.camera },
                askCamera: {
                    self.events.append("asked the camera")
                    return self.allowsCamera
                },
                isMicrophoneNamed: { self.namesMicrophone }, microphone: { self.microphone },
                askMicrophone: {
                    self.events.append("asked the microphone")
                    return self.allowsMicrophone
                },
                chosen: { self.events.append("chosen") }))
    }
}

check("the-camera-is-asked-only-when-it-is-chosen") {
    let log = Log()
    let access = log.access()
    _ = access.isOffered
    _ = access.recordsSound
    await Task.yield()
    try expect(log.events.isEmpty, "building the menu asks nothing: \(log.events)")
    let outcome = await access.choose()
    try expect(outcome == .ready(withSound: false), "allowed: \(outcome)")
    try expect(log.events == ["chosen", "asked the camera"], "chosen first, then asked once: \(log.events)")
}

check("a-no-to-the-microphone-still-records-without-sound") {
    let log = Log()
    log.camera = .authorized
    log.allowsMicrophone = false
    let said = await log.access().choose(needsSound: true)
    try expect(said == .ready(withSound: false), "a no to the microphone still records: \(said)")
    try expect(log.events == ["chosen", "asked the microphone"], "it asked once: \(log.events)")
}

// MARK: Files that arrive

func inode(_ url: URL) throws -> Int {
    let attributes = try FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false))
    return attributes[.systemFileNumber] as? Int ?? -1
}

check("a-video-that-arrives-is-moved-and-never-read-whole") {
    let folder = try scratch()
    defer { try? FileManager.default.removeItem(at: folder) }
    let video = folder.appending(path: "clip.mov")
    try Data(count: 32_000_000).write(to: video)
    let before = try inode(video)

    let taken = try Staging.take(video, isOriginal: false, name: "clip.mov", type: .quickTimeMovie, into: folder.appending(path: "Incoming"))

    try expect(try inode(taken.url) == before, "the very file was moved: a file made again has another number")
    try expect(!FileManager.default.fileExists(atPath: video.path(percentEncoded: false)), "it is not left where it was")
    try expect(taken.name == "clip.mov" && taken.type == .quickTimeMovie, "it keeps its name and type")
}

check("a-file-that-is-the-persons-own-stays-where-it-is") {
    let folder = try scratch()
    defer { try? FileManager.default.removeItem(at: folder) }
    let original = folder.appending(path: "Taxes.pdf")
    try Data("the person's file".utf8).write(to: original)

    let taken = try Staging.take(original, isOriginal: true, name: "Taxes.pdf", type: .pdf, into: folder.appending(path: "Incoming"))

    try expect(try Data(contentsOf: original) == Data("the person's file".utf8), "the original is where it was, as it was")
    try expect(try Data(contentsOf: taken.url) == Data("the person's file".utf8), "the copy is whole")
    try expect(taken.url != original, "the app has a copy of its own")
}

// MARK: Where a picture was taken

check("a-picture-keeps-everything-but-where-it-was-taken") {
    let folder = try scratch()
    defer { try? FileManager.default.removeItem(at: folder) }
    for (name, type) in [("a.jpg", UTType.jpeg), ("b.heic", UTType.heic), ("c.png", UTType.png)] {
        let file = folder.appending(path: name)
        try write(picture(red: 0.3, width: 320, height: 240), as: type, gps: true, to: file)
        try expect(PhotoLocation.has(in: file), "\(name): the fixture has a place")

        try PhotoLocation.remove(from: file)

        try expect(!PhotoLocation.has(in: file), "\(name): the place is gone")
        let source = CGImageSourceCreateWithURL(file as CFURL, nil)!
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as! [CFString: Any]
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any]
        try expect(exif?[kCGImagePropertyExifDateTimeOriginal] as? String == "2026:12:15 14:30:05", "\(name): the date it was taken stays")
        try expect(properties[kCGImagePropertyPixelWidth] as? Int == 320, "\(name): the picture is the same size")
    }
    // A file with no place is not rewritten, so a plain picture cannot be harmed by this step.
    let plain = folder.appending(path: "plain.jpg")
    try write(picture(red: 0.5, width: 100, height: 100), as: .jpeg, gps: false, to: plain)
    let before = try Data(contentsOf: plain)
    let number = try inode(plain)
    try PhotoLocation.remove(from: plain)
    try expect(try Data(contentsOf: plain) == before && (try inode(plain)) == number, "a file with no place is left as it is")
}

// MARK: The scan

let receipt: [[RecognizedLine]] = [
    [RecognizedLine(text: "Invoice 4821", box: CGRect(x: 0.1, y: 0.85, width: 0.5, height: 0.04)),
     RecognizedLine(text: "Total 62.40", box: CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.04))],
    [RecognizedLine(text: "Receipt from Dewdrop Cafe", box: CGRect(x: 0.1, y: 0.5, width: 0.8, height: 0.05))],
    [RecognizedLine(text: "Warranty ends 2029", box: CGRect(x: 0.2, y: 0.6, width: 0.6, height: 0.05))],
]

func scanned(_ pages: [[RecognizedLine]]) async throws -> PDFDocument {
    let images = (0..<pages.count).map { picture(red: CGFloat($0) * 0.3) }
    let read = try await ScanPDF.read(images, with: PagesReader(pages))
    let data = try ScanPDF.make(pages: read, title: "Dewdrop")
    return try {
        guard let document = PDFDocument(data: data) else { throw Failed(description: "the PDF does not open") }
        return document
    }()
}

func page(of word: String, in document: PDFDocument) -> Int? {
    document.findString(word, withOptions: .caseInsensitive).first?.pages.first.map { document.index(for: $0) }
}

check("three-scanned-pages-make-one-pdf-whose-words-a-search-finds") {
    let document = try await scanned(receipt)
    try expect(document.pageCount == 3, "three pages: \(document.pageCount)")
    try expect(page(of: "4821", in: document) == 0, "an invoice number on the first page")
    try expect(page(of: "dewdrop", in: document) == 1, "a name on the second page")
    try expect(page(of: "WARRANTY", in: document) == 2, "a word on the third page, in any case")
    try expect(page(of: "unicorn", in: document) == nil, "a word that is not there is not found")
    try expect(document.string?.contains("Total 62.40") == true, "the text can be copied")
}

// MARK: Run

let wanted = Set(CommandLine.arguments.dropFirst())
let unknown = wanted.subtracting(checks.map(\.name))
if !unknown.isEmpty {
    print("FAIL unknown: \(unknown.sorted())")
    exit(2)
}
var anyFailed = false
for (name, body) in checks where wanted.isEmpty || wanted.contains(name) {
    do {
        try await body()
        print("ok \(name)")
    } catch {
        print("FAIL \(name): \(error)")
        anyFailed = true
    }
}
exit(anyFailed ? 1 : 0)
