import Foundation

/// A command line the user needs to fix; the message says how.
public struct UsageError: LocalizedError, Equatable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

/// The Photo Collage tools' version, printed by `photos --version` and `compose-collage --version`.
public enum PhotoCollage {
    public static let version = "0.5.0"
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
    public init(
        _ tokens: [String], timeZone: TimeZone = .current,
        workingDirectory: URL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    ) throws {
        guard let command = tokens.first else { throw UsageError("Run photos --help for usage.") }
        let options = Array(tokens.dropFirst())
        if options == ["--help"] {
            self = .help
            return
        }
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
        let url =
            expanded.hasPrefix("/")
            ? URL(fileURLWithPath: expanded, isDirectory: isDirectory)
            : workingDirectory.appendingPathComponent(expanded, isDirectory: isDirectory)
        return url.standardizedFileURL
    }

    /// The photo IDs of an `--ids ID1,ID2` value in the order given, without repeats. Throws
    /// `missing` when there is no value, and rejects empty entries such as `A,,B` or `A,`.
    func ids(missing: String) throws -> [String] {
        guard let list = values["--ids"] else { throw UsageError(missing) }
        var ids: [String] = []
        for id in list.split(separator: ",", omittingEmptySubsequences: false)
            .map({ $0.trimmingCharacters(in: .whitespaces) })
        {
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
    init(
        _ tokens: [String], command: String?, tool: String = "photos", flags allowedFlags: Set<String>,
        values allowedValues: Set<String>, acceptsArguments: Bool = false
    ) throws {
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

/// A setting chosen by name from a fixed list, such as a canvas, print size, title-card corner or
/// clip quality, read the same way from a plan, an edit file or a command-line option.
extension CaseIterable where Self: RawRepresentable, RawValue: LosslessStringConvertible {
    /// The names to choose from, comma-separated, for messages.
    static var names: String { allCases.map { String($0.rawValue) }.joined(separator: ", ") }

    /// The choice `value` names, or `fallback` when none is given. `name` is the field or option the
    /// value came from, for the error.
    static func parse(_ value: String?, default fallback: Self, for name: String) throws -> Self {
        guard let value else { return fallback }
        guard let raw = RawValue(value), let choice = Self(rawValue: raw) else {
            throw UsageError("\(name) must be one of: \(names).")
        }
        return choice
    }
}
