import Foundation

/// `photos export`: which photos to copy, as original files, into which folder.
public struct ExportRequest {
    /// Photo IDs in the order given, without repeats.
    public let ids: [String]
    public let output: URL

    /// How long a photo's download from iCloud may go without progress before it is stopped.
    public static let downloadIdleTimeout: Duration = .seconds(60)

    /// The per-photo error for a download stopped after `downloadIdleTimeout`.
    public static let timedOutMessage =
        "The download from iCloud made no progress for \(downloadIdleTimeout.components.seconds) seconds, so it was "
        + "stopped. Check the network and iCloud Photos, then try again or choose another photo."

    public init(ids: [String], output: URL) {
        self.ids = ids
        self.output = output
    }

    init(_ tokens: [String], workingDirectory: URL) throws {
        let options = try Options(tokens, command: "export", flags: [], values: ["--ids", "--output"])
        guard let idList = options.values["--ids"] else {
            throw UsageError("Give the photos to export with --ids ID1,ID2.")
        }
        guard let output = options.values["--output"] else {
            throw UsageError("Give a folder to export into with --output DIR.")
        }
        var ids: [String] = []
        for id in idList.split(separator: ",", omittingEmptySubsequences: false)
            .map({ $0.trimmingCharacters(in: .whitespaces) }) {
            guard !id.isEmpty else { throw UsageError("Separate photo IDs in --ids with single commas.") }
            if !ids.contains(id) { ids.append(id) }
        }
        self.init(ids: ids, output: Options.folder(output, in: workingDirectory))
    }
}

/// Names for exported files: the photo's original file name, numbered when the folder already has it.
public enum ExportNaming {
    /// A name inside the folder for a photo whose original file is called `original`, never one
    /// for which `isTaken` is true: `IMG_0001.HEIC`, then `IMG_0001-2.HEIC`, `IMG_0001-3.HEIC`, …
    public static func fileName(for original: String, isTaken: (String) -> Bool) -> String {
        var base = original.split(separator: "/").last.map(String.init) ?? ""
        base = base.replacingOccurrences(of: ":", with: "_")
        while base.hasPrefix(".") { base.removeFirst() }
        if base.isEmpty { base = "photo" }
        if !isTaken(base) { return base }
        let name = base as NSString
        let stem = name.deletingPathExtension, ext = name.pathExtension
        var number = 2
        while true {
            let candidate = ext.isEmpty ? "\(stem)-\(number)" : "\(stem)-\(number).\(ext)"
            if !isTaken(candidate) { return candidate }
            number += 1
        }
    }
}

/// What happened to one requested photo in `photos export`.
public struct ExportResult: Equatable {
    public enum Outcome: Equatable {
        case exported(URL)
        /// Not exported; the reason says why, for the user.
        case failed(String)
    }

    public let id: String
    public let outcome: Outcome

    public init(id: String, outcome: Outcome) {
        self.id = id
        self.outcome = outcome
    }

    /// The results as printed by `photos export`: `[{id, path} | {id, error}]`, in request order.
    public static func json(_ results: [ExportResult]) throws -> String {
        struct Entry: Encodable {
            let id: String
            let path: String?
            let error: String?
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(results.map { result in
            switch result.outcome {
            case .exported(let url): Entry(id: result.id, path: url.path, error: nil)
            case .failed(let reason): Entry(id: result.id, path: nil, error: reason)
            }
        })
        return String(decoding: data, as: UTF8.self)
    }

    /// A message for stderr when any photo failed, or nil when all were exported.
    public static func failureSummary(_ results: [ExportResult]) -> String? {
        let failed = results.filter { if case .failed = $0.outcome { true } else { false } }.count
        guard failed > 0 else { return nil }
        return "\(failed) of \(results.count) photos could not be exported; see the error for each in the JSON output."
    }

    /// The failure to exit with when any photo failed, or nil when all were exported.
    public static func failure(_ results: [ExportResult]) -> PhotosFailure? {
        failureSummary(results).map(PhotosFailure.partial)
    }
}
