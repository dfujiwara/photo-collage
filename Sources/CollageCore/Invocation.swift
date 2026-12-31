import Foundation

/// A command line the user needs to fix; the message says how.
public struct UsageError: LocalizedError, Equatable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

/// The Photo Collage tools' version, printed by `photos --version` and `compose-collage --version`.
public enum PhotoCollage {
    public static let version = "0.4.0"
}

/// A parsed `photos` command line.
public enum PhotosInvocation {
    case help
    case version
    case search(SearchRequest)
    case thumbnails(ThumbnailsRequest)
    case albums
    case export(ExportRequest)
    case exportClips(ClipExportRequest)
    case metadata(id: String)
    case fingerprint

    public static let usage = """
        Usage:
          photos search (--from YYYY-MM-DD --to YYYY-MM-DD | --year YYYY) [--favorites] [--album ID] [--limit N]
                        [--media photo|video|live]
              Print matching photos as a JSON array of {id, date, width, height, favorite}.
              Dates are inclusive, in the Mac's local calendar. Screenshots and hidden photos
              are excluded. --album keeps only photos in that album. --limit samples across
              the whole range.
              --media chooses what to list, comma-separated (default photo): photo is a still
              image, including a Live Photo's still; video is a video; live is a Live Photo's
              motion. Videos and Live Photo motion are clips. With anything but photo alone,
              results are {id, date, width, height, favorite, kind, duration}: kind is photo,
              video or live, and each clip has duration in seconds. A live clip also has
              durationEstimated true: its duration is an estimate, about 3, not its motion's
              measured length, which may be shorter or longer (photos metadata measures it).
              A Live Photo is listed once for each of photo and live asked for.
              Screen recordings are never listed as videos. Filters and --limit apply to every kind.
          photos thumbnails --ids ID1,ID2 [--size 512] [--media photo|live] --output DIR
              Write a small, upright JPEG preview of each photo's original, unedited image to DIR
              (longest edge at most --size pixels, 16-2048) and print a JSON array of {id, path}
              or {id, error, message}. Clip IDs from search --media get one upright
              frame from the middle of each clip: a video's with its Photos edits applied. A
              Live Photo is previewed from its still (--media photo, the default) or, with
              --media live, from the middle of its motion as photos export-clips writes it.
              Exits nonzero when no preview could be written.
          photos albums
              Print the user's albums as a JSON array of {id, title, photoCount}.
          photos export --ids ID1,ID2 --output DIR
              Copy the original full-resolution files of the given photos into DIR, downloading
              from iCloud if needed. Existing files are never overwritten. Prints a JSON array of
              {id, path} or {id, error, message}; exits nonzero if any photo could not be exported.
          photos export-clips --ids ID1,ID2 [--quality 1080|2160] --output DIR
              Write each clip (a video, or a Live Photo's motion) into DIR as a .mov with the
              edits made in Photos applied (trims, slo-mo), scaled to fit 1920x1080 (--quality
              1080, the default) or 3840x2160 (--quality 2160) instead of the full original.
              Downloads from iCloud if needed and never overwrites files. Prints and exits like
              photos export; a still photo fails with not_a_clip.
          photos metadata --id ID
              Print one photo as JSON {id, date, width, height, favorite, latitude, longitude}.
              date is the capture time in ISO 8601 with the Mac's UTC offset; latitude and
              longitude are null when the photo has no location. A clip also has kind and duration
              as in photos search; a Live Photo is described as a live clip, whose duration is its
              motion's measured length, with durationEstimated false. If the motion can't be
              loaded, duration is the estimate and durationEstimated is true.
          photos fingerprint
              Print a summary of the whole library as JSON {albums, assets, digest, lastModified}.
              Run it before and after other commands: the output is the same unless something
              in the library was added, removed or edited.
          photos --help | --version

        Exit status: 0 success; 1 the command failed; 2 invalid command line; 3 Photos access is
        not allowed; 4 some items failed (thumbnails, export, export-clips), the JSON gives each one's
        reason.
        """
    public static let versionText = "photos \(PhotoCollage.version)"

    /// Relative paths are resolved against `workingDirectory`.
    public init(_ tokens: [String], timeZone: TimeZone = .current,
                workingDirectory: URL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)) throws {
        guard let command = tokens.first else { throw UsageError("Run photos --help for usage.") }
        let options = Array(tokens.dropFirst())
        if options == ["--help"] { self = .help; return }
        switch command {
        case "--help" where options.isEmpty, "help" where options.isEmpty:
            self = .help
        case "--version" where options.isEmpty:
            self = .version
        case "search":
            self = .search(try SearchRequest(options, timeZone: timeZone))
        case "thumbnails":
            self = .thumbnails(try ThumbnailsRequest(options, workingDirectory: workingDirectory))
        case "albums":
            _ = try Options(options, command: command, flags: [], values: [])
            self = .albums
        case "fingerprint":
            _ = try Options(options, command: command, flags: [], values: [])
            self = .fingerprint
        case "export":
            self = .export(try ExportRequest(options, workingDirectory: workingDirectory))
        case "export-clips":
            self = .exportClips(try ClipExportRequest(options, workingDirectory: workingDirectory))
        case "metadata":
            let parsed = try Options(options, command: command, flags: [], values: ["--id"])
            guard let id = parsed.values["--id"] else {
                throw UsageError("Give a photo ID with --id, as printed by photos search.")
            }
            self = .metadata(id: id)
        default:
            throw UsageError("Unknown command \(command). Run photos --help for usage.")
        }
    }
}

/// `--name value` options and bare `--flag`s, each given at most once, and, where the command
/// takes them, plain arguments. A value may not start with `--`, so a forgotten value isn't
/// mistaken for the next option.
struct Options {
    /// A folder named on the command line: `~` expanded, relative paths taken from `workingDirectory`.
    static func folder(_ path: String, in workingDirectory: URL) -> URL {
        resolve(path, in: workingDirectory, isDirectory: true)
    }

    /// A file named on the command line: `~` expanded, relative paths taken from `workingDirectory`.
    static func file(_ path: String, in workingDirectory: URL) -> URL {
        resolve(path, in: workingDirectory, isDirectory: false)
    }

    /// The contents of the file an option names, relative to `workingDirectory`, or nil when the
    /// option is not given.
    func contents(_ option: String, in workingDirectory: URL) throws -> Data? {
        guard let path = values[option] else { return nil }
        guard let data = FileManager.default.contents(atPath: Self.file(path, in: workingDirectory).path) else {
            throw UsageError("Could not read the \(option) file \(path).")
        }
        return data
    }

    private static func resolve(_ path: String, in workingDirectory: URL, isDirectory: Bool) -> URL {
        let expanded = NSString(string: path).expandingTildeInPath
        let url = expanded.hasPrefix("/") ? URL(fileURLWithPath: expanded, isDirectory: isDirectory)
            : workingDirectory.appendingPathComponent(expanded, isDirectory: isDirectory)
        return url.standardizedFileURL
    }

    /// The photo IDs of an `--ids ID1,ID2` value in the order given, without repeats. Throws
    /// `missing` when there is no value, and rejects empty entries such as `A,,B` or `A,`.
    func ids(missing: String) throws -> [String] {
        guard let list = values["--ids"] else { throw UsageError(missing) }
        var ids: [String] = []
        for id in list.split(separator: ",", omittingEmptySubsequences: false)
            .map({ $0.trimmingCharacters(in: .whitespaces) }) {
            guard !id.isEmpty else { throw UsageError("Separate photo IDs in --ids with single commas.") }
            if !ids.contains(id) { ids.append(id) }
        }
        return ids
    }

    var values: [String: String] = [:]
    var flags: Set<String> = []
    /// Plain arguments in the order given, when `acceptsArguments`.
    var arguments: [String] = []

    /// `command` is the subcommand of `tool`, if it has subcommands; both name it in error messages.
    init(_ tokens: [String], command: String?, tool: String = "photos", flags allowedFlags: Set<String>,
         values allowedValues: Set<String>, acceptsArguments: Bool = false) throws {
        var remaining = tokens[...]
        while let token = remaining.popFirst() {
            if acceptsArguments && !token.hasPrefix("--") {
                arguments.append(token)
                continue
            }
            guard allowedFlags.contains(token) || allowedValues.contains(token) else {
                let name = command.map { "\(tool) \($0)" } ?? tool
                throw UsageError("Unknown option \(token) for \(name). Run \(tool) --help for usage.")
            }
            guard values[token] == nil, !flags.contains(token) else { throw UsageError("Give \(token) only once.") }
            if allowedFlags.contains(token) {
                flags.insert(token)
            } else {
                guard let value = remaining.popFirst(), !value.hasPrefix("--") else {
                    throw UsageError("Give a value after \(token).")
                }
                values[token] = value
            }
        }
    }
}

/// `photos search`: which photos to list from the library.
public struct SearchRequest {
    public let window: DateWindow
    public let favoritesOnly: Bool
    /// When set, at most this many results, sampled across the whole window.
    public let limit: Int?
    /// When set, only photos in the album with this local identifier.
    public let album: String?
    /// Which kinds of item to list: still photos, clips, or both.
    public let media: Set<MediaKind>

    public init(window: DateWindow, favoritesOnly: Bool = false, limit: Int? = nil, album: String? = nil,
                media: Set<MediaKind> = [.photo]) {
        self.window = window
        self.favoritesOnly = favoritesOnly
        self.limit = limit
        self.album = album
        self.media = media
    }

    /// The matching photos in date order, never screen recordings. `albumMembers` holds the IDs of
    /// the photos in `album`, when set.
    public func results(_ candidates: [Candidate], albumMembers: Set<String>? = nil) -> [Candidate] {
        let matches = candidates.filter {
            media.contains($0.kind) && !$0.screenRecording && window.contains($0.date) && (!favoritesOnly || $0.favorite)
                && albumMembers?.contains($0.id) != false
        }
        guard let limit else { return matches.sorted(by: Candidate.byDate) }
        return CandidatePool.sample(matches, in: window, limit: limit)
    }

    /// The results as printed by `photos search`: `[{id, date, width, height, favorite}]`,
    /// with `date` as YYYY-MM-DD in the given (local) calendar. When `media` is anything but photos
    /// alone, every result also has `kind`, each clip its `duration` in seconds, and each live clip
    /// `durationEstimated`.
    public static func json(_ results: [Candidate], media: Set<MediaKind> = [.photo],
                            timeZone: TimeZone = .current) throws -> String {
        struct Result: Encodable {
            let id: String
            let date: String
            let width: Int
            let height: Int
            let favorite: Bool
            let kind: MediaKind?
            let duration: Double?
            let durationEstimated: Bool?
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        // Photos alone print exactly as before --media existed, which the collage skill relies on.
        let showKind = media != [.photo]
        return try JSONOutput.string(results.map {
            Result(id: $0.id, date: formatter.string(from: $0.date), width: $0.width, height: $0.height,
                   favorite: $0.favorite, kind: showKind ? $0.kind : nil,
                   duration: showKind ? $0.length?.seconds : nil,
                   durationEstimated: showKind ? $0.length?.estimatedFlag(for: $0.kind) : nil)
        })
    }

    init(_ tokens: [String], timeZone: TimeZone) throws {
        let options = try Options(tokens, command: "search", flags: ["--favorites"],
                                  values: ["--from", "--to", "--year", "--limit", "--album", "--media"])
        let from = options.values["--from"], to = options.values["--to"], year = options.values["--year"]
        let window: DateWindow
        switch (year, from, to) {
        case (let year?, nil, nil):
            window = try DateWindow(year: year, timeZone: timeZone)
        case (nil, let from?, let to?):
            window = try DateWindow(from: from, through: to, timeZone: timeZone)
        case (.some, _, _):
            throw UsageError("Use either --year or --from and --to, not both.")
        default:
            throw UsageError("Give a date range with --from and --to, or with --year.")
        }
        var limit: Int?
        if let text = options.values["--limit"] {
            guard let value = Int(text), value >= 1 else {
                throw UsageError("Use a whole number of 1 or more for --limit.")
            }
            limit = value
        }
        var media: Set<MediaKind> = [.photo]
        if let list = options.values["--media"] {
            media = try Set(list.split(separator: ",", omittingEmptySubsequences: false).map { name in
                guard let kind = MediaKind(rawValue: String(name)) else {
                    throw UsageError("Use photo, video or live, separated by commas, for --media.")
                }
                return kind
            })
        }
        self.init(window: window, favoritesOnly: options.flags.contains("--favorites"), limit: limit,
                  album: options.values["--album"], media: media)
    }
}
