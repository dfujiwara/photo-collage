import Foundation

/// The `--quality` of a reel: the resolution clips are requested at from Photos, and later rendered at.
public enum ClipQuality: Int, Sendable, CaseIterable {
    case hd1080 = 1080
    case uhd2160 = 2160

    /// Parses a quality given as its number, or `fallback` when none is given. `name` is the option
    /// or field the value came from, for the error.
    static func parse(_ value: String?, default fallback: ClipQuality, for name: String) throws -> ClipQuality {
        guard let value else { return fallback }
        guard let number = Int(value), let quality = ClipQuality(rawValue: number) else {
            throw UsageError("\(name) must be one of: \(allCases.map { String($0.rawValue) }.joined(separator: ", ")).")
        }
        return quality
    }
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
        let quality = try ClipQuality.parse(options.values["--quality"], default: .hd1080, for: "--quality")
        self.init(ids: ids, quality: quality, output: Options.folder(output, in: workingDirectory))
    }
}
