import Foundation

/// A download of a photo's data from iCloud, which `Watchdog` stops after `idleTimeout` without progress.
public enum PhotoDownload: Sendable {
    /// The image a `photos thumbnails` preview is made from.
    case preview
    /// The original file `photos export` copies.
    case original
    /// The edited clip `photos export-clips` writes.
    case clip

    public var idleTimeout: Duration {
        switch self {
        case .preview: return .seconds(30)
        case .original, .clip: return .seconds(60)
        }
    }
}

/// Why one item in a `photos thumbnails`, `photos export` or `photos export-clips` batch got no file.
public enum PhotoFailure: Equatable, Sendable {
    case notFound
    case notAPhoto
    /// A still image given to `photos export-clips`: it has no motion to export.
    case notAClip
    case noOriginal
    /// Photos could not deliver the data; `detail` is its reason, when it gave one.
    case unavailable(detail: String? = nil)
    case timedOut(PhotoDownload)
    case outputFailed

    /// The stable code printed as `error`.
    public var code: String {
        switch self {
        case .notFound: return "not_found"
        case .notAPhoto: return "not_a_photo"
        case .notAClip: return "not_a_clip"
        case .noOriginal: return "no_original"
        case .unavailable: return "unavailable"
        case .timedOut: return "timed_out"
        case .outputFailed: return "output_failed"
        }
    }

    /// What happened and what to do, printed as `message`.
    public var message: String {
        switch self {
        case .notFound:
            return
                "No photo has this ID, or Photo Collage has only limited access to it. Use an ID printed by photos search."
        case .notAPhoto: return "This item is not a photo. Use an ID printed by photos search."
        case .notAClip:
            return "This item is a still photo with no motion to export. "
                + "Use a video or Live Photo ID printed by photos search --media video,live."
        case .noOriginal: return "Photos has no original image file for this photo. Choose another photo."
        case .unavailable(let detail):
            return "The photo could not be loaded\(detail.map { " (\($0))" } ?? ""). "
                + "Check iCloud Photos and the network connection, then try again."
        case .timedOut(let download):
            return "The download from iCloud made no progress for \(download.idleTimeout.components.seconds) seconds, "
                + "so it was stopped. Check the network and iCloud Photos, then try again or choose another photo."
        case .outputFailed: return "Could not write to the --output folder. Check that it is writable."
        }
    }
}

public enum PhotoOutcome: Equatable, Sendable {
    case saved(URL)
    case failed(PhotoFailure)
}

/// What a batch command did for one requested photo ID.
public struct PhotoResult: Equatable, Sendable {
    public let id: String
    public let outcome: PhotoOutcome

    public init(id: String, outcome: PhotoOutcome) {
        self.id = id
        self.outcome = outcome
    }

    public var failure: PhotoFailure? {
        if case .failed(let failure) = outcome { failure } else { nil }
    }

    /// `[{id, path} | {id, error, message}]`, in the order given.
    static func json(_ results: [PhotoResult]) throws -> String {
        struct Entry: Encodable {
            let id: String
            let path: String?
            let error: String?
            let message: String?
        }
        return try JSONOutput.string(
            results.map { result in
                switch result.outcome {
                case .saved(let url): Entry(id: result.id, path: url.path, error: nil, message: nil)
                case .failed(let failure):
                    Entry(id: result.id, path: nil, error: failure.code, message: failure.message)
                }
            })
    }
}

/// What `photos thumbnails`, `photos export` or `photos export-clips` did for each requested ID, in
/// request order, and whether the command as a whole fell short.
public struct PhotoReport {
    public let results: [PhotoResult]
    /// What to tell the user on stderr when the command fell short, or nil when it did not.
    public let failureMessage: String?

    /// An export, which falls short when any item failed. `items` names what was exported.
    public static func export(_ results: [PhotoResult], items: String = "photos") -> PhotoReport {
        let failed = results.filter { $0.failure != nil }.count
        return PhotoReport(
            results: results,
            failureMessage: failed == 0
                ? nil
                : "\(failed) of \(results.count) \(items) could not be exported; see the error for each in the JSON output."
        )
    }

    /// Previews, which fall short only when none was written.
    public static func thumbnails(_ results: [PhotoResult]) -> PhotoReport {
        var failures: [PhotoFailure] = []
        for result in results {
            guard let failure = result.failure else { return PhotoReport(results: results, failureMessage: nil) }
            if !failures.contains(failure) { failures.append(failure) }
        }
        let reason = failures.count == 1 ? failures[0].message : "See the JSON output for each ID's reason."
        return PhotoReport(results: results, failureMessage: "No preview was written. \(reason)")
    }

    /// `[{id, path} | {id, error, message}]`, one per requested ID.
    public func json() throws -> String { try PhotoResult.json(results) }

    /// The failure to exit with when the command fell short, or nil when it did not.
    public var failure: PhotosFailure? { failureMessage.map(PhotosFailure.partial) }
}
