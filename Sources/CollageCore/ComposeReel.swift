import Foundation

/// A parsed `compose-reel` command line.
public enum ReelInvocation {
    case help
    case version
    case compose(ReelRequest)
    case draft(ReelDraftRequest)

    public static let usage = """
        Usage: compose-reel --draft --output <draft.mp4> --plan <plan.json> --inputs <clips.json>
                            [--duration <seconds>] [options]
               compose-reel --output <reel.mp4> --edit-from <draft.mp4.edit.json> --inputs <clips.json>

        A --draft chooses which seconds of each of the plan's clips to play and writes them as an edit file
        beside the output, named after the whole output file: draft.mp4 gets draft.mp4.edit.json. The
        output itself is a low-resolution preview MP4 of that edit file (640 px on the long edge), fitted
        and titled as the final reel will be, for the user to watch. Beside it, draft.mp4.storyboard.jpg
        has one row per clip, in order, of the first, middle and last frames of its segment and its time
        range (in columns of rows when there are many), within 1024 px on the long edge like a
        collage draft, for the agent to check. It
        divides --duration among the clips, about 2 to 5 s each and longer for better clips, and plays the
        best-scoring stretch of each: sharp, steady, and with faces, scored on this Mac. A clip is never
        stretched past its own length; when the clips run short the shares grow to about 5 s, and then the
        edit file describes a shorter reel. When the plan has more clips than fit at 2 s each, the
        lowest-scoring ones are left out, as no_room; clips with a start and end in the plan are always
        kept. The plan is the edit file's shape, except that a clip's start and end may be left out for
        the draft to choose; any given are kept as written:
          {"title": "...", "subtitle": "...", "canvas": "portrait", "quality": 1080,
           "clips": [{"id": "ID1"}, {"id": "ID2", "start": 1.0, "end": 4.0}, ...]}
        A plan's clip may also give its date, copied from photos search: an ISO 8601 date such as
        "2026-12-24", that day on this Mac, or a date-time with its offset. When every clip played has
        one, they never go back, and they cover more than one day, the draft writes date labels into
        the edit file: on a clip where the date moves on, but never the opening clip, at least 8 s of
        reel after the last label. They are by day up to about a month and by month over longer, with
        the year when the dates cross one, in this Mac's language.

        The final run renders the clips an edit file names, in its order, into one reel: hard cuts at
        30 fps, as an SDR H.264 MP4, with each clip's own sound fading in and out at every cut. The reel
        fades to black over its last clip's final second, or final third if that clip is under 3 s,
        lettering and all, and its sound fades out with it, in place of that clip's short fade at the
        end; the fade adds no time. A draft's preview MP4 fades the same way. It scores nothing: it
        plays the edit file's segments as written, at its canvas and quality, so it takes no --canvas
        or --quality; to change them, set them in the plan and draft again. Writes a manifest
        beside it, named after the whole output file: reel.mp4 gets reel.mp4.manifest.json, recording
        the clips by Photos ID with their segments and date labels, the order, canvas, quality and title.

        The edit file is a JSON object, version 2:
          {"version": 2, "title": "...", "subtitle": "...", "canvas": "portrait", "quality": 1080,
           "clips": [{"id": "ID1", "start": 0.0, "end": 3.0}, {"id": "ID2", "start": 1.0, "end": 4.0,
                     "label": "Dec 24"}, ...]}
          clips     the clips by Photos ID in the order they play, each once; start and end are the
                    seconds of the clip to play; label, optional, is the clip's date label, drawn
                    exactly as written
          version   optional; an edit file of version 1 still renders, with no date labels
          canvas    portrait|landscape|square (default portrait): 1080x1920, 1920x1080 or 1080x1080
          quality   1080|2160 (default 1080); 2160 doubles the size
          subtitle  optional
        A clip close to the canvas's shape is cropped to fill it, aimed at the faces or subject on-device
        Vision finds in the middle of its segment (else its centre). One far from it, such as a
        landscape clip on a portrait canvas, is drawn whole over a blurred, enlarged copy of itself.
        The title and subtitle are drawn over the opening clip, in the collage title card's lettering,
        on a soft shade. They fade in over the first 0.25 s and out between 2 and 2.75 s, or sooner
        over a shorter opening clip, so they are gone before it ends. A clip's date label is drawn
        small in the lower-left corner, light with a soft shadow and no shade behind it. It fades in
        over the clip's first 0.25 s and out between 1.25 and 1.75 s, or sooner over a shorter clip.

        Options:
          --draft                             choose the segments and write the edit file, storyboard
                                              and preview MP4
          --plan <plan.json>                  the plan to draft from
          --duration <seconds>                the draft's target length (default 45)
          --edit-from <edit.json>             the edit file to render the final reel from
          --inputs <clips.json>               the JSON printed by `photos export-clips`
                                              ([{id, path} | {id, error, message}]). Its files must be
                                              for exactly the plan's or edit file's clip IDs
          --canvas portrait|landscape|square  a --draft's canvas, overriding the plan's
          --quality 1080|2160                 a --draft's quality, overriding the plan's

        Prints a JSON result once the reel is written: {status, output, manifest, width, height,
        duration, used, notUsed}. duration is in seconds; notUsed lists the clips left out, each as
        {id, reason, message}, with reason unreadable or segment_out_of_range.

        A draft prints {status, edit, storyboard, previewMP4, duration, target, shortfall, used,
        notUsed}: duration is the edit file's length and shortfall how many seconds short of --duration
        it is. notUsed lists the plan's clips left out, with reason unreadable, segment_out_of_range (a
        plan's end past the clip), too_short, no_usable_segment or no_room (more clips than --duration
        holds at 2 s each). A clip the preview MP4 could not render is listed too, with the render's
        reason, and left out of the edit file, so the final plays what the preview MP4 showed.

        Exit status: 0 success; 1 the command failed; 2 invalid command line, plan, edit file or --inputs
        list; 4 the reel or edit file was written without some clips (notUsed). On failure prints a
        message to stderr.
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
        try CollageCanvas.parse(options.values["--canvas"], default: fallback, for: "--canvas")
    }

    func quality(default fallback: ClipQuality) throws -> ClipQuality {
        try ClipQuality.parse(options.values["--quality"], default: fallback, for: "--quality")
    }

    /// The --inputs list's files by Photos ID, which must be for exactly `ids`, the clips of the edit
    /// file or plan.
    func files(for ids: [String], of kind: ReelDocumentKind) throws -> [String: URL] {
        guard let inputsPath = options.values["--inputs"], let inputsData = try contents("--inputs") else {
            throw UsageError(kind.missing)
        }
        // The export report's shape: an entry with an error has no file and is left out.
        struct Entry: Decodable {
            let id: String
            let path: String?
            let error: String?
        }
        guard let entries = try? JSONDecoder().decode([Entry].self, from: inputsData),
              entries.allSatisfy({ ($0.path == nil) != ($0.error == nil) }) else {
            throw UsageError("Invalid --inputs file \(inputsPath): it must be the JSON printed by photos export-clips, "
                             + "[{id, path} | {id, error, message}].")
        }
        var files: [String: URL] = [:]
        var listed: [String] = []
        for entry in entries {
            if let path = entry.path, files[entry.id] == nil {
                files[entry.id] = resolve(path)
                listed.append(entry.id)
            }
        }
        let missing = ids.filter { files[$0] == nil }
        let extra = listed.filter { !ids.contains($0) }
        guard missing.isEmpty, extra.isEmpty else {
            let name = kind.name
            var parts = ["The --inputs clips do not match \(name) \(options.values[kind.option] ?? "")."]
            if !missing.isEmpty { parts.append("Missing: \(missing.joined(separator: ", ")).") }
            if !extra.isEmpty { parts.append("Not in \(name): \(extra.joined(separator: ", ")).") }
            parts.append("Export exactly \(name)'s clips, or take the missing ones out of \(name).")
            throw UsageError(parts.joined(separator: " "))
        }
        return files
    }
}

/// `compose-reel`: which clips to play, which seconds of each, and where to write the reel.
public struct ReelRequest: Sendable {
    public var output: URL
    /// The edit file as read: the final reel is rendered exactly as it says.
    public var edit: ReelEdit
    /// The edit file's clips in order, each with its file and overlay: the edit file's title over the
    /// opening clip, unless replaced. The draft's preview MP4 renders its clips the same way, so it
    /// shows the title too.
    public var clips: [ReelClip]
    /// Draws each clip's frame onto the canvas; `ReelFitting.canvasFit` unless replaced.
    public var fit: ReelFit = ReelFitting.canvasFit
    /// Finds the subject a clip's crop aims at; on-device Vision unless replaced.
    public var detectSubjects: SubjectDetector = { VisionSubjects.detect(in: $0) }

    public var pixelSize: PixelSize { edit.settings.pixelSize }

    /// The manifest written beside the reel, named after the whole output file name.
    public var manifest: URL { output.appendingPathExtension("manifest.json") }

    init(_ line: ReelCommandLine) throws {
        output = line.output
        for option in ["--plan", "--duration"] where line.options.values[option] != nil {
            throw UsageError("\(option) is for a --draft. Render the final reel from the draft's edit file "
                             + "with --edit-from.")
        }
        for (option, field) in [("--canvas", "canvas"), ("--quality", "quality")] where line.options.values[option] != nil {
            throw UsageError("\(option) is for a --draft; the final reel is rendered exactly as the edit file says. "
                             + "Set the \(field) in the plan and draft again.")
        }
        guard let editPath = line.options.values["--edit-from"], let editData = try line.contents("--edit-from") else {
            throw UsageError(ReelDocumentKind.editFile.missing)
        }
        do {
            edit = try ReelEdit(json: editData)
        } catch let error as UsageError {
            throw UsageError("Invalid --edit-from file \(editPath): \(error.message)")
        }
        clips = edit.reelClips(files: try line.files(for: edit.ids, of: .editFile))
    }

    /// Renders the reel and writes it with its manifest.
    public func run() async throws -> ReelResult {
        let size = pixelSize
        let outcome = try await ReelRender.render(clips, to: output, size: size, fit: fit,
                                                  detectSubjects: detectSubjects)
        // The edit file's clips that played, as written: segments and date labels.
        let played = Set(outcome.used.map(\.id))
        let record = ReelManifest(settings: edit.settings, clips: edit.clips.filter { played.contains($0.id) })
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
                                            height: height, duration: duration.toMilliseconds,
                                            used: used, notUsed: notUsed))
    }

    /// The failure to exit with when clips were left out, or nil when every clip was used.
    public var failure: PhotosFailure? {
        guard !notUsed.isEmpty else { return nil }
        return .partial("\(notUsed.count) of \(used + notUsed.count) clips were left out of the reel; "
                        + "see notUsed in the JSON output.")
    }
}
