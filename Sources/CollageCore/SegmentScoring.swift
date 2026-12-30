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

    /// The unusable threshold: a clip whose best stretch scores below this, on average, has nothing
    /// worth playing and is left out of the reel. 0.05 sits just above what a blank or fully blurred
    /// frame scores (a flat grey frame comes out under it), so only footage with next to no detail
    /// falls under it; dim or soft but watchable seconds stay in, and lose to better ones on rank.
    public static let unusable = 0.05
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

    // A frame's score is
    //
    //     sharpness × (1 − steadinessWeight + steadinessWeight × steadiness) × (face ? 1 : 1 − faceWeight)
    //
    // Each part is 0...1, so the score is too. The parts multiply rather than add: a blurred frame
    // stays poor however steady it is or whoever is in it, and a missing face or a shake takes the
    // same share off every frame.

    /// The sharpness scale: the Laplacian variance at which sharpness is one half. Sharpness is
    /// `variance / (variance + sharpnessScale)`, so it rises steeply through soft frames and levels
    /// off towards 1 for crisp ones. At 50, a detailed frame at `frameSize` scores above a half and the
    /// same frame under a few pixels of blur less than half of that. A first guess, to be tuned on
    /// real footage.
    static let sharpnessScale = 50.0
    /// The shake limit: how far a frame may move since the one before, as a fraction of its long
    /// edge, before steadiness reaches 0. A tenth of the frame in `interval` (a quarter second) is a
    /// swung camera rather than a pan; steadiness falls linearly from 1 (still) to 0 at this limit.
    static let shakeLimit = 0.1
    /// How much of a frame's score steadiness controls: a frame at the shake limit keeps
    /// 1 − 0.6 = 0.4 of its score. Not 0, because a moving camera often catches the moment worth
    /// keeping, but enough that a steady second of the same scene wins.
    static let steadinessWeight = 0.6
    /// The face weight: the share of a frame's score a face is worth. A frame without one keeps
    /// 1 − 0.3 = 0.7 of the score it would have with one. Enough that seconds with people beat empty
    /// ones of the same quality, not so much that a blurred face beats a sharp landscape.
    static let faceWeight = 0.3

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

    /// One frame's score (the formula above): sharpness, lowered when the frame has moved a lot since `previous` (a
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
                steadiness = max(0, 1 - fraction / shakeLimit)
            }
        }
        return sharpness(frame) * (1 - steadinessWeight + steadinessWeight * steadiness) * (hasFace ? 1 : 1 - faceWeight)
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
        return variance / (variance + sharpnessScale)
    }
}
