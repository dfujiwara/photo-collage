import Foundation

/// A parsed `compose-collage` command line.
public enum ComposeInvocation {
    case help
    case version
    case compose(ComposeRequest)

    public static let usage = """
        Usage: compose-collage --output <collage.jpg|collage.pdf> [options] <photo-or-folder>...
               compose-collage --output <collage.jpg|collage.pdf> --inputs <photos.json> [options]
               compose-collage --output <collage.jpg|collage.pdf> --manifest <manifest.json>

        Renders HEIC/JPEG photos into one collage at 300 dpi and writes a manifest beside it, named
        after the whole output file: collage.jpg gets collage.jpg.manifest.json and collage.pdf gets
        collage.pdf.manifest.json, so a JPEG and a PDF of the same collage keep separate manifests.
        An --output ending in .pdf writes a printable one-page PDF whose page is the print size;
        otherwise .jpg or .jpeg writes a JPEG. Both use the same layout.
        Folders contribute their HEIC/JPEG files in name order. Photos fill tiles in the order given.

        Options:
          --layout grid|hero                  (default grid; hero gives the first photo the largest tile)
          --canvas landscape|portrait|square  (default landscape)
          --print-size 6x4|12x8|18x12         inches, long edge first (default 12x8)
          --background white|charcoal         (default white)
          --inputs <photos.json>              the JSON printed by `photos export`, or an array of
                                              {"file": "...", "photoID": "..."}; records Photos IDs in the manifest
          --manifest <file>                   re-render the photos and settings recorded in an earlier manifest

        Prints a JSON result once the collage is written: {status, output, format, manifest, width,
        height, used, skipped, notExported}, where skipped lists files that could not be read and
        notExported lists the IDs that the --inputs list says photos export could not export.

        Exit status: 0 success; 1 the command failed; 2 invalid command line; 4 the collage was
        written without some photos (skipped or notExported). On failure prints a message to stderr.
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

/// `compose-collage`: which photos to render, how, and where to write the collage.
public struct ComposeRequest {
    public var output: URL
    public var format: CollageFormat
    public var photos: [CollagePhoto]
    public var settings: CollageSettings
    /// Photos IDs that the --inputs list says could not be exported.
    public var notExported: [String] = []

    /// The manifest written beside the collage, named after the whole output file name.
    public var manifest: URL { output.appendingPathExtension("manifest.json") }

    init(_ tokens: [String], workingDirectory: URL) throws {
        let options = try Options(tokens, command: nil, tool: "compose-collage", flags: [],
                                  values: ["--output", "--layout", "--canvas", "--print-size", "--background",
                                           "--inputs", "--manifest"],
                                  acceptsArguments: true)
        func resolve(_ path: String) -> URL { Options.file(path, in: workingDirectory) }

        guard let output = options.values["--output"] else {
            throw UsageError("Give an --output path ending in .jpg or .pdf.")
        }
        switch URL(fileURLWithPath: output).pathExtension.lowercased() {
        case "jpg", "jpeg": format = .jpeg
        case "pdf": format = .pdf
        default: throw UsageError("The --output path must end in .jpg, .jpeg, or .pdf.")
        }
        self.output = resolve(output)

        if let manifest = options.values["--manifest"] {
            guard options.values.count == 2, options.arguments.isEmpty else {
                throw UsageError("--manifest already records the photos and settings; give only --output with it.")
            }
            let recorded = try CollageManifest.read(from: resolve(manifest))
            photos = recorded.photos
            settings = recorded.settings
            return
        }

        photos = []
        if let list = options.values["--inputs"] {
            guard let data = FileManager.default.contents(atPath: resolve(list).path) else {
                throw UsageError("Could not read the --inputs file \(list).")
            }
            let inputs = try CollageInputList(json: data)
            photos = inputs.photos.map { CollagePhoto(file: resolve($0.file).path, photoID: $0.photoID) }
            notExported = inputs.notExported
        }
        photos += try CollagePhoto.inputs(from: options.arguments.map { resolve($0).path })
        settings = CollageSettings(
            layout: try Self.choice(options.values["--layout"], default: .grid, for: "--layout"),
            canvas: try Self.choice(options.values["--canvas"], default: .landscape, for: "--canvas"),
            printSize: try Self.choice(options.values["--print-size"], default: .size12x8, for: "--print-size"),
            background: try Self.choice(options.values["--background"], default: .white, for: "--background"))
    }

    private static func choice<T: RawRepresentable & CaseIterable>(
        _ value: String?, default fallback: T, for option: String
    ) throws -> T where T.RawValue == String {
        guard let value else { return fallback }
        guard let choice = T(rawValue: value) else {
            throw UsageError("\(option) must be one of: \(T.allCases.map(\.rawValue).joined(separator: ", ")).")
        }
        return choice
    }

    /// Renders the collage and writes it and its manifest.
    public func run() throws -> ComposeResult {
        let render = try Collage.render(photos, settings: settings, format: format)
        do {
            try render.data.write(to: output, options: .atomic)
        } catch {
            throw CollageError.cannotWrite(output.path)
        }
        try render.manifest(settings: settings).write(to: manifest)
        let pixels = settings.pixelSize
        return ComposeResult(output: output, format: render.format, manifest: manifest, width: pixels.width,
                             height: pixels.height, used: render.used.count, skipped: render.skipped.map(\.file),
                             notExported: notExported)
    }
}

/// What `compose-collage` wrote.
public struct ComposeResult: Equatable {
    public let output: URL
    public let format: CollageFormat
    public let manifest: URL
    public let width: Int
    public let height: Int
    /// How many photos the collage holds.
    public let used: Int
    /// Files that could not be read as images.
    public let skipped: [String]
    /// IDs that the --inputs list says photos export could not export.
    public let notExported: [String]

    /// `{status, output, format, manifest, width, height, used, skipped, notExported}`.
    public func json() throws -> String {
        struct Result: Encodable {
            let status = "ok"
            let output: String
            let format: CollageFormat
            let manifest: String
            let width: Int
            let height: Int
            let used: Int
            let skipped: [String]
            let notExported: [String]
        }
        return try JSONOutput.string(Result(output: output.path, format: format, manifest: manifest.path,
                                            width: width, height: height, used: used, skipped: skipped,
                                            notExported: notExported))
    }

    /// The failure to exit with when photos were left out, or nil when every photo was used.
    public var failure: PhotosFailure? {
        let missing = skipped.count + notExported.count
        guard missing > 0 else { return nil }
        return .partial("\(missing) of \(used + missing) photos were left out of the collage; "
                        + "see skipped and notExported in the JSON output.")
    }
}
