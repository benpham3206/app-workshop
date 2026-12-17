#if MODULE_SCANS
import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision

/// One line of text found on a page, and where. The box is in the page's own fractions, from 0 to 1, with its origin at the
/// lower left, which is how Vision gives it and how a PDF page counts.
nonisolated struct RecognizedLine: Sendable, Equatable {
    let text: String
    let box: CGRect
}

/// One scanned page: its picture, and the text read from it.
nonisolated struct ScannedPage: Sendable {
    let image: CGImage
    let lines: [RecognizedLine]
}

/// Reads the text on a picture. The scan uses Vision on the device, and a test uses a reader that answers at once.
nonisolated protocol TextReader: Sendable {
    func lines(in image: CGImage) async throws -> [RecognizedLine]
}

/// Vision's text recognition. It runs on the device, and the picture does not leave it.
nonisolated struct VisionTextReader: TextReader {
    func lines(in image: CGImage) async throws -> [RecognizedLine] {
        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        let found = try await request.perform(on: image)
        return found.compactMap { observation in
            guard let text = observation.topCandidates(1).first?.string, !text.isEmpty else { return nil }
            return RecognizedLine(text: text, box: observation.boundingBox.cgRect)
        }
    }
}

/// A PDF made from scanned pages, with the text of each page under its picture, so a search finds it and a person can
/// select and copy it.
nonisolated enum ScanPDF {
    /// The long side of a page, in points. A4's height. The page keeps the picture's shape.
    static let longSide: CGFloat = 842
    /// The quality of the JPEG inside the PDF. The picture keeps all its pixels, so this sets the file's size, and a page's size in bytes has not been measured on a real scan.
    static let quality: CGFloat = 0.8

    enum Failure: Error {
        case noPages
        case notWritten
    }

    /// Reads each page with `reader`, one after another, and stops at once when the task is cancelled.
    static func read(_ images: [CGImage], with reader: any TextReader, onPage: (Int) -> Void = { _ in }) async throws -> [ScannedPage] {
        var pages: [ScannedPage] = []
        for (index, image) in images.enumerated() {
            try Task.checkCancellation()
            pages.append(ScannedPage(image: image, lines: try await reader.lines(in: image)))
            onPage(index + 1)
        }
        return pages
    }

    /// The PDF. Each page is its picture, with its lines drawn invisibly over it.
    static func make(pages: [ScannedPage], title: String? = nil) throws -> Data {
        guard !pages.isEmpty else { throw Failure.noPages }
        let data = NSMutableData()
        var info: [CFString: Any] = [:]
        if let title, !title.isEmpty { info[kCGPDFContextTitle] = title }
        guard let consumer = CGDataConsumer(data: data), let context = CGContext(consumer: consumer, mediaBox: nil, info as CFDictionary) else {
            throw Failure.notWritten
        }
        for page in pages {
            let size = pageSize(of: page.image)
            var box = CGRect(origin: .zero, size: size)
            let attributes = [kCGPDFContextMediaBox as String: Data(bytes: &box, count: MemoryLayout<CGRect>.size)] as CFDictionary
            context.beginPDFPage(attributes)
            context.draw(embeddable(page.image), in: box)
            context.setTextDrawingMode(.invisible)
            for line in page.lines { draw(line, in: context, on: size) }
            context.endPDFPage()
        }
        context.closePDF()
        return data as Data
    }

    /// The name a scan is kept under: the title the document camera gave it, or `Scan 2026-12-15 14.30.05`, and always the end
    /// of a PDF. A title with a dot in it, such as `Lease v1.2`, is still a title and not a name with an end.
    static func fileName(
        title: String?, date: Date, timeZone: TimeZone = .current,
        word: String = String(
            localized: "Scan", comment: "The start of the name of a scanned document that came with no title, such as 'Scan 2026-12-15 14.30.05'.")
    ) -> String {
        let trimmed = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let stem = trimmed.isEmpty ? word + " " + IncomingName.stamp(date, in: timeZone) : trimmed
        return stem.lowercased().hasSuffix(".pdf") ? stem : stem + ".pdf"
    }

    /// The size of a page for a picture of this shape.
    static func pageSize(of image: CGImage) -> CGSize {
        let width = CGFloat(image.width)
        let height = CGFloat(image.height)
        let scale = longSide / max(width, height, 1)
        return CGSize(width: (width * scale).rounded(), height: (height * scale).rounded())
    }

    /// A line's text, as wide as the line was on the page, so a selection covers the words it should. The text is not
    /// painted, so the picture is all a person sees.
    private static func draw(_ line: RecognizedLine, in context: CGContext, on page: CGSize) {
        let box = CGRect(
            x: line.box.minX * page.width, y: line.box.minY * page.height, width: line.box.width * page.width, height: line.box.height * page.height)
        guard box.width > 0, box.height > 0 else { return }
        let measuring = CTLineCreateWithAttributedString(
            NSAttributedString(string: line.text, attributes: [.font: CTFontCreateWithName("Helvetica" as CFString, 12, nil)]))
        let natural = CTLineGetTypographicBounds(measuring, nil, nil, nil)
        guard natural > 0 else { return }
        // Fit the width of the line, and never taller than the line is.
        let size = max(1, min(12 * box.width / natural, box.height * 1.5))
        let fitted = CTLineCreateWithAttributedString(
            NSAttributedString(string: line.text, attributes: [.font: CTFontCreateWithName("Helvetica" as CFString, size, nil)]))
        context.textPosition = CGPoint(x: box.minX, y: box.minY + box.height * 0.2)
        CTLineDraw(fitted, context)
    }

    /// The picture as a JPEG the PDF holds as it is. A PDF that draws a picture from raw pixels holds the pixels, which for
    /// a page from the camera is many megabytes.
    private static func embeddable(_ image: CGImage) -> CGImage {
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil) else { return image }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(destination), let provider = CGDataProvider(data: output) else { return image }
        return CGImage(jpegDataProviderSource: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) ?? image
    }
}
#endif
