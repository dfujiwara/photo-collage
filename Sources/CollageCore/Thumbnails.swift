import CoreImage
import Foundation
import ImageIO

/// `photos thumbnails`: small previews of chosen photos, for an agent to review.
public struct ThumbnailsRequest: Equatable {
    public let ids: [String]
    /// Largest allowed length, in pixels, of a preview's longest edge.
    public let size: Int
    public let output: URL

    /// How long a preview's download from iCloud may go without progress before it is stopped.
    public static let downloadIdleTimeout: Duration = .seconds(30)

    public init(ids: [String], size: Int, output: URL) {
        self.ids = ids
        self.size = size
        self.output = output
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
        guard orientation != .up else { return try JPEGGrid.encode(scaled) }
        let upright = CIImage(cgImage: scaled).oriented(orientation)
        guard let raster = CIContext(options: [.cacheIntermediates: false])
            .createCGImage(upright, from: upright.extent) else { throw PreviewError.undecodable }
        return try JPEGGrid.encode(raster)
    }

    public static let sizes = 16...2048

    init(_ tokens: [String], workingDirectory: URL) throws {
        let options = try Options(tokens, command: "thumbnails", flags: [], values: ["--ids", "--size", "--output"])
        var ids: [String] = []
        for id in (options.values["--ids"] ?? "").split(separator: ",") {
            let id = id.trimmingCharacters(in: .whitespaces)
            if !id.isEmpty, !ids.contains(id) { ids.append(id) }
        }
        guard !ids.isEmpty else { throw UsageError("Give photo IDs with --ids ID1,ID2.") }
        guard let output = options.values["--output"] else { throw UsageError("Give a folder with --output DIR.") }
        guard let size = Int(options.values["--size"] ?? "512"), Self.sizes.contains(size) else {
            throw UsageError("Use a whole number from \(Self.sizes.lowerBound) to \(Self.sizes.upperBound) for --size.")
        }
        self.init(ids: ids, size: size, output: Options.folder(output, in: workingDirectory))
    }
}

/// Why a photo got no preview.
public enum ThumbnailFailure: String, Sendable {
    case notFound = "not_found"
    case unavailable
    case timedOut = "timed_out"
    case outputFailed = "output_failed"

    public var message: String {
        switch self {
        case .notFound: return "No photo has this ID. Use an ID printed by photos search."
        case .unavailable:
            return "The photo could not be loaded. Check iCloud Photos and the network connection, then try again."
        case .timedOut:
            return "The photo did not load from iCloud within \(ThumbnailsRequest.downloadIdleTimeout.components.seconds) "
                + "seconds. Check the network and iCloud Photos, then try again or skip this photo."
        case .outputFailed: return "Could not write to the --output folder. Check that it is writable."
        }
    }
}

public enum ThumbnailOutcome: Equatable, Sendable {
    case saved(URL)
    case failed(ThumbnailFailure)
}

/// What `photos thumbnails` did for each requested ID, in request order.
public struct ThumbnailReport {
    public let entries: [(id: String, outcome: ThumbnailOutcome)]

    public init(_ entries: [(id: String, outcome: ThumbnailOutcome)]) { self.entries = entries }

    /// `[{id, path}` or `{id, error, message}]`, one per requested ID.
    public func json() throws -> String {
        struct Entry: Encodable {
            let id: String
            let path: String?
            let error: String?
            let message: String?
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(entries.map { entry -> Entry in
            switch entry.outcome {
            case .saved(let url): return Entry(id: entry.id, path: url.path, error: nil, message: nil)
            case .failed(let failure):
                return Entry(id: entry.id, path: nil, error: failure.rawValue, message: failure.message)
            }
        })
        return String(decoding: data, as: UTF8.self)
    }

    /// When no preview was written, what to tell the user; nil if at least one was.
    public var failureMessage: String? {
        var failures: Set<ThumbnailFailure> = []
        for entry in entries {
            guard case .failed(let failure) = entry.outcome else { return nil }
            failures.insert(failure)
        }
        let reason = failures.count == 1 ? failures.first!.message : "See the JSON output for each ID's reason."
        return "No preview was written. \(reason)"
    }

    /// The failure to exit with when no preview was written, or nil if at least one was.
    public var failure: PhotosFailure? {
        failureMessage.map(PhotosFailure.partial)
    }
}
