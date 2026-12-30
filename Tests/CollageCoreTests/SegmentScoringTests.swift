import CollageCore
import CoreGraphics
import CoreImage
import Foundation
import Testing

/// A 256x256 frame of grey blocks in a fixed pseudo-random pattern, so it has detail everywhere and
/// no repeat that a shift could line up with. `shift` moves the pattern right by that many pixels.
private func texture(shift: Int = 0) throws -> CGImage {
    let size = 256, block = 8
    let context = try #require(CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                                         space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                         bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    var seed: UInt64 = 42
    for row in stride(from: -block * 8, to: size + block * 8, by: block) {
        for column in stride(from: -block * 8, to: size + block * 8, by: block) {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            let grey = CGFloat(seed >> 56) / 255
            context.setFillColor(red: grey, green: grey, blue: grey, alpha: 1)
            context.fill(CGRect(x: column + shift, y: row, width: block, height: block))
        }
    }
    return try #require(context.makeImage())
}

private func blurred(_ image: CGImage, radius: Double) throws -> CGImage {
    let input = CIImage(cgImage: image)
    let output = input.clampedToExtent().applyingGaussianBlur(sigma: radius).cropped(to: input.extent)
    return try #require(CIContext().createCGImage(output, from: input.extent))
}

private func plain() throws -> CGImage {
    let context = try #require(CGContext(data: nil, width: 256, height: 256, bitsPerComponent: 8, bytesPerRow: 0,
                                         space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                         bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    context.setFillColor(red: 0.5, green: 0.5, blue: 0.5, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: 256, height: 256))
    return try #require(context.makeImage())
}

/// The colour at the middle of a frame.
private func middle(of frame: CGImage) -> RGB {
    var pixel = [UInt8](repeating: 0, count: 4)
    let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    context?.draw(frame, in: CGRect(x: -CGFloat(frame.width) / 2, y: -CGFloat(frame.height) / 2,
                                    width: CGFloat(frame.width), height: CGFloat(frame.height)))
    return RGB(red: Int(pixel[0]), green: Int(pixel[1]), blue: Int(pixel[2]))
}

@Suite struct SegmentScoringTests {
    /// Vision blocks its thread while it works, so run it on a thread of its own, never one of the
    /// Swift concurrency pool's threads that the other tests need.
    private func scoreOnOwnThread(_ frame: CGImage, after previous: CGImage? = nil,
                                  findFaces: FaceFinder? = nil) async -> Double {
        nonisolated(unsafe) let frame = frame, previous = previous
        return await withCheckedContinuation { continuation in
            Thread {
                let score = findFaces.map { VisionSegmentScorer.score(frame, after: previous, findFaces: $0) }
                    ?? VisionSegmentScorer.score(frame, after: previous)
                continuation.resume(returning: score)
            }.start()
        }
    }

    /// A face finder that always reports one face in the middle of the frame.
    private let oneFace: FaceFinder = { _ in [CGRect(x: 0.4, y: 0.4, width: 0.2, height: 0.2)] }
    /// A face finder that never reports a face.
    private let noFaces: FaceFinder = { _ in [] }

    @Test func aFrameWithAReportedFaceOutscoresTheSameFrameWithoutOne() async throws {
        let withFace = await scoreOnOwnThread(try texture(), findFaces: oneFace)
        let without = await scoreOnOwnThread(try texture(), findFaces: noFaces)
        #expect(withFace > without, "with a face \(withFace), without \(without)")
    }

    /// A frame without a face keeps 0.7 of the score it would have with one, however sharp or steady
    /// it is: the face weight multiplies sharpness and steadiness rather than adding to them.
    @Test func aMissingFaceTakesTheSameShareOffSharpBlurredAndShakyFrames() async throws {
        let pairs: [(name: String, frame: CGImage, previous: CGImage?)] = [
            ("sharp", try texture(), nil),
            ("blurred", try blurred(try texture(), radius: 6), nil),
            ("shaky", try texture(shift: 24), try texture()),
        ]
        for pair in pairs {
            let withFace = await scoreOnOwnThread(pair.frame, after: pair.previous, findFaces: oneFace)
            let without = await scoreOnOwnThread(pair.frame, after: pair.previous, findFaces: noFaces)
            #expect(withFace > 0, "\(pair.name)")
            #expect(abs(without / withFace - 0.7) < 1e-9, "\(pair.name): with \(withFace), without \(without)")
        }
    }

    @Test func aClipIsScoredWithTheFaceFinderItIsGiven() async throws {
        let clip = FileManager.default.temporaryDirectory.appendingPathComponent("faces-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: clip) }
        // Green in the middle for the first second, red after it.
        try await SyntheticClip.write(to: clip, width: 320, height: 180, seconds: 2, bands: [.red, .green, .blue],
                                      scenes: [(from: 1, bands: [.blue, .red, .green])], tone: false)
        // Faces only in the second scene: the finder sees frames, so it tells them by their middle.
        let secondScene: FaceFinder = { frame in
            middle(of: frame).matches(.red) ? [CGRect(x: 0.4, y: 0.4, width: 0.2, height: 0.2)] : []
        }
        let plain = await VisionSegmentScorer.score(clip, length: 2, findFaces: noFaces)
        let faced = await VisionSegmentScorer.score(clip, length: 2, findFaces: secondScene)
        #expect(plain.map(\.time) == faced.map(\.time))
        for (without, with) in zip(plain, faced) where with.time < 0.9 {
            #expect(with.score == without.score, "at \(with.time)")
        }
        let later = zip(plain, faced).filter { $0.1.time > 1.1 }
        #expect(!later.isEmpty)
        for (without, with) in later {
            #expect(with.score > without.score, "at \(with.time): with \(with.score), without \(without.score)")
        }
    }

    @Test func aSharpFrameScoresHigherThanTheSameFrameBlurred() async throws {
        let sharp = await scoreOnOwnThread(try texture())
        let soft = await scoreOnOwnThread(try blurred(try texture(), radius: 6))
        #expect(sharp > 0.5, "sharp \(sharp)")
        #expect(soft < sharp / 2, "sharp \(sharp), blurred \(soft)")
    }

    @Test func aFrameThatMovedALotSinceTheOneBeforeScoresLowerThanASteadyOne() async throws {
        let steady = await scoreOnOwnThread(try texture(), after: try texture())
        let shaky = await scoreOnOwnThread(try texture(shift: 24), after: try texture())
        #expect(shaky < steady * 0.75, "steady \(steady), shaky \(shaky)")
    }

    @Test func aBlankFrameHasNothingWorthPlaying() async throws {
        #expect(await scoreOnOwnThread(try plain()) < 0.05)
    }

    @Test func aClipIsScoredAtMomentsAcrossItsLength() async throws {
        let clip = FileManager.default.temporaryDirectory.appendingPathComponent("scoring-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: clip) }
        try await SyntheticClip.write(to: clip, width: 320, height: 180, seconds: 2, bands: [.red, .green, .blue],
                                      tone: false)
        let scores = await VisionSegmentScorer.score(clip, length: 2)
        #expect(scores.count >= 6, "\(scores)")
        #expect(scores.first!.time < 0.1 && scores.last!.time > 1.5 && scores.last!.time < 2)
        #expect(scores.map(\.time) == scores.map(\.time).sorted())
        #expect(scores.allSatisfy { (0...1).contains($0.score) })

        #expect(await VisionSegmentScorer.score(clip.appendingPathExtension("missing"), length: 2).isEmpty)
    }
}
