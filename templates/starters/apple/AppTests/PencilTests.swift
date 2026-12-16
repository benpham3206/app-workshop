#if MODULE_PENCIL
import Foundation
import PencilKit
import Testing

@testable import {{TEST_HOST_NAME}}

/// A drawing, made without a canvas: lines of ten points, one under the other.
private enum Ink {
    static func lines(_ count: Int) -> PKDrawing {
        PKDrawing(
            strokes: (0..<count).map { row in
                let controls = (0..<10).map { index in
                    PKStrokePoint(
                        location: CGPoint(x: Double(index) * 6, y: Double(row) * 20 + 10), timeOffset: Double(index) * 0.01,
                        size: CGSize(width: 4, height: 4), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
                }
                return PKStroke(
                    ink: PKInk(.pen, color: .black), path: PKStrokePath(controlPoints: controls, creationDate: Date(timeIntervalSince1970: 0)))
            })
    }
}

/// What a person would lose or leak if it broke. The rules that decide it run on their own in `tests/pencil`.
@Suite(.needsAnUnlockedScreen)
struct PencilTests {
    private let storage = Storage(support: .temporaryDirectory.appending(path: "drawing-\(UUID().uuidString)"), suite: "drawing-\(UUID().uuidString)")
    private let shelf: AttachmentShelf
    private let entry = UUID()

    init() {
        shelf = AttachmentShelf(storage: storage)
    }

    private func session(opening attachment: EntryAttachment? = nil, supported: Int = DrawingContent.supportedVersion) -> DrawingSession {
        DrawingSession(entry: entry, opening: attachment, shelf: shelf, defaultTitle: "Drawing", supported: supported)
    }

    private func afterRelaunch() -> [EntryAttachment] {
        let next = AttachmentShelf(storage: storage)
        next.follow(FirstTask())
        next.load(entry)
        return next.attachments(of: entry)
    }

    private func strokes(in attachment: EntryAttachment?) -> Int? {
        attachment.flatMap { try? Data(contentsOf: $0.content) }.flatMap { try? PKDrawing(data: $0) }?.strokes.count
    }

    @Test func aDrawingIsWrittenWhenTheAppLeavesTheScreenAndOpensAgainWhereItWas() async throws {
        let first = session()
        first.changed(Ink.lines(2))
        first.leave()
        await first.finished()

        let found = afterRelaunch()
        #expect(found.count == 1 && strokes(in: found.first) == 2)

        let second = session(opening: first.attachment)
        await second.read()
        #expect(second.phase == .ready && second.access == .edit && second.drawing.strokes.count == 2)
        second.changed(Ink.lines(4))
        second.leave()
        await second.finished()
        #expect(afterRelaunch().count == 1 && strokes(in: afterRelaunch().first) == 4, "one drawing, written over")
    }

    @Test func aDrawingNobodyDrewOnLeavesNothingOnTheResult() async {
        let open = session()
        open.leave()
        await open.finished()

        #expect(afterRelaunch().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: storage.url(Store.attachments.folder!).path(percentEncoded: false)))
    }

    @Test func aDrawingFromNewerInksOpensToLookAtAndTheFileIsNeverChanged() async throws {
        let first = session()
        first.changed(Ink.lines(2))
        first.leave()
        await first.finished()
        let attachment = try #require(first.attachment)
        let before = try Data(contentsOf: attachment.content)

        // A device whose PencilKit knows no content version at all stands in for one that does not know the inks.
        let newer = session(opening: attachment, supported: 0)
        await newer.read()
        #expect(newer.access == .lookOnly)
        #expect(newer.drawing.strokes.count == 2, "it can be looked at")
        newer.changed(Ink.lines(9))
        newer.leave()
        newer.commitTitle()
        await newer.finished()

        #expect(try Data(contentsOf: attachment.content) == before)
    }
}
#endif
