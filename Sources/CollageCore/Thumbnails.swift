import AVFoundation
import CoreImage
import Foundation
import ImageIO

/// `photos thumbnails`: small previews of chosen photos, for an agent to review.
public struct ThumbnailsRequest: Equatable {
    public let ids: [String]
    /// Largest allowed length, in pixels, of a preview's longest edge.
    public let size: Int
    public let output: URL
    /// How a Live Photo is previewed: `.photo` from its still, `.live` from the middle of its motion.
    public let media: MediaKind

    public init(ids: [String], size: Int, output: URL, media: MediaKind = .photo) {
        self.ids = ids
        self.size = size
        self.output = output
        self.media = media
    }

    /// What a preview is drawn from.
    public enum Source: Equatable, Sendable {
        /// The photo's original image: a still photo's, or a Live Photo's still.
        case image
        /// The frame halfway through a video, with its Photos edits applied.
        case clipMiddleFrame
        /// The frame halfway through a Live Photo's motion, as `photos export-clips` writes it.
        case motionMiddleFrame
    }

    /// What to preview an asset from. Only a Live Photo depends on `media`.
    public func source(isVideo: Bool, isLivePhoto: Bool) -> Source {
        if isVideo { return .clipMiddleFrame }
        return isLivePhoto && media == .live ? .motionMiddleFrame : .image
    }

    /// Where the preview of a photo goes: one file per ID, named so it maps back to that ID alone.
    /// Every UTF-8 byte other than A-Z, 0-9 and "-" is written as %XX, so names stay distinct
    /// even on a case-insensitive disk and can't leave the folder.
    public func file(for id: String) -> URL {
        let safe = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-".utf8)
        let name = id.utf8.map { safe.contains($0) ? String(UnicodeScalar($0)) : String(format: "%%%02X", $0) }.joined()
        return output.appendingPathComponent(name + ".jpg", isDirectory: false)
    }

    public enum PreviewError: Error { case undecodable }

    /// An upright JPEG preview of stored image data whose longest edge is at most `size`
    /// (never enlarged). `orientation` is how the stored pixels must turn to display upright.
    /// Only pixels are written: no source metadata is copied.
    public func preview(of data: Data, orientation: CGImagePropertyOrientation) throws -> Data {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let scaled = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: size,
              ] as CFDictionary) else { throw PreviewError.undecodable }
        guard orientation != .up else { return try JPEG.encode(scaled) }
        let upright = CIImage(cgImage: scaled).oriented(orientation)
        guard let raster = CIContext(options: [.cacheIntermediates: false])
            .createCGImage(upright, from: upright.extent) else { throw PreviewError.undecodable }
        return try JPEG.encode(raster)
    }

    /// An upright JPEG of the frame halfway through a clip, its longest edge at most `size`
    /// (never enlarged). Only pixels are written: no source metadata is copied.
    public func middleFrame(of clip: AVAsset) async throws -> Data {
        let generator = AVAssetImageGenerator(asset: clip)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: size, height: size)
        // Near enough to the middle without decoding exactly to it, but never snapped to a distant keyframe.
        let tolerance = CMTime(value: 1, timescale: 4)
        generator.requestedTimeToleranceBefore = tolerance
        generator.requestedTimeToleranceAfter = tolerance
        let duration = try await clip.load(.duration)
        let (frame, _) = try await generator.image(at: CMTimeMultiplyByRatio(duration, multiplier: 1, divisor: 2))
        return try JPEG.encode(frame)
    }

    public static let sizes = 16...2048

    init(_ tokens: [String], workingDirectory: URL) throws {
        let options = try Options(tokens, command: "thumbnails", flags: [],
                                  values: ["--ids", "--size", "--output", "--media"])
        let ids = try options.ids(missing: "Give photo IDs with --ids ID1,ID2.")
        guard let output = options.values["--output"] else { throw UsageError("Give a folder with --output DIR.") }
        guard let size = Int(options.values["--size"] ?? "512"), Self.sizes.contains(size) else {
            throw UsageError("Use a whole number from \(Self.sizes.lowerBound) to \(Self.sizes.upperBound) for --size.")
        }
        let media = options.values["--media"].map { MediaKind(rawValue: $0) } ?? .photo
        guard let media, media != .video else { throw UsageError("Use photo or live for --media.") }
        self.init(ids: ids, size: size, output: Options.folder(output, in: workingDirectory), media: media)
    }
}

/// What `photos thumbnails` did for each requested ID, in request order.
public struct ThumbnailReport {
    public let results: [PhotoResult]

    public init(_ results: [PhotoResult]) { self.results = results }

    /// `[{id, path} | {id, error, message}]`, one per requested ID.
    public func json() throws -> String { try PhotoResult.json(results) }

    /// When no preview was written, what to tell the user; nil if at least one was.
    public var failureMessage: String? {
        var failures: [PhotoFailure] = []
        for result in results {
            guard let failure = result.failure else { return nil }
            if !failures.contains(failure) { failures.append(failure) }
        }
        let reason = failures.count == 1 ? failures[0].message : "See the JSON output for each ID's reason."
        return "No preview was written. \(reason)"
    }

    /// The failure to exit with when no preview was written, or nil if at least one was.
    public var failure: PhotosFailure? {
        failureMessage.map(PhotosFailure.partial)
    }
}
