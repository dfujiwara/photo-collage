import Foundation

/// A parsed `compose-reel` command line.
public enum ReelInvocation {
    case help
    case version
    case compose(ReelRequest)
    case draft(ReelDraftRequest)

    public static let usage = """
        Usage: compose-reel --output <reel.mp4> --edit-from <edit.json> --inputs <clips.json> [options]

        Renders the clips an edit file names, in its order, into one reel: hard cuts at 30 fps, as an SDR
        H.264 MP4, with each clip's own sound fading in and out at every cut. Writes a manifest beside it,
        named after the whole output file: reel.mp4 gets reel.mp4.manifest.json.

        The edit file is a JSON object:
          {"title": "...", "subtitle": "...", "canvas": "portrait", "quality": 1080,
           "clips": [{"id": "ID1", "start": 0.0, "end": 3.0}, ...]}
          clips     the clips by Photos ID in the order they play, each once; start and end are the
                    seconds of the clip to play
          canvas    portrait|landscape|square (default portrait): 1080x1920, 1920x1080 or 1080x1080
          quality   1080|2160 (default 1080); 2160 doubles the size
          subtitle  optional
        Every clip is scaled to cover the canvas and cropped to fill it, keeping its centre.

        Options:
          --edit-from <edit.json>             the edit file
          --inputs <clips.json>               the JSON printed by `photos export-clips`
                                              ([{id, path} | {id, error}]), or an array of
                                              {"file": "...", "photoID": "..."}. Its files must be for
                                              exactly the edit file's clip IDs
          --canvas portrait|landscape|square  overrides the edit file's canvas
          --quality 1080|2160                 overrides the edit file's quality

        Prints a JSON result once the reel is written: {status, output, manifest, width, height,
        duration, used, notUsed}. duration is in seconds; notUsed lists the clips left out, each as
        {id, reason, message}, with reason unreadable or segment_out_of_range.

        Exit status: 0 success; 1 the command failed; 2 invalid command line, edit file or --inputs list;
        4 the reel was written without some clips (notUsed). On failure prints a message to stderr.
        """
    public static let versionText = "compose-reel \(PhotoCollage.version)"

    /// Relative paths, on the command line and in an --inputs list, are resolved against `workingDirectory`.
    public init(_ tokens: [String],
                workingDirectory: URL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)) throws {
        switch tokens {
        case ["--help"], ["-h"]: self = .help
        case ["--version"]: self = .version
        default:
            let line = try ReelCommandLine(tokens, workingDirectory: workingDirectory)
            self = line.isDraft ? .draft(try ReelDraftRequest(line)) : .compose(try ReelRequest(line))
        }
    }
}

/// What a draft and a final `compose-reel` command line share: the options, the output path and the
/// --inputs list.
struct ReelCommandLine {
    let options: Options
    let workingDirectory: URL
    let output: URL
    var isDraft: Bool { options.flags.contains("--draft") }

    init(_ tokens: [String], workingDirectory: URL) throws {
        options = try Options(tokens, command: nil, tool: "compose-reel", flags: ["--draft"],
                              values: ["--output", "--edit-from", "--plan", "--inputs", "--duration", "--canvas",
                                       "--quality"],
                              acceptsArguments: true)
        self.workingDirectory = workingDirectory
        guard let output = options.values["--output"] else {
            throw UsageError("Give an --output path ending in .mp4.")
        }
        guard URL(fileURLWithPath: output).pathExtension.lowercased() == "mp4" else {
            throw UsageError("The --output path must end in .mp4.")
        }
        self.output = Options.file(output, in: workingDirectory)
        guard options.arguments.isEmpty else {
            throw UsageError("compose-reel takes its clips from \(isDraft ? "--plan" : "--edit-from") and --inputs, "
                             + "not as arguments: \(options.arguments[0]).")
        }
    }

    func resolve(_ path: String) -> URL { Options.file(path, in: workingDirectory) }

    /// The contents of the file an option names, or nil when the option is not given.
    func contents(_ option: String) throws -> Data? {
        guard let path = options.values[option] else { return nil }
        guard let data = FileManager.default.contents(atPath: resolve(path).path) else {
            throw UsageError("Could not read the \(option) file \(path).")
        }
        return data
    }

    func canvas(default fallback: CollageCanvas) throws -> CollageCanvas {
        try LayoutPlan.choice(options.values["--canvas"], default: fallback, for: "--canvas")
    }

    func quality(default fallback: ClipQuality) throws -> ClipQuality {
        try ReelEdit.quality(options.values["--quality"], default: fallback, for: "--quality")
    }

    /// The --inputs list's files by Photos ID, which must be for exactly `ids`. `document` names the
    /// edit file or plan the IDs come from, in full and in short.
    func files(for ids: [String], missing: String, document: String, documentShort: String) throws -> [String: URL] {
        guard let inputsPath = options.values["--inputs"], let inputsData = try contents("--inputs") else {
            throw UsageError(missing)
        }
        let inputs: CollageInputList
        do {
            inputs = try CollageInputList(json: inputsData)
        } catch let error as CollageError {
            throw UsageError("Invalid --inputs file \(inputsPath): \(error.localizedDescription)")
        }
        var files: [String: URL] = [:]
        var listed: [String] = []
        for clip in inputs.photos {
            if let id = clip.photoID, files[id] == nil {
                files[id] = resolve(clip.file)
                listed.append(id)
            }
        }
        let missing = ids.filter { files[$0] == nil }
        let extra = listed.filter { !ids.contains($0) }
        guard missing.isEmpty, extra.isEmpty else {
            var parts = ["The --inputs clips do not match \(document)."]
            if !missing.isEmpty { parts.append("Missing: \(missing.joined(separator: ", ")).") }
            if !extra.isEmpty { parts.append("Not in \(documentShort): \(extra.joined(separator: ", ")).") }
            parts.append("Export exactly \(documentShort)'s clips, or take the missing ones out of \(documentShort).")
            throw UsageError(parts.joined(separator: " "))
        }
        return files
    }
}

/// `compose-reel`: which clips to play, which seconds of each, and where to write the reel.
public struct ReelRequest: Sendable {
    public var output: URL
    /// The edit file as read, with any --canvas and --quality applied.
    public var edit: ReelEdit
    /// The edit file's clips in order, each with its file.
    public var segments: [ReelSegment]
    /// Draws each clip's frame onto the canvas; crop-to-fill unless replaced.
    public var fit: ReelFit = ReelFitting.cropToFill
    /// Draws over each finished frame; nothing unless set.
    public var overlay: ReelOverlay?

    public var pixelSize: PixelSize { reelPixelSize(canvas: edit.canvas, quality: edit.quality) }

    /// The manifest written beside the reel, named after the whole output file name.
    public var manifest: URL { output.appendingPathExtension("manifest.json") }

    init(_ line: ReelCommandLine) throws {
        output = line.output
        for option in ["--plan", "--duration"] where line.options.values[option] != nil {
            throw UsageError("\(option) is for a --draft. Render the final reel from the draft's edit file "
                             + "with --edit-from.")
        }
        guard let editPath = line.options.values["--edit-from"], let editData = try line.contents("--edit-from") else {
            throw UsageError("Give an --edit-from file and the --inputs list of files for its clips.")
        }
        do {
            edit = try ReelEdit(json: editData)
        } catch let error as UsageError {
            throw UsageError("Invalid --edit-from file \(editPath): \(error.message)")
        }
        edit.canvas = try line.canvas(default: edit.canvas)
        edit.quality = try line.quality(default: edit.quality)
        let files = try line.files(for: edit.ids, missing: "Give an --edit-from file and the --inputs list of files for its clips.",
                                   document: "the edit file \(editPath)", documentShort: "the edit file")
        segments = edit.clips.map { ReelSegment(id: $0.id, file: files[$0.id]!, start: $0.start, end: $0.end) }
    }

    /// Renders the reel and writes it with its manifest.
    public func run() async throws -> ReelResult {
        let size = pixelSize
        let outcome = try await ReelRender.render(segments, to: output, size: size, fit: fit, overlay: overlay)
        let record = ReelManifest(title: edit.title, subtitle: edit.subtitle, canvas: edit.canvas,
                                  quality: edit.quality,
                                  clips: outcome.used.map {
                                      ReelManifest.Clip(id: $0.id, file: $0.file.path, start: $0.start, end: $0.end)
                                  })
        try record.write(to: manifest)
        return ReelResult(output: output, manifest: manifest, width: size.width, height: size.height,
                          duration: outcome.duration, used: outcome.used.count, notUsed: outcome.notUsed)
    }
}

/// What `compose-reel` wrote.
public struct ReelResult: Equatable {
    public let output: URL
    public let manifest: URL
    public let width: Int
    public let height: Int
    /// The reel's length in seconds.
    public let duration: Double
    /// How many clips the reel plays.
    public let used: Int
    /// The edit file's clips left out, with reasons.
    public let notUsed: [ReelClipFailure]

    /// `{status, output, manifest, width, height, duration, used, notUsed}`.
    public func json() throws -> String {
        struct Result: Encodable {
            let status = "ok"
            let output: String
            let manifest: String
            let width: Int
            let height: Int
            let duration: Double
            let used: Int
            let notUsed: [ReelClipFailure]

            enum CodingKeys: CodingKey { case status, output, manifest, width, height, duration, used, notUsed }
        }
        return try JSONOutput.string(Result(output: output.path, manifest: manifest.path, width: width,
                                            height: height, duration: (duration * 1000).rounded() / 1000,
                                            used: used, notUsed: notUsed))
    }

    /// The failure to exit with when clips were left out, or nil when every clip was used.
    public var failure: PhotosFailure? {
        guard !notUsed.isEmpty else { return nil }
        return .partial("\(notUsed.count) of \(used + notUsed.count) clips were left out of the reel; "
                        + "see notUsed in the JSON output.")
    }
}
