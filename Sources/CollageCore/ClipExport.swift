import Foundation

/// The `--quality` of a reel: the resolution clips are requested at from Photos, and later rendered at.
public enum ClipQuality: Int, Sendable, CaseIterable {
    case hd1080 = 1080
    case uhd2160 = 2160
}

/// `photos export-clips`: which clips (videos and Live Photo motion) to export, with the user's
/// Photos edits applied, at about which resolution, into which folder.
public struct ClipExportRequest {
    /// Clip IDs in the order given, without repeats.
    public let ids: [String]
    public let quality: ClipQuality
    public let output: URL

    public init(ids: [String], quality: ClipQuality = .hd1080, output: URL) {
        self.ids = ids
        self.quality = quality
        self.output = output
    }

    init(_ tokens: [String], workingDirectory: URL) throws {
        let options = try Options(tokens, command: "export-clips", flags: [],
                                  values: ["--ids", "--quality", "--output"])
        let ids = try options.ids(missing: "Give the clips to export with --ids ID1,ID2.")
        guard let output = options.values["--output"] else {
            throw UsageError("Give a folder to export into with --output DIR.")
        }
        guard let quality = ClipQuality(rawValue: Int(options.values["--quality"] ?? "1080") ?? 0) else {
            throw UsageError("Use 1080 or 2160 for --quality.")
        }
        self.init(ids: ids, quality: quality, output: Options.folder(output, in: workingDirectory))
    }
}
