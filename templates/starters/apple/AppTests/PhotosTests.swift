#if MODULE_PHOTOS
import AVFoundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import {{TEST_HOST_NAME}}

/// A picture and a video lose the place they were taken before the app keeps them, because the stored file is what Share, a
/// drag, and an export send.
struct PhotosTests {
    private let folder = URL.temporaryDirectory.appending(path: "photos-\(UUID().uuidString)")

    init() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private func square() throws -> CGImage {
        let context = try #require(
            CGContext(
                data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue))
        return try #require(context.makeImage())
    }

    @Test func aKeptPictureOrVideoDoesNotSayWhereItWasTaken() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        for type in [UTType.jpeg, .heic] { try await pictureLosesItsPlace(type) }
        try await videoLosesItsPlace()
    }

    private func pictureLosesItsPlace(_ type: UTType) async throws {
        let file = folder.appending(path: UUID().uuidString)
        let place = [kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 37.7, kCGImagePropertyGPSLatitudeRef: "N"]]
        let destination = try #require(CGImageDestinationCreateWithURL(file as CFURL, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try square(), place as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))
        #expect(PhotoLocation.has(in: file), "the test's picture has a place to lose")

        try await PhotoLocation.remove(from: file)

        #expect(!PhotoLocation.has(in: file))
        let kept = try #require(CGImageSourceCreateWithURL(file as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
        #expect(kept.width == 64)
    }

    private func videoLosesItsPlace() async throws {
        let file = folder.appending(path: UUID().uuidString)
        let writer = try AVAssetWriter(outputURL: file, fileType: .mov)
        let place = AVMutableMetadataItem()
        place.identifier = .quickTimeMetadataLocationISO6709
        place.dataType = kCMMetadataDataType_QuickTimeMetadataLocation_ISO6709 as String
        place.value = "+37.7749-122.4194/" as NSString
        writer.metadata = [place]
        let input = AVAssetWriterInput(
            mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 64, AVVideoHeightKey: 64])
        let frames = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input)
        writer.add(input)
        #expect(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, 64, 64, kCVPixelFormatType_32BGRA, nil, &buffer)
        #expect(frames.append(try #require(buffer), withPresentationTime: .zero))
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: 1, timescale: 30))
        await writer.finishWriting()
        #expect(try await PhotoLocation.has(in: try PhotoLocation.open(file)), "the test's video has a place to lose")

        try await PhotoLocation.remove(from: file)

        let kept = try PhotoLocation.open(file)
        #expect(try await !PhotoLocation.has(in: kept))
        #expect(try await kept.load(.tracks).count == 1)
    }
}
#endif
