import AVFoundation
import CollageCore
import CoreGraphics
import Foundation
import ImageIO
import Testing

private func thumbnails(_ line: String) throws -> ThumbnailsRequest {
    guard case .thumbnails(let request) = try PhotosInvocation(line.split(separator: " ").map(String.init))
    else {
        Issue.record("expected a thumbnails command for \(line)")
        throw CancellationError()
    }
    return request
}

/// A 400x200 stored JPEG whose left half is red and right half is blue, with no orientation tag.
private func sidewaysPhoto() throws -> Data {
    let context = CGContext(
        data: nil, width: 400, height: 200, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: 200, height: 200))
    context.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
    context.fill(CGRect(x: 200, y: 0, width: 200, height: 200))
    return try JPEG.encode(context.makeImage()!)
}

/// The (red, blue) channels of the pixel at (x, y), counted from the top left.
private func color(of jpeg: Data, x: Int, y: Int) -> (red: UInt8, blue: UInt8) {
    let image = CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithData(jpeg as CFData, nil)!, 0, nil)!
    let context = CGContext(
        data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
        bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    let pixels = context.data!.assumingMemoryBound(to: UInt8.self)
    let offset = (y * image.width + x) * 4
    return (pixels[offset], pixels[offset + 2])
}

private func pixelSize(of jpeg: Data) -> (width: Int, height: Int) {
    let image = CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithData(jpeg as CFData, nil)!, 0, nil)!
    return (image.width, image.height)
}

/// A 3-second, 30 fps clip stored 400x200 with a 90° clockwise display rotation. Its first and
/// last second are green; the middle second's left half is red and its right half blue.
private func sidewaysClip() async throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    let input = AVAssetWriterInput(
        mediaType: .video,
        outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 400, AVVideoHeightKey: 200,
        ])
    input.transform = CGAffineTransform(rotationAngle: .pi / 2)
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(
        assetWriterInput: input,
        sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 400, kCVPixelBufferHeightKey as String: 200,
        ])
    writer.add(input)
    writer.startWriting()
    writer.startSession(atSourceTime: .zero)
    for frame in 0..<90 {
        while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
        var buffer: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &buffer)
        CVPixelBufferLockBaseAddress(buffer!, [])
        let context = CGContext(
            data: CVPixelBufferGetBaseAddress(buffer!), width: 400, height: 200,
            bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer!),
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue
                | CGBitmapInfo.byteOrder32Little.rawValue)!
        if (30..<60).contains(frame) {
            context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: 200, height: 200))
            context.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
            context.fill(CGRect(x: 200, y: 0, width: 200, height: 200))
        } else {
            context.setFillColor(red: 0, green: 1, blue: 0, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: 400, height: 200))
        }
        CVPixelBufferUnlockBaseAddress(buffer!, [])
        adaptor.append(buffer!, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 30))
    }
    input.markAsFinished()
    await writer.finishWriting()
    return url
}

@Suite struct ThumbnailsTests {
    @Test func parsesIdsSizeAndOutput() throws {
        let request = try thumbnails("thumbnails --ids A1/L0/001,B2/L0/001 --size 256 --output /tmp/previews")
        #expect(request.ids == ["A1/L0/001", "B2/L0/001"])
        #expect(request.size == 256)
        #expect(request.output == URL(fileURLWithPath: "/tmp/previews", isDirectory: true))
    }

    @Test func relativeOutputIsResolvedAgainstTheCallersFolder() throws {
        let tokens = "thumbnails --ids A --output ./previews".split(separator: " ").map(String.init)
        guard
            case .thumbnails(let request) = try PhotosInvocation(
                tokens, workingDirectory: URL(fileURLWithPath: "/Users/me/work", isDirectory: true))
        else {
            Issue.record("expected a thumbnails command")
            return
        }
        #expect(request.output.path == "/Users/me/work/previews")
    }

    @Test func sizeDefaultsTo512AndDuplicateIdsCollapse() throws {
        let request = try thumbnails("thumbnails --output previews --ids B,A,B,A")
        #expect(request.size == 512)
        #expect(request.ids == ["B", "A"])
        #expect(request.output.path.hasSuffix("/previews"))
    }

    @Test(arguments: [
        ("thumbnails --output previews", "Give photo IDs with --ids ID1,ID2."),
        ("thumbnails --ids , --output previews", "Separate photo IDs in --ids with single commas."),
        ("thumbnails --ids A,,B --output previews", "Separate photo IDs in --ids with single commas."),
        ("thumbnails --ids A, --output previews", "Separate photo IDs in --ids with single commas."),
        ("thumbnails --ids A", "Give a folder with --output DIR."),
        ("thumbnails --ids A --output previews --size 0", "Use a whole number from 16 to 2048 for --size."),
        ("thumbnails --ids A --output previews --size 4096", "Use a whole number from 16 to 2048 for --size."),
        ("thumbnails --ids A --output previews --size big", "Use a whole number from 16 to 2048 for --size."),
        ("thumbnails --ids A --output previews --media video", "Use photo or live for --media."),
        ("thumbnails --ids A --output previews --media photo,live", "Use photo or live for --media."),
        (
            "thumbnails --ids A --output previews --count 3",
            "Unknown option --count for photos thumbnails. Run photos --help for usage."
        ),
    ])
    func rejectsInvalidArguments(line: String, expected: String) {
        #expect(message { _ = try thumbnails(line) } == expected)
    }

    @Test func aLivePhotoIsPreviewedFromItsStillUnlessMediaLiveAsksForItsMotion() throws {
        let still = try thumbnails("thumbnails --ids A --output previews")
        #expect(still.media == .photo)
        #expect(still.source(isVideo: false, isLivePhoto: true) == .image)
        #expect(still.source(isVideo: false, isLivePhoto: false) == .image)
        #expect(still.source(isVideo: true, isLivePhoto: false) == .clipMiddleFrame)

        let motion = try thumbnails("thumbnails --ids A --output previews --media live")
        #expect(motion.media == .live)
        #expect(motion.source(isVideo: false, isLivePhoto: true) == .motionMiddleFrame)
        // A still photo and a video are previewed as without it.
        #expect(motion.source(isVideo: false, isLivePhoto: false) == .image)
        #expect(motion.source(isVideo: true, isLivePhoto: false) == .clipMiddleFrame)
        #expect(try thumbnails("thumbnails --ids A --output previews --media photo").media == .photo)
    }

    @Test func previewFileNamesKeepThePhotoIdReadable() {
        let request = ThumbnailsRequest(ids: [], size: 512, output: URL(fileURLWithPath: "/tmp/previews"))
        #expect(
            request.file(for: "6F1C2A9E-0B4D-4E8A-9C3B-1D2E3F405162/L0/001").path
                == "/tmp/previews/6F1C2A9E-0B4D-4E8A-9C3B-1D2E3F405162%2FL0%2F001.jpg")
    }

    @Test func distinctIdsNeverShareAFileEvenOnACaseInsensitiveDisk() {
        let request = ThumbnailsRequest(ids: [], size: 512, output: URL(fileURLWithPath: "/tmp/previews"))
        let ids = ["A/B", "A_B", "A%2FB", "a/b", "../A", ".hidden", "A B", "A:B", "Ä"]
        let names = ids.map { request.file(for: $0).lastPathComponent.lowercased() }
        #expect(Set(names).count == ids.count)
        #expect(ids.allSatisfy { request.file(for: $0).deletingLastPathComponent().path == "/tmp/previews" })
        #expect(names.allSatisfy { !$0.hasPrefix(".") })
    }

    @Test func reportListsEveryIdInRequestOrderWithItsFileOrReason() throws {
        let report = PhotoReport.thumbnails([
            PhotoResult(id: "B/L0/001", outcome: .saved(URL(fileURLWithPath: "/tmp/previews/B%2FL0%2F001.jpg"))),
            PhotoResult(id: "gone", outcome: .failed(.notFound)),
            PhotoResult(id: "cloud", outcome: .failed(.unavailable())),
            PhotoResult(id: "slow", outcome: .failed(.timedOut(.preview))),
        ])
        #expect(
            try report.json() == """
                [{"id":"B/L0/001","path":"/tmp/previews/B%2FL0%2F001.jpg"},\
                {"error":"not_found","id":"gone","message":"No photo has this ID, or Photo Collage has only limited \
                access to it. Use an ID printed by photos search."},\
                {"error":"unavailable","id":"cloud","message":"The photo could not be loaded. Check iCloud Photos and \
                the network connection, then try again."},\
                {"error":"timed_out","id":"slow","message":"The download from iCloud made no progress for 30 seconds, \
                so it was stopped. Check the network and iCloud Photos, then try again or choose another photo."}]
                """)
        #expect(report.failureMessage == nil)
    }

    @Test func nothingWrittenIsAFailureWithAnActionableMessage() {
        let unknown = PhotoReport.thumbnails([
            PhotoResult(id: "x", outcome: .failed(.notFound)),
            PhotoResult(id: "y", outcome: .failed(.notFound)),
        ])
        #expect(
            unknown.failureMessage == "No preview was written. No photo has this ID, or Photo Collage has "
                + "only limited access to it. Use an ID printed by photos search.")
        let unwritable = PhotoReport.thumbnails([PhotoResult(id: "x", outcome: .failed(.outputFailed))])
        #expect(
            unwritable.failureMessage
                == "No preview was written. Could not write to the --output folder. Check that it is writable.")
        let mixed = PhotoReport.thumbnails([
            PhotoResult(id: "x", outcome: .failed(.notFound)),
            PhotoResult(id: "y", outcome: .failed(.unavailable())),
        ])
        #expect(mixed.failureMessage == "No preview was written. See the JSON output for each ID's reason.")
    }

    @Test func previewFitsTheSizeAndKeepsItsShape() throws {
        let request = ThumbnailsRequest(ids: [], size: 100, output: URL(fileURLWithPath: "/tmp"))
        let preview = try request.preview(of: sidewaysPhoto(), orientation: .up)
        #expect(pixelSize(of: preview) == (100, 50))
        #expect(color(of: preview, x: 10, y: 25).red > 200)
        #expect(color(of: preview, x: 90, y: 25).blue > 200)
    }

    @Test func previewIsTurnedUpright() throws {
        let request = ThumbnailsRequest(ids: [], size: 100, output: URL(fileURLWithPath: "/tmp"))
        // .right: the stored image must turn 90° clockwise to display, bringing its left (red) edge to the top.
        let preview = try request.preview(of: sidewaysPhoto(), orientation: .right)
        #expect(pixelSize(of: preview) == (50, 100))
        #expect(color(of: preview, x: 25, y: 10).red > 200)
        #expect(color(of: preview, x: 25, y: 90).blue > 200)
    }

    @Test func smallPhotosAreNotEnlarged() throws {
        let request = ThumbnailsRequest(ids: [], size: 2048, output: URL(fileURLWithPath: "/tmp"))
        #expect(pixelSize(of: try request.preview(of: sidewaysPhoto(), orientation: .up)) == (400, 200))
    }

    @Test func clipPreviewIsTheMiddleFrameUprightWithinTheSize() async throws {
        let clip = try await sidewaysClip()
        defer { try? FileManager.default.removeItem(at: clip) }
        let request = ThumbnailsRequest(ids: [], size: 100, output: URL(fileURLWithPath: "/tmp"))
        let preview = try await request.middleFrame(of: AVURLAsset(url: clip))
        // Turned upright: the stored left (red) edge is at the top, the right (blue) at the bottom.
        #expect(pixelSize(of: preview) == (50, 100))
        #expect(color(of: preview, x: 25, y: 10).red > 200)
        #expect(color(of: preview, x: 25, y: 90).blue > 200)
    }

    @Test func smallClipsAreNotEnlarged() async throws {
        let clip = try await sidewaysClip()
        defer { try? FileManager.default.removeItem(at: clip) }
        let request = ThumbnailsRequest(ids: [], size: 2048, output: URL(fileURLWithPath: "/tmp"))
        #expect(pixelSize(of: try await request.middleFrame(of: AVURLAsset(url: clip))) == (200, 400))
    }

    @Test func undecodableDataIsRejected() {
        let request = ThumbnailsRequest(ids: [], size: 512, output: URL(fileURLWithPath: "/tmp"))
        #expect(throws: (any Error).self) { try request.preview(of: Data("not an image".utf8), orientation: .up) }
    }
}
