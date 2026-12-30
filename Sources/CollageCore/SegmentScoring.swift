import AVFoundation
import CoreGraphics
import Vision

/// How good one moment of a clip looks: `score` from 0 (unusable) to 1, at `time` seconds into the clip.
public struct FrameScore: Equatable, Sendable {
    public var time: Double
    public var score: Double

    public init(time: Double, score: Double) {
        self.time = time
        self.score = score
    }
}

/// Samples frames across a clip of `length` seconds and scores each moment. An unreadable clip gives
/// no scores.
public typealias SegmentScorer = @Sendable (_ clip: URL, _ length: Double) async -> [FrameScore]

/// Finds the faces in a decoded, upright frame, as rectangles in unit coordinates (0...1 on both
/// axes). An empty list means no face.
public typealias FaceFinder = @Sendable (CGImage) -> [CGRect]

/// A thin adapter over Vision's face rectangles, which run on the Mac: nothing is sent anywhere.
public enum VisionFaces {
    /// The faces Vision finds in `frame`; none when Vision cannot look.
    public static func find(in frame: CGImage) -> [CGRect] {
        let request = VNDetectFaceRectanglesRequest()
        try? VNImageRequestHandler(cgImage: frame, orientation: .up, options: [:]).perform([request])
        return (request.results ?? []).map(\.boundingBox)
    }
}

/// The segment scorer `compose-reel --draft` uses: frames scored for faces, sharpness and steadiness on
/// the Mac, with Vision for faces and frame-to-frame motion. Nothing is sent anywhere.
public enum VisionSegmentScorer {
    /// Seconds between sampled frames; steadiness compares each frame with the one before.
    static let interval = 0.25
    /// The long edge, in pixels, frames are scored at.
    static let frameSize = 256

    public static func score(_ clip: URL, length: Double,
                             findFaces: @escaping FaceFinder = { VisionFaces.find(in: $0) }) async -> [FrameScore] {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: clip))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: frameSize, height: frameSize)
        let tolerance = CMTime(seconds: interval / 4, preferredTimescale: 600)
        generator.requestedTimeToleranceBefore = tolerance
        generator.requestedTimeToleranceAfter = tolerance

        // Stop short of the end, where there may be no frame to decode.
        let times = stride(from: 0.0, to: max(length - 0.05, 0.01), by: interval)
            .map { CMTime(seconds: $0, preferredTimescale: 600) }
        var frames: [(time: Double, image: CGImage)] = []
        for await result in generator.images(for: times) {
            if let image = try? result.image { frames.append((result.requestedTime.seconds, image)) }
        }
        frames.sort { $0.time < $1.time }
        var previous: CGImage?
        return frames.map { frame in
            defer { previous = frame.image }
            return FrameScore(time: frame.time, score: score(frame.image, after: previous, findFaces: findFaces))
        }
    }

    /// One frame's score: sharpness, lowered when the frame has moved a lot since `previous` (a
    /// shaky or swung camera) and raised when it shows a face. A blank frame scores 0.
    public static func score(_ frame: CGImage, after previous: CGImage? = nil,
                             findFaces: FaceFinder = { VisionFaces.find(in: $0) }) -> Double {
        let hasFace = !findFaces(frame).isEmpty

        var steadiness = 1.0
        if let previous {
            let registration = VNTranslationalImageRegistrationRequest(targetedCGImage: frame, options: [:])
            try? VNImageRequestHandler(cgImage: previous, orientation: .up, options: [:]).perform([registration])
            if let alignment = registration.results?.first {
                let shift = hypot(alignment.alignmentTransform.tx, alignment.alignmentTransform.ty)
                let fraction = Double(shift) / Double(max(frame.width, frame.height))
                // A tenth of the frame in a quarter second is as shaky as it gets.
                steadiness = max(0, 1 - fraction / 0.1)
            }
        }
        return sharpness(frame) * (0.4 + 0.6 * steadiness) * (hasFace ? 1 : 0.7)
    }

    /// From 0 (flat, or blurred) towards 1 (crisp detail): the variance of the Laplacian of the frame's
    /// brightness, squashed into 0...1.
    static func sharpness(_ frame: CGImage) -> Double {
        let width = frame.width, height = frame.height
        guard width >= 3, height >= 3,
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { return 0 }
        context.draw(frame, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let data = context.data else { return 0 }
        let row = context.bytesPerRow
        let pixels = data.assumingMemoryBound(to: UInt8.self)
        var sum = 0.0, sumOfSquares = 0.0
        for y in 1..<(height - 1) {
            for x in 1..<(width - 1) {
                let at = { (dx: Int, dy: Int) in Double(pixels[(y + dy) * row + x + dx]) }
                let laplacian = at(-1, 0) + at(1, 0) + at(0, -1) + at(0, 1) - 4 * at(0, 0)
                sum += laplacian
                sumOfSquares += laplacian * laplacian
            }
        }
        let count = Double((width - 2) * (height - 2))
        let variance = sumOfSquares / count - (sum / count) * (sum / count)
        return variance / (variance + 50)
    }
}
