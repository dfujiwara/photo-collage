import AVFoundation
import CoreImage
import Foundation

/// One clip of a reel, ready to render: its Photos ID, its file and the segment to play.
public struct ReelSegment: Equatable, Sendable {
    public var id: String
    public var file: URL
    public var start: Double
    public var end: Double

    public init(id: String, file: URL, start: Double, end: Double) {
        self.id = id
        self.file = file
        self.start = start
        self.end = end
    }
}

/// Draws one clip's upright frame onto a canvas of the given size, returning an image whose extent
/// is the canvas (origin at zero). Replaceable: subject-aware crops and blurred backgrounds go here.
public typealias ReelFit = @Sendable (_ segment: ReelSegment, _ frame: CIImage, _ canvas: CGSize) -> CIImage

/// Draws over a composed canvas-sized frame, `time` seconds into the reel: the opening title (`ReelTitle`).
public typealias ReelOverlay = @Sendable (_ frame: CIImage, _ time: Double) -> CIImage

public enum ReelFitting {
    /// Scales the frame to cover the canvas and crops what overhangs, keeping the centre.
    public static let cropToFill: ReelFit = { _, frame, canvas in
        let extent = frame.extent
        let scale = max(canvas.width / extent.width, canvas.height / extent.height)
        let scaled = frame.transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY)
            .concatenating(CGAffineTransform(scaleX: scale, y: scale)))
        let offset = CGAffineTransform(translationX: (canvas.width - scaled.extent.width) / 2,
                                       y: (canvas.height - scaled.extent.height) / 2)
        return scaled.transformed(by: offset).cropped(to: CGRect(origin: .zero, size: canvas))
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
    /// Every clip was left out; the reasons, since no JSON result is printed.
    case noClipsUsable([ReelClipFailure])
    case exportFailed(String)

    public var errorDescription: String? {
        switch self {
        case .noClipsUsable(let failures):
            let reasons = failures.map { "\($0.id) (\($0.reason))" }.joined(separator: ", ")
            return "None of the edit file's clips could be used: \(reasons). Export the clips again or choose others."
        case .exportFailed(let reason): return "Could not write the reel: \(reason)"
        }
    }
}

/// Renders segments, in order with hard cuts, into an SDR H.264 MP4 at 30 fps, keeping each clip's
/// own sound with short fades at every cut.
enum ReelRender {
    static let frameRate: Int32 = 30
    /// The fade in and out of each clip's sound at a cut, in seconds.
    static let audioFade = 0.1

    struct Outcome {
        var used: [ReelSegment]
        var notUsed: [ReelClipFailure]
        var duration: Double
    }

    static func render(_ segments: [ReelSegment], to output: URL, size: PixelSize,
                       fit: @escaping ReelFit = ReelFitting.cropToFill,
                       overlay: ReelOverlay? = nil) async throws -> Outcome {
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
        var used: [ReelSegment] = []
        var notUsed: [ReelClipFailure] = []
        var hasAudio = false
        var cursor = CMTime.zero

        for segment in segments {
            let asset = AVURLAsset(url: segment.file)
            guard let source = try? await asset.loadTracks(withMediaType: .video).first,
                  let length = try? await asset.load(.duration),
                  let transform = try? await source.load(.preferredTransform) else {
                notUsed.append(.unreadable(segment.id))
                continue
            }
            // Allow for a clip's length ending between frames.
            guard segment.end <= length.seconds + 0.05 else {
                notUsed.append(.segmentOutOfRange(segment.id, end: segment.end, length: length.seconds))
                continue
            }
            let range = CMTimeRange(start: CMTime(seconds: segment.start, preferredTimescale: 600),
                                    end: CMTimeMinimum(CMTime(seconds: segment.end, preferredTimescale: 600), length))
            do {
                try video.insertTimeRange(range, of: source, at: cursor)
            } catch {
                notUsed.append(.unreadable(segment.id))
                continue
            }
            let placed = CMTimeRange(start: cursor, duration: range.duration)
            if let sound = try? await asset.loadTracks(withMediaType: .audio).first,
               (try? audio.insertTimeRange(range, of: sound, at: cursor)) != nil {
                hasAudio = true
                let fade = CMTime(seconds: min(audioFade, range.duration.seconds / 4), preferredTimescale: 600)
                fades.setVolumeRamp(fromStartVolume: 0, toEndVolume: 1,
                                    timeRange: CMTimeRange(start: placed.start, duration: fade))
                fades.setVolumeRamp(fromStartVolume: 1, toEndVolume: 0,
                                    timeRange: CMTimeRange(start: placed.end - fade, duration: fade))
            }
            instructions.append(ReelInstruction(timeRange: placed, trackID: video.trackID, segment: segment,
                                                transform: transform, canvas: canvas, fit: fit, overlay: overlay))
            used.append(segment)
            cursor = placed.end
        }
        guard !used.isEmpty else { throw ReelError.noClipsUsable(notUsed) }
        if !hasAudio { composition.removeTrack(audio) }

        let videoComposition = AVMutableVideoComposition()
        videoComposition.customVideoCompositorClass = ReelCompositor.self
        videoComposition.frameDuration = CMTime(value: 1, timescale: frameRate)
        videoComposition.renderSize = canvas
        videoComposition.instructions = instructions
        // SDR Rec. 709 output; HDR sources are tone-mapped before they reach the compositor.
        videoComposition.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
        videoComposition.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2
        videoComposition.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2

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
        return Outcome(used: used, notUsed: notUsed, duration: cursor.seconds)
    }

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

/// What the compositor draws for one segment of the reel.
final class ReelInstruction: NSObject, AVVideoCompositionInstructionProtocol, @unchecked Sendable {
    let timeRange: CMTimeRange
    let enablePostProcessing = false
    let containsTweening = true
    let requiredSourceTrackIDs: [NSValue]?
    let passthroughTrackID = kCMPersistentTrackID_Invalid

    let trackID: CMPersistentTrackID
    let segment: ReelSegment
    let transform: CGAffineTransform
    let canvas: CGSize
    let fit: ReelFit
    let overlay: ReelOverlay?

    init(timeRange: CMTimeRange, trackID: CMPersistentTrackID, segment: ReelSegment, transform: CGAffineTransform,
         canvas: CGSize, fit: @escaping ReelFit, overlay: ReelOverlay?) {
        self.timeRange = timeRange
        self.trackID = trackID
        requiredSourceTrackIDs = [NSNumber(value: trackID)]
        self.segment = segment
        self.transform = transform
        self.canvas = canvas
        self.fit = fit
        self.overlay = overlay
    }

    /// The clip's frame turned upright by its track's preferred transform, which is in top-left
    /// coordinates where Core Image's are bottom-left.
    func upright(_ frame: CIImage) -> CIImage {
        guard transform != .identity else { return frame }
        let flip = CGAffineTransform(scaleX: 1, y: -1)
        let turned = frame.transformed(by: flip.concatenating(transform).concatenating(flip))
        return turned.transformed(by: CGAffineTransform(translationX: -turned.extent.minX, y: -turned.extent.minY))
    }

    /// The finished canvas for one source frame at `time` seconds into the reel.
    func draw(_ frame: CIImage, at time: Double) -> CIImage {
        let black = CIImage(color: .black).cropped(to: CGRect(origin: .zero, size: canvas))
        var image = fit(segment, upright(frame), canvas).composited(over: black)
        if let overlay { image = overlay(image, time) }
        return image.cropped(to: CGRect(origin: .zero, size: canvas))
    }
}

/// Draws each frame of the reel with Core Image: the clip fitted to the canvas, then any overlay.
final class ReelCompositor: NSObject, AVVideoCompositing, @unchecked Sendable {
    private static let context = CIContext(options: [.cacheIntermediates: false])
    private static let colorSpace = CGColorSpace(name: CGColorSpace.itur_709)!

    let sourcePixelBufferAttributes: [String: any Sendable]? = [
        kCVPixelBufferPixelFormatTypeKey as String: [kCVPixelFormatType_32BGRA],
    ]
    let requiredPixelBufferAttributesForRenderContext: [String: any Sendable] = [
        kCVPixelBufferPixelFormatTypeKey as String: [kCVPixelFormatType_32BGRA],
    ]

    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {}

    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        guard let instruction = request.videoCompositionInstruction as? ReelInstruction,
              let source = request.sourceFrame(byTrackID: instruction.trackID),
              let output = request.renderContext.newPixelBuffer() else {
            request.finish(with: ReelError.exportFailed("a frame could not be drawn."))
            return
        }
        let image = instruction.draw(CIImage(cvPixelBuffer: source), at: request.compositionTime.seconds)
        Self.context.render(image, to: output, bounds: CGRect(origin: .zero, size: instruction.canvas),
                            colorSpace: Self.colorSpace)
        request.finish(withComposedVideoFrame: output)
    }
}
