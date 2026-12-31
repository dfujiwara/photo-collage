import Foundation

/// `photos export`: which photos to copy, as original files, into which folder.
public struct ExportRequest {
    /// Photo IDs in the order given, without repeats.
    public let ids: [String]
    public let output: URL

    public init(ids: [String], output: URL) {
        self.ids = ids
        self.output = output
    }

    init(_ tokens: [String], workingDirectory: URL) throws {
        let options = try Options(tokens, command: "export", flags: [], values: ["--ids", "--output"])
        let ids = try options.ids(missing: "Give the photos to export with --ids ID1,ID2.")
        guard let output = options.values["--output"] else {
            throw UsageError("Give a folder to export into with --output DIR.")
        }
        self.init(ids: ids, output: Options.folder(output, in: workingDirectory))
    }
}

/// Names for exported files: the photo's original file name, numbered when the folder already has it.
public enum ExportNaming {
    /// A name inside the folder for a photo whose original file is called `original`, never one
    /// for which `isTaken` is true: `IMG_0001.HEIC`, then `IMG_0001-2.HEIC`, `IMG_0001-3.HEIC`, …
    public static func fileName(for original: String, isTaken: (String) -> Bool) -> String {
        numbered(safeName(original) ?? "photo", isTaken: isTaken)
    }

    /// A name inside the folder for a clip exported as a movie whose original file is called
    /// `original`, never one for which `isTaken` is true: `IMG_0001.MOV` becomes `IMG_0001.mov`,
    /// then `IMG_0001-2.mov`, …
    public static func clipFileName(for original: String, isTaken: (String) -> Bool) -> String {
        let stem = safeName(original).map { ($0 as NSString).deletingPathExtension } ?? ""
        return numbered((stem.isEmpty ? "clip" : stem) + ".mov", isTaken: isTaken)
    }

    /// The last path component of `original`, safe to use as a file name, or nil when nothing is left.
    private static func safeName(_ original: String) -> String? {
        var base = original.split(separator: "/").last.map(String.init) ?? ""
        base = base.replacingOccurrences(of: ":", with: "_")
        while base.hasPrefix(".") { base.removeFirst() }
        return base.isEmpty ? nil : base
    }

    /// `base`, or the first of `stem-2.ext`, `stem-3.ext`, … for which `isTaken` is false.
    private static func numbered(_ base: String, isTaken: (String) -> Bool) -> String {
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

/// What was exported, as an export report's failure summary names it.
enum ExportedItems: String {
    case photos, clips
}

/// What `photos export` did for each requested ID, in request order.
public struct ExportReport {
    public let results: [PhotoResult]
    private let items: ExportedItems

    public init(_ results: [PhotoResult]) {
        self.results = results
        items = .photos
    }

    /// What `photos export-clips` did for each requested clip ID, in request order.
    public init(clips results: [PhotoResult]) {
        self.results = results
        items = .clips
    }

    /// `[{id, path} | {id, error, message}]`, one per requested ID.
    public func json() throws -> String { try PhotoResult.json(results) }

    /// A message for stderr when any item failed, or nil when all were exported.
    public var failureSummary: String? {
        let failed = results.filter { $0.failure != nil }.count
        guard failed > 0 else { return nil }
        return "\(failed) of \(results.count) \(items.rawValue) could not be exported; see the error for each in the JSON output."
    }

    /// The failure to exit with when any item failed, or nil when all were exported.
    public var failure: PhotosFailure? {
        failureSummary.map(PhotosFailure.partial)
    }
}
