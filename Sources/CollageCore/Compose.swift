import Foundation

/// A parsed `compose-collage` command line.
public enum ComposeInvocation {
    case help
    case version
    case compose(ComposeRequest)

    public static let usage = """
        Usage: compose-collage --output <draft.jpg> --plan <plan.json> --inputs <previews.json> --draft [--seed N]
               compose-collage --output <collage.jpg|collage.pdf> --layout-from <draft.jpg.layout.json> --inputs <photos.json>
               compose-collage --output <collage.jpg|collage.pdf> --plan <plan.json> --inputs <photos.json> [options]
               compose-collage --output <collage.jpg|collage.pdf> --manifest <manifest.json>

        Renders the photos a layout plan names into one collage at 300 dpi and writes a manifest beside
        it, named after the whole output file: collage.jpg gets collage.jpg.manifest.json and collage.pdf
        gets collage.pdf.manifest.json, so a JPEG and a PDF of the same collage keep separate manifests.
        An --output ending in .pdf writes a printable one-page PDF whose page is the print size;
        otherwise .jpg or .jpeg writes a JPEG. Both use the same arrangement.

        The plan is a JSON object:
          {"title": "...", "subtitle": "...", "canvas": "landscape", "printSize": "12x8",
           "order": ["ID1", "ID2", ...], "featured": ["ID1"], "titleCorner": "top-left"}
          order       1-20 Photos IDs in reading order
          featured    1-3 IDs from order, drawn large; the other photos are drawn smaller around them
          titleCorner top-left|top-right|bottom-left|bottom-right: where the title card goes
          canvas      landscape|portrait|square (default landscape)
          printSize   6x4|12x8|18x12, inches, long edge first (default 12x8)
          subtitle    optional
        Every photo is cropped to fill its frame, on a warm off-white background. The smaller photos are
        white-bordered prints, slightly tilted and overlapping; --seed fixes their tilts, overlap and
        offsets, so the same plan and seed always give the same collage from the same files.

        Options:
          --plan <plan.json>                  the layout plan
          --inputs <photos.json>              the JSON printed by `photos export` or `photos thumbnails`
                                              ([{id, path} | {id, error}]), or an array of
                                              {"file": "...", "photoID": "..."}; each plan ID is drawn
                                              from its file in this list
          --canvas landscape|portrait|square  overrides the plan's canvas
          --print-size 6x4|12x8|18x12         overrides the plan's print size
          --seed <N>                          a whole number that fixes the scatter (default \(Collage.defaultSeed));
                                              recorded in the manifest
          --draft                             render a small JPEG (1024 px on the long edge) of the same
                                              arrangement and write no manifest; give it the
                                              `photos thumbnails` list as --inputs. Writes the layout
                                              beside the draft: draft1.jpg gets draft1.jpg.layout.json
          --layout-from <file>                render the final collage from a draft's layout file, at
                                              exactly the draft's placements, with its plan and seed. The
                                              --inputs files must be for exactly the layout's photo IDs.
                                              Takes only --output, --inputs and --print-size
          --manifest <file>                   re-render the photos at the placements recorded in an
                                              earlier manifest; takes only --output

        Prints a JSON result once the collage is written: {status, output, format, manifest, layout,
        width, height, used, skipped, notExported, featuredMissing}. manifest is null for a draft and
        layout is null for anything but a draft; skipped lists files that could not be read,
        notExported lists the plan IDs that have no file in the --inputs list, and featuredMissing lists
        the featured IDs among them. With --layout-from or --manifest, a photo that cannot be read
        leaves its place empty.

        Exit status: 0 success; 1 the command failed; 2 invalid command line, plan, --inputs list, layout
        file or manifest; 4 the collage was written without some photos (skipped or notExported). On
        failure prints a message to stderr.
        """
    public static let versionText = "compose-collage \(PhotoCollage.version)"

    /// Relative paths, on the command line and in an --inputs list, are resolved against `workingDirectory`.
    public init(_ tokens: [String],
                workingDirectory: URL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)) throws {
        switch tokens {
        case ["--help"], ["-h"]: self = .help
        case ["--version"]: self = .version
        default: self = .compose(try ComposeRequest(tokens, workingDirectory: workingDirectory))
        }
    }
}

/// `compose-collage`: which photos to render, how they are arranged, and where to write the collage.
public struct ComposeRequest: Sendable {
    public var output: URL
    public var format: CollageFormat
    /// The photos to draw, in the plan's order (or the recorded layout's), each with a file.
    public var photos: [CollagePhoto]
    public var plan: LayoutPlan
    /// Fixes the smaller prints' tilts, overlap and offsets.
    public var seed = Collage.defaultSeed
    /// Placements recorded by a draft's layout file or a manifest: drawn as they are, with no new
    /// arrangement and no subject detection. Nil arranges the photos from the plan.
    public var recorded: RecordedLayout?
    /// Render a small JPEG of the same arrangement and its layout file, and write no manifest.
    public var draft = false
    /// Plan IDs with no file in the --inputs list, in the plan's order.
    public var notExported: [String] = []
    /// Finds faces and subjects in each decoded photo; on-device Vision unless replaced.
    public var detectSubjects: SubjectDetector = { VisionSubjects.detect(in: $0) }

    public var settings: CollageSettings { plan.settings }

    /// The collage's dimensions in pixels: the print size at 300 dpi, or a draft's.
    public var pixelSize: PixelSize { draft ? settings.draftPixelSize : settings.pixelSize }

    /// The manifest written beside the collage, named after the whole output file name; none for a draft.
    public var manifest: URL? { draft ? nil : output.appendingPathExtension("manifest.json") }

    /// The layout file written beside a draft, named after the whole draft file name; none otherwise.
    public var layoutFile: URL? { draft ? output.appendingPathExtension("layout.json") : nil }

    static let removedOptions = [
        "--layout": "--layout was removed: compose-collage has one layout, arranged by the --plan file.",
        "--background": "--background was removed: every collage is drawn on a warm off-white background.",
    ]

    init(_ tokens: [String], workingDirectory: URL) throws {
        if let removed = tokens.compactMap({ Self.removedOptions[$0] }).first { throw UsageError(removed) }
        let options = try Options(tokens, command: nil, tool: "compose-collage", flags: ["--draft"],
                                  values: ["--output", "--plan", "--inputs", "--manifest", "--layout-from",
                                           "--canvas", "--print-size", "--seed"],
                                  acceptsArguments: true)
        func resolve(_ path: String) -> URL { Options.file(path, in: workingDirectory) }
        func contents(_ option: String) throws -> Data? {
            guard let path = options.values[option] else { return nil }
            guard let data = FileManager.default.contents(atPath: resolve(path).path) else {
                throw UsageError("Could not read the \(option) file \(path).")
            }
            return data
        }
        /// The --inputs list's files by Photos ID, and the IDs in the order listed.
        func inputFiles() throws -> (files: [String: String], ids: [String])? {
            guard let data = try contents("--inputs") else { return nil }
            let inputs: CollageInputList
            do {
                inputs = try CollageInputList(json: data)
            } catch let error as CollageError {
                throw UsageError("Invalid --inputs file \(options.values["--inputs"]!): \(error.localizedDescription)")
            }
            var files: [String: String] = [:]
            var ids: [String] = []
            for photo in inputs.photos {
                if let id = photo.photoID, files[id] == nil {
                    files[id] = resolve(photo.file).path
                    ids.append(id)
                }
            }
            return (files, ids)
        }
        func printSize(_ plan: inout LayoutPlan) throws {
            plan.printSize = try LayoutPlan.choice(options.values["--print-size"], default: plan.printSize,
                                                   for: "--print-size")
        }

        guard let output = options.values["--output"] else {
            throw UsageError("Give an --output path ending in .jpg or .pdf.")
        }
        switch URL(fileURLWithPath: output).pathExtension.lowercased() {
        case "jpg", "jpeg": format = .jpeg
        case "pdf": format = .pdf
        default: throw UsageError("The --output path must end in .jpg, .jpeg, or .pdf.")
        }
        self.output = resolve(output)
        draft = options.flags.contains("--draft")
        if draft {
            guard options.values["--manifest"] == nil else {
                throw UsageError("--draft renders from a --plan and --inputs; it cannot re-render a --manifest.")
            }
            guard options.values["--layout-from"] == nil else {
                throw UsageError("--draft renders from a --plan and --inputs; give --layout-from only for the final collage.")
            }
            guard format == .jpeg else {
                throw UsageError("A --draft is a JPEG; give an --output path ending in .jpg or .jpeg.")
            }
        }
        guard options.arguments.isEmpty else {
            throw UsageError("compose-collage takes its photos from --plan and --inputs, not as arguments: "
                             + "\(options.arguments[0]).")
        }

        if let manifest = options.values["--manifest"] {
            guard options.values.count == 2 else {
                throw UsageError("--manifest already records the photos and plan; give only --output with it.")
            }
            let read: CollageManifest
            do {
                read = try CollageManifest.read(from: resolve(manifest))
            } catch let error as CollageError {
                throw UsageError(error.localizedDescription + " Make the collage again from its plan; manifests "
                                 + "from older versions of compose-collage cannot be re-rendered.")
            }
            photos = read.photos
            plan = read.plan
            seed = read.seed
            recorded = read.layout
            return
        }

        if let layoutPath = options.values["--layout-from"] {
            let allowed: Set<String> = ["--output", "--layout-from", "--inputs", "--print-size"]
            guard options.values.keys.allSatisfy(allowed.contains) else {
                throw UsageError("--layout-from records the plan and seed; give only --output, --inputs and "
                                 + "optionally --print-size with it.")
            }
            let file = try LayoutFile.read(from: resolve(layoutPath), name: layoutPath)
            guard let inputs = try inputFiles() else {
                throw UsageError("Give the --inputs list of files for the layout's photos.")
            }
            let missing = file.layout.ids.filter { inputs.files[$0] == nil }
            let extra = inputs.ids.filter { !file.layout.ids.contains($0) }
            guard missing.isEmpty, extra.isEmpty else {
                var parts = ["The --inputs photos do not match the layout file \(layoutPath)."]
                if !missing.isEmpty { parts.append("Missing: \(missing.joined(separator: ", ")).") }
                if !extra.isEmpty { parts.append("Not in the layout: \(extra.joined(separator: ", ")).") }
                parts.append("Render the drafts again from the photos you have.")
                throw UsageError(parts.joined(separator: " "))
            }
            plan = file.plan
            try printSize(&plan)
            seed = file.seed
            recorded = file.layout
            photos = file.layout.ids.map { CollagePhoto(file: inputs.files[$0]!, photoID: $0) }
            return
        }

        if let text = options.values["--seed"] {
            guard let value = Int(text) else { throw UsageError("--seed must be a whole number, such as 1.") }
            seed = value
        }
        guard let planData = try contents("--plan"), let inputs = try inputFiles() else {
            throw UsageError("Give a --plan file and the --inputs list of files for its photos.")
        }
        do {
            plan = try LayoutPlan(json: planData)
        } catch let error as UsageError {
            throw UsageError("Invalid --plan file \(options.values["--plan"]!): \(error.message)")
        }
        plan.canvas = try LayoutPlan.choice(options.values["--canvas"], default: plan.canvas, for: "--canvas")
        try printSize(&plan)
        photos = []
        for id in plan.order {
            if let file = inputs.files[id] {
                photos.append(CollagePhoto(file: file, photoID: id))
            } else {
                notExported.append(id)
            }
        }
    }

    /// Renders the collage and writes it with its manifest, or a draft with its layout file. Vision
    /// blocks its thread, so from async code call the async `run()`, which keeps it off Swift's
    /// concurrency pool.
    @available(*, noasync, message: "Vision blocks its thread; call run() with await instead.")
    public func run() throws -> ComposeResult {
        let render = try recorded.map {
            try Collage.render(photos, recorded: $0, plan: plan, seed: seed, format: format, draft: draft)
        } ?? Collage.render(photos, plan: plan, seed: seed, format: format, draft: draft,
                            detectSubjects: detectSubjects)
        do {
            try render.data.write(to: output, options: .atomic)
        } catch {
            throw CollageError.cannotWrite(output.path)
        }
        if let manifest { try render.manifest.write(to: manifest) }
        if let layoutFile { try render.layoutFile.write(to: layoutFile) }
        let pixels = pixelSize
        return ComposeResult(output: output, format: render.format, manifest: manifest, layout: layoutFile,
                             width: pixels.width, height: pixels.height, used: render.used.count,
                             skipped: render.skipped.map(\.file), notExported: notExported,
                             featuredMissing: plan.featured.filter { !render.plan.featured.contains($0) })
    }

    /// Runs `run()` on a dispatch queue of its own, outside Swift's concurrency pool, so Vision
    /// never blocks a thread that other tasks need.
    public func run() async throws -> ComposeResult {
        try await withCheckedThrowingContinuation { continuation in
            Self.renderQueue.async {
                continuation.resume(with: Result { try self.run() })
            }
        }
    }

    private static let renderQueue = DispatchQueue(label: "compose-collage.render")
}

/// What `compose-collage` wrote.
public struct ComposeResult: Equatable {
    public let output: URL
    public let format: CollageFormat
    /// Nil for a draft, which writes no manifest.
    public let manifest: URL?
    /// The layout file beside a draft; nil for anything else.
    public let layout: URL?
    public let width: Int
    public let height: Int
    /// How many photos the collage holds.
    public let used: Int
    /// Files that could not be read as images.
    public let skipped: [String]
    /// Plan IDs with no file in the --inputs list.
    public let notExported: [String]
    /// The plan's featured IDs that are not drawn large because their photo is missing.
    public let featuredMissing: [String]

    /// `{status, output, format, manifest, layout, width, height, used, skipped, notExported, featuredMissing}`.
    public func json() throws -> String {
        struct Result: Encodable {
            let status = "ok"
            let output: String
            let format: CollageFormat
            let manifest: String?
            let layout: String?
            let width: Int
            let height: Int
            let used: Int
            let skipped: [String]
            let notExported: [String]
            let featuredMissing: [String]

            enum CodingKeys: CodingKey {
                case status, output, format, manifest, layout, width, height, used, skipped, notExported,
                     featuredMissing
            }

            // Write "manifest": null and "layout": null rather than leaving the keys out.
            func encode(to encoder: Encoder) throws {
                var container = encoder.container(keyedBy: CodingKeys.self)
                try container.encode(status, forKey: .status)
                try container.encode(output, forKey: .output)
                try container.encode(format, forKey: .format)
                try container.encode(manifest, forKey: .manifest)
                try container.encode(layout, forKey: .layout)
                try container.encode(width, forKey: .width)
                try container.encode(height, forKey: .height)
                try container.encode(used, forKey: .used)
                try container.encode(skipped, forKey: .skipped)
                try container.encode(notExported, forKey: .notExported)
                try container.encode(featuredMissing, forKey: .featuredMissing)
            }
        }
        return try JSONOutput.string(Result(output: output.path, format: format, manifest: manifest?.path,
                                            layout: layout?.path, width: width, height: height, used: used,
                                            skipped: skipped, notExported: notExported,
                                            featuredMissing: featuredMissing))
    }

    /// The failure to exit with when photos were left out, or nil when every photo was used.
    public var failure: PhotosFailure? {
        let missing = skipped.count + notExported.count
        guard missing > 0 else { return nil }
        let featured = featuredMissing.isEmpty ? "" : " \(featuredMissing.count) of them featured (featuredMissing)."
        return .partial("\(missing) of \(used + missing) photos were left out of the collage; "
                        + "see skipped and notExported in the JSON output." + featured)
    }
}
