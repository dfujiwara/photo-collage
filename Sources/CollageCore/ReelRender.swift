import AVFoundation
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation

/// One clip of a reel, ready to render: its Photos ID, its file, the segment to play and what to draw
/// over it.
public struct ReelClip: Sendable {
    public var id: String
    public var file: URL
    /// The seconds of the clip to play.
    public var segment: Segment
    /// Draws over the clip's frames while its segment plays: the opening title over the opening clip,
    /// and the clip's date label over any clip that has one; nil when there is nothing to draw.
    public var overlay: ReelOverlay?

    public init(id: String, file: URL, segment: Segment, overlay: ReelOverlay? = nil) {
        self.id = id
        self.file = file
        self.segment = segment
        self.overlay = overlay
    }
}

/// Draws one clip's upright frame onto a canvas of the given size, returning an image whose extent
/// is the canvas (origin at zero). `subject` is the box, in unit coordinates of the upright frame
/// (origin bottom-left), that a crop should aim at; nil when nothing was found or none was looked for.
public typealias ReelFit = @Sendable (_ clip: ReelClip, _ frame: CIImage, _ canvas: CGSize,
                                      _ subject: CGRect?) -> CIImage

/// Draws over a composed canvas-sized frame of one clip, `time` seconds into that clip's segment, when
/// the segment plays for `length` seconds: the opening title (`ReelTitle`) over the opening clip, and a
/// date label (`ReelDateLabel`) over a clip that has one.
public typealias ReelOverlay = @Sendable (_ frame: CIImage, _ time: Double, _ length: Double) -> CIImage

public enum ReelFitting {
    /// How far a clip's aspect ratio may be from the canvas's, as the larger of the two ratios
    /// divided by the smaller, and still be cropped to fill it. Cropping such a clip keeps at least
    /// two thirds of its width or height: a 3:4 or 4:3 clip on a 16:9 or 9:16 canvas (1.33) is
    /// cropped, while a square clip on either (1.78), a 16:9 clip on a square canvas (1.78) and a
    /// landscape clip on a portrait canvas or the reverse (3.16) are drawn whole over a blurred fill.
    public static let cropToFillLimit: CGFloat = 1.5

    /// Whether a clip of the given upright size is cropped to fill the canvas rather than drawn whole.
    public static func cropsToFill(_ size: CGSize, canvas: CGSize) -> Bool {
        guard size.width > 0, size.height > 0 else { return true }
        let clip = size.width / size.height, frame = canvas.width / canvas.height
        return max(clip, frame) / min(clip, frame) <= cropToFillLimit
    }

    /// Crops a clip close to the canvas's shape to fill it, centred on its subject; draws any other
    /// whole, centred, over a blurred, enlarged copy of itself, so the canvas never shows bars.
    public static let canvasFit: ReelFit = { _, frame, canvas, subject in
        cropsToFill(frame.extent.size, canvas: canvas)
            ? cropToFill(frame, canvas: canvas, subject: subject)
            : wholeOverBlur(frame, canvas: canvas)
    }

    /// Scales the frame to cover the canvas and crops what overhangs, keeping the subject in view as
    /// far as the frame's edges allow, the way the collage crops photos, or the centre without one.
    public static func cropToFill(_ frame: CIImage, canvas: CGSize, subject: CGRect? = nil) -> CIImage {
        let extent = frame.extent
        let crop = Collage.fillCrop(aspectRatio: extent.width / extent.height, frame: canvas, subject: subject)
        let scale = canvas.width / (crop.width * extent.width)
        let placed = frame.transformed(by: CGAffineTransform(translationX: -extent.minX - crop.minX * extent.width,
                                                             y: -extent.minY - crop.minY * extent.height)
            .concatenating(CGAffineTransform(scaleX: scale, y: scale)))
        return placed.cropped(to: CGRect(origin: .zero, size: canvas))
    }

    /// The blur's radius as a fraction of the canvas's long edge, so drafts and finals look alike.
    static let blurRadius: CGFloat = 0.03

    /// The whole frame, scaled to fit inside the canvas and centred, over a copy scaled to cover it
    /// and blurred.
    public static func wholeOverBlur(_ frame: CIImage, canvas: CGSize) -> CIImage {
        let extent = frame.extent
        let origin = frame.transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
        func centred(scale: CGFloat) -> CIImage {
            let scaled = origin.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            return scaled.transformed(by: CGAffineTransform(translationX: (canvas.width - scaled.extent.width) / 2,
                                                            y: (canvas.height - scaled.extent.height) / 2))
        }
        let bounds = CGRect(origin: .zero, size: canvas)
        let cover = max(canvas.width / extent.width, canvas.height / extent.height)
        let fit = min(canvas.width / extent.width, canvas.height / extent.height)
        // Clamped before blurring, so the blur draws no dark fringe in from the copy's edges.
        let background = centred(scale: cover).clampedToExtent()
            .applyingGaussianBlur(sigma: blurRadius * max(canvas.width, canvas.height))
            .cropped(to: bounds)
        return centred(scale: fit).composited(over: background).cropped(to: bounds)
    }
}

/// Why a clip in the edit file was left out of the reel.
public struct ReelClipFailure: Codable, Equatable, Sendable {
    public var id: String
    public var reason: String
    public var message: String

    public init(id: String, reason: String, message: String) {
        self.id = id
        self.reason = reason
        self.message = message
    }

    static func unreadable(_ id: String) -> ReelClipFailure {
        ReelClipFailure(id: id, reason: "unreadable",
                        message: "The clip's file could not be read as a video. Export the clip again.")
    }

    static func segmentOutOfRange(_ id: String, end: Double, length: Double) -> ReelClipFailure {
        ReelClipFailure(id: id, reason: "segment_out_of_range",
                        message: String(format: "The segment ends at %.2f s but the clip is only %.2f s long. "
                                        + "Give an end within the clip.", end, length))
    }
}

public enum ReelError: LocalizedError, Equatable {
    /// Every clip of the plan or edit file was left out; the reasons, since no JSON result is printed.
    case noClipsUsable(ReelDocumentKind, [ReelClipFailure])
    case exportFailed(String)

    public var errorDescription: String? {
        switch self {
        case .noClipsUsable(let kind, let failures):
            let reasons = failures.map { "\($0.id) (\($0.reason))" }.joined(separator: ", ")
            return "None of \(kind.name)'s clips could be used: \(reasons). \(kind.noClipsAdvice)"
        case .exportFailed(let reason): return "Could not write the reel: \(reason)"
        }
    }
}

/// The fade to black that ends every reel: over the final `min(1 s, segment length / 3)` of the last
/// clip that is used, the whole finished frame, lettering and all, darkens evenly from full brightness
/// to black at the reel's last frame, and the clip's sound fades to silence over the same span. It lies
/// inside the last segment, so it adds no time (ADR 0006).
struct ReelEndFade: Sendable {
    /// The longest the fade lasts, in seconds.
    static let longest = 1.0

    /// Where the last used segment plays in the reel, in seconds from its start.
    var segment: ClosedRange<Double>

    /// How long the fade lasts: a second, or a third of a segment shorter than three.
    var length: Double { min(Self.longest, (segment.upperBound - segment.lowerBound) / 3) }

    /// Where the fade plays in the reel, ending as the reel ends.
    var span: ClosedRange<Double> { (segment.upperBound - length)...segment.upperBound }

    /// How bright the frame at `time` seconds into a reel of `frameRate` frames a second is drawn, from 1
    /// before the fade to 0 at the reel's last frame: the last that starts before the reel ends, wherever
    /// the end falls between frames. Any time from that frame's start on is black.
    func brightness(at time: Double, frameRate: Int32 = ReelRender.frameRate) -> Double {
        let rate = Double(frameRate)
        // The tolerance keeps an end that is a whole frame from being read as just past one.
        let last = ((span.upperBound * rate - 1e-6).rounded(.up) - 1) / rate
        let start = span.lowerBound
        guard time > start else { return 1 }
        guard time < last - 1e-6, last > start else { return 0 }
        return min(1, (last - time) / (last - start))
    }

    /// `image`, a finished frame of the reel at `time` seconds, darkened to `brightness(at:)`: scaled toward
    /// black in sRGB's gamma-encoded values, not Core Image's linear ones, so the picture darkens evenly to
    /// the eye rather than holding and then dropping (ADR 0006). Frames before the fade come back as they are.
    func apply(to image: CIImage, at time: Double) -> CIImage {
        let brightness = brightness(at: time)
        guard brightness < 1 else { return image }
        let scale = CGFloat(brightness)
        return image.applyingFilter("CILinearToSRGBToneCurve")
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: scale, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: scale, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: scale, w: 0),
            ])
            .applyingFilter("CISRGBToneCurveToLinear")
    }
}

/// Renders clips' segments, in order with hard cuts, into an SDR H.264 MP4 at 30 fps, keeping each clip's
/// own sound with short fades at every cut, and fades the last clip used to black (`ReelEndFade`), its
/// sound fading out over the same span in place of its short fade at the end.
enum ReelRender {
    static let frameRate: Int32 = 30
    /// The fade in and out of each clip's sound at a cut, in seconds.
    static let audioFade = 0.1

    struct Outcome {
        var used: [ReelClip]
        /// Where each used segment plays in the reel, in seconds from its start.
        var placed: [ClosedRange<Double>]
        var notUsed: [ReelClipFailure]
        var duration: Double
        /// The fade to black over the last used segment, `placed.last`.
        var endFade: ReelEndFade
    }

    /// Every clip that `ReelFitting.cropsToFill` the canvas has one frame, from the middle of its
    /// segment, passed to `detectSubjects`, at most `Collage.detectionLongEdge` pixels on its
    /// long edge; its crop aims at that subject for the whole segment, so the framing holds steady.
    /// Drafts and finals both render here, so they fit clips alike.
    static func render(_ clips: [ReelClip], to output: URL, size: PixelSize,
                       fit: @escaping ReelFit = ReelFitting.canvasFit,
                       detectSubjects: @escaping SubjectDetector = { VisionSubjects.detect(in: $0) }
    ) async throws -> Outcome {
        let composition = AVMutableComposition()
        guard let video = composition.addMutableTrack(withMediaType: .video,
                                                      preferredTrackID: kCMPersistentTrackID_Invalid),
              let audio = composition.addMutableTrack(withMediaType: .audio,
                                                      preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw ReelError.exportFailed("could not set up the composition.")
        }
        let canvas = CGSize(width: size.width, height: size.height)
        var instructions: [ReelInstruction] = []
        let fades = AVMutableAudioMixInputParameters(track: audio)
        var used: [ReelClip] = []
        var placedRanges: [ClosedRange<Double>] = []
        var notUsed: [ReelClipFailure] = []
        var hasAudio = false
        // The last used clip's short fade out at its cut, if it has sound, set only once the next clip is
        // used: until then it may be the clip that ends the reel, whose sound fades over the end fade
        // instead (ramps mustn't overlap).
        var pendingEndRamp: CMTimeRange?
        var cursor = CMTime.zero

        for clip in clips {
            let asset = AVURLAsset(url: clip.file)
            guard let source = try? await asset.loadTracks(withMediaType: .video).first,
                  let length = try? await asset.load(.duration),
                  let transform = try? await source.load(.preferredTransform),
                  let natural = try? await source.load(.naturalSize) else {
                notUsed.append(.unreadable(clip.id))
                continue
            }
            // Allow for a clip's length ending between frames.
            guard clip.segment.end <= length.seconds + 0.05 else {
                notUsed.append(.segmentOutOfRange(clip.id, end: clip.segment.end, length: length.seconds))
                continue
            }
            let wanted = CMTimeRange(seconds: clip.segment.start...clip.segment.end)
            let range = CMTimeRange(start: wanted.start, end: CMTimeMinimum(wanted.end, length))
            do {
                try video.insertTimeRange(range, of: source, at: cursor)
            } catch {
                notUsed.append(.unreadable(clip.id))
                continue
            }
            let placed = CMTimeRange(start: cursor, duration: range.duration)
            // This clip is used, so the one before it doesn't end the reel and keeps its short fade.
            if let ramp = pendingEndRamp { fades.setVolumeRamp(fromStartVolume: 1, toEndVolume: 0, timeRange: ramp) }
            pendingEndRamp = nil
            if let sound = try? await asset.loadTracks(withMediaType: .audio).first,
               (try? audio.insertTimeRange(range, of: sound, at: cursor)) != nil {
                hasAudio = true
                let fade = CMTime(seconds: min(audioFade, range.duration.seconds / 4), preferredTimescale: 600)
                fades.setVolumeRamp(fromStartVolume: 0, toEndVolume: 1,
                                    timeRange: CMTimeRange(start: placed.start, duration: fade))
                pendingEndRamp = CMTimeRange(start: placed.end - fade, duration: fade)
            }
            let upright = natural.applying(transform)
            var subject: CGRect?
            if ReelFitting.cropsToFill(CGSize(width: abs(upright.width), height: abs(upright.height)), canvas: canvas) {
                subject = await self.subject(of: asset, at: (range.start + range.end).seconds / 2, detect: detectSubjects)
            }
            instructions.append(ReelInstruction(timeRange: placed, trackID: video.trackID, clip: clip,
                                                transform: transform, canvas: canvas, subject: subject, fit: fit))
            used.append(clip)
            placedRanges.append(placed.start.seconds...placed.end.seconds)
            cursor = placed.end
        }
        guard let last = instructions.last, let lastPlaced = placedRanges.last else {
            throw ReelError.noClipsUsable(.editFile, notUsed)
        }
        // Only now is the clip that ends the reel known: clips after it may have been left out.
        let endFade = ReelEndFade(segment: lastPlaced)
        last.endFade = endFade
        if pendingEndRamp != nil {
            fades.setVolumeRamp(fromStartVolume: 1, toEndVolume: 0, timeRange: CMTimeRange(seconds: endFade.span))
        }
        if !hasAudio { composition.removeTrack(audio) }

        let videoComposition = AVMutableVideoComposition()
        videoComposition.customVideoCompositorClass = ReelCompositor.self
        videoComposition.frameDuration = CMTime(value: 1, timescale: frameRate)
        videoComposition.renderSize = canvas
        videoComposition.instructions = instructions
        // No colour properties on the composition: given them, AVFoundation converts HDR sources to them
        // before the compositor sees them, and they come out dim. The compositor tone-maps HDR frames
        // itself and tags every frame it draws as SDR Rec. 709.

        guard let session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality) else {
            throw ReelError.exportFailed("the export could not be set up.")
        }
        session.videoComposition = videoComposition
        if hasAudio {
            let mix = AVMutableAudioMix()
            mix.inputParameters = [fades]
            session.audioMix = mix
        }
        try? FileManager.default.removeItem(at: output)
        guard FileManager.default.fileExists(atPath: output.deletingLastPathComponent().path) else {
            throw CollageError.cannotWrite(output.path)
        }
        try await export(session, to: output)
        return Outcome(used: used, placed: placedRanges, notUsed: notUsed, duration: cursor.seconds,
                       endFade: endFade)
    }

    /// The subject box of the clip's upright frame at `seconds`, or nil when the frame cannot be read
    /// or nothing is found. Detection runs on a queue of its own: Vision blocks its thread while it
    /// works, and must not hold up a thread of Swift's concurrency pool.
    private static func subject(of asset: AVURLAsset, at seconds: Double,
                                detect: @escaping SubjectDetector) async -> CGRect? {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        let edge = CGFloat(Collage.detectionLongEdge)
        generator.maximumSize = CGSize(width: edge, height: edge)
        guard let frame = try? await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600)).image else {
            return nil
        }
        return await withCheckedContinuation { (done: CheckedContinuation<CGRect?, Never>) in
            detectionQueue.async { done.resume(returning: detect(frame).subject) }
        }
    }

    private static let detectionQueue = DispatchQueue(label: "compose-reel.subjects")

    private static func export(_ session: AVAssetExportSession, to output: URL) async throws {
        if #available(macOS 15, *) {
            do {
                try await session.export(to: output, as: .mp4)
            } catch {
                throw ReelError.exportFailed(error.localizedDescription)
            }
            return
        }
        session.outputURL = output
        session.outputFileType = .mp4
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            session.exportAsynchronously { done.resume() }
        }
        guard session.status == .completed else {
            throw ReelError.exportFailed(session.error?.localizedDescription ?? "the export did not finish.")
        }
    }
}

extension CMTimeRange {
    /// A range of seconds as a time range at 600 ticks a second, the timescale the reel's times use.
    fileprivate init(seconds: ClosedRange<Double>) {
        self.init(start: CMTime(seconds: seconds.lowerBound, preferredTimescale: 600),
                  end: CMTime(seconds: seconds.upperBound, preferredTimescale: 600))
    }
}

/// What the compositor draws for one segment of the reel.
final class ReelInstruction: NSObject, AVVideoCompositionInstructionProtocol, @unchecked Sendable {
    let timeRange: CMTimeRange
    let enablePostProcessing = false
    let containsTweening = true
    let requiredSourceTrackIDs: [NSValue]?
    let passthroughTrackID = kCMPersistentTrackID_Invalid

    let trackID: CMPersistentTrackID
    let clip: ReelClip
    let transform: CGAffineTransform
    let canvas: CGSize
    /// Where the crop aims, in unit coordinates of the upright frame.
    let subject: CGRect?
    let fit: ReelFit
    /// The reel's fade to black, on the instruction of the segment that ends the reel; nil on every
    /// other. Set once, before the composition is rendered.
    var endFade: ReelEndFade?

    init(timeRange: CMTimeRange, trackID: CMPersistentTrackID, clip: ReelClip, transform: CGAffineTransform,
         canvas: CGSize, subject: CGRect?, fit: @escaping ReelFit) {
        self.timeRange = timeRange
        self.trackID = trackID
        requiredSourceTrackIDs = [NSNumber(value: trackID)]
        self.clip = clip
        self.transform = transform
        self.canvas = canvas
        self.subject = subject
        self.fit = fit
    }

    /// The clip's frame turned upright by its track's preferred transform, which is in top-left
    /// coordinates where Core Image's are bottom-left.
    func upright(_ frame: CIImage) -> CIImage {
        guard transform != .identity else { return frame }
        let flip = CGAffineTransform(scaleX: 1, y: -1)
        let turned = frame.transformed(by: flip.concatenating(transform).concatenating(flip))
        return turned.transformed(by: CGAffineTransform(translationX: -turned.extent.minX, y: -turned.extent.minY))
    }

    /// The finished canvas for one source frame at `time` seconds into the reel: the fitted clip, any
    /// overlay, and then, over the reel's end, the fade to black over both.
    func draw(_ frame: CIImage, at time: Double) -> CIImage {
        let black = CIImage(color: .black).cropped(to: CGRect(origin: .zero, size: canvas))
        var image = fit(clip, upright(frame), canvas, subject).composited(over: black)
        if let overlay = clip.overlay {
            image = overlay(image, time - timeRange.start.seconds, timeRange.duration.seconds)
        }
        if let endFade { image = endFade.apply(to: image, at: time) }
        return image.cropped(to: CGRect(origin: .zero, size: canvas))
    }
}

/// Draws each frame of the reel with Core Image: the clip fitted to the canvas, then any overlay, then,
/// over the last clip's final second, the fade to black, as SDR Rec. 709.
///
/// HDR (HLG and PQ) clips reach it unconverted, in the formats their decoders give, and are tone-mapped
/// to SDR as each frame is read: Core Image puts their reference white at SDR white, and from macOS 15
/// rolls their highlights off below it. Before macOS 15 there is no roll-off: highlights above
/// reference white clip to white, while colours up to reference white stay correct (ADR 0004).
/// Converted by AVFoundation instead, they keep their headroom and come out dim. SDR clips are read as
/// they are.
final class ReelCompositor: NSObject, AVVideoCompositing, @unchecked Sendable {
    private static let context = CIContext(options: [.cacheIntermediates: false])
    private static let colorSpace = CGColorSpace(name: CGColorSpace.itur_709)!

    @objc let supportsHDRSourceFrames = true

    /// The decoders' own formats, 10-bit for HDR, so no source is converted on its way in; a source in
    /// any other format is converted to Rec. 709 by AVFoundation, and an HDR one is then dim.
    let sourcePixelBufferAttributes: [String: any Sendable]? = [
        kCVPixelBufferPixelFormatTypeKey as String: [
            kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange, kCVPixelFormatType_420YpCbCr10BiPlanarFullRange,
            kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, kCVPixelFormatType_32BGRA,
        ],
    ]
    let requiredPixelBufferAttributesForRenderContext: [String: any Sendable] = [
        kCVPixelBufferPixelFormatTypeKey as String: [kCVPixelFormatType_32BGRA],
    ]

    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {}

    /// A source frame as SDR: an HDR one's reference white at 1, its highlights rolled off below 1 from
    /// macOS 15 and clipped at 1 before it.
    static func sdr(_ source: CVPixelBuffer) -> CIImage {
        let frame = CIImage(cvPixelBuffer: source)
        guard let space = frame.colorSpace, CGColorSpaceUsesITUR_2100TF(space) else { return frame }
        guard #available(macOS 15, *) else { return frame }
        // The filter's source headroom left unset is the frame's own; its target, SDR's.
        let toneMap = CIFilter.toneMapHeadroom()
        toneMap.inputImage = frame
        toneMap.targetHeadroom = 1
        return toneMap.outputImage ?? frame
    }

    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        guard let instruction = request.videoCompositionInstruction as? ReelInstruction,
              let source = request.sourceFrame(byTrackID: instruction.trackID),
              let output = request.renderContext.newPixelBuffer() else {
            request.finish(with: ReelError.exportFailed("a frame could not be drawn."))
            return
        }
        let image = instruction.draw(Self.sdr(source), at: request.compositionTime.seconds)
        Self.context.render(image, to: output, bounds: CGRect(origin: .zero, size: instruction.canvas),
                            colorSpace: Self.colorSpace)
        CVBufferSetAttachment(output, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2,
                              .shouldPropagate)
        CVBufferSetAttachment(output, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2,
                              .shouldPropagate)
        CVBufferSetAttachment(output, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2,
                              .shouldPropagate)
        request.finish(withComposedVideoFrame: output)
    }
}
