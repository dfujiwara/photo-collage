import CollageCore
import Darwin
import Foundation

let usage = """
    Usage: compose-collage --output <collage.jpg|collage.pdf> [options] <photo-or-folder>...
           compose-collage --output <collage.jpg|collage.pdf> --inputs <photos.json> [options]
           compose-collage --output <collage.jpg|collage.pdf> --manifest <collage.manifest.json>

    Renders HEIC/JPEG photos into one collage at 300 dpi and writes <collage>.manifest.json beside it.
    An --output ending in .pdf writes a printable one-page PDF whose page is the print size;
    otherwise .jpg or .jpeg writes a JPEG. Both use the same layout.
    Folders contribute their HEIC/JPEG files in name order. Photos fill tiles in the order given.

    Options:
      --layout grid|hero                  (default grid; hero gives the first photo the largest tile)
      --canvas landscape|portrait|square  (default landscape)
      --print-size 6x4|12x8|18x12         inches, long edge first (default 12x8)
      --background white|charcoal         (default white)
      --inputs <photos.json>              JSON array of {"file": "...", "photoID": "..."} to record Photos IDs
      --manifest <file>                   re-render the photos and settings recorded in an earlier manifest

    Prints a JSON result on success. On failure prints a message to stderr and exits nonzero.
    """

struct UsageError: LocalizedError {
    let reason: String
    var errorDescription: String? { "\(reason)\n\n\(usage)" }
}

struct Request {
    var output: URL
    var format: CollageFormat
    var photos: [CollagePhoto]
    var settings: CollageSettings

    init(_ tokens: [String]) throws {
        var options: [String: String] = [:]
        var paths: [String] = []
        var index = 0
        let known = ["--output", "--layout", "--canvas", "--print-size", "--background", "--inputs", "--manifest"]
        while index < tokens.count {
            let token = tokens[index]
            if token.hasPrefix("--") {
                guard known.contains(token) else { throw UsageError(reason: "Unknown option \(token).") }
                guard index + 1 < tokens.count else { throw UsageError(reason: "\(token) needs a value.") }
                guard options[token] == nil else { throw UsageError(reason: "\(token) is given twice.") }
                options[token] = tokens[index + 1]
                index += 2
            } else {
                paths.append(token)
                index += 1
            }
        }
        guard let output = options["--output"] else {
            throw UsageError(reason: "Give an --output path ending in .jpg or .pdf.")
        }
        switch URL(fileURLWithPath: output).pathExtension.lowercased() {
        case "jpg", "jpeg": format = .jpeg
        case "pdf": format = .pdf
        default: throw UsageError(reason: "The --output path must end in .jpg, .jpeg, or .pdf.")
        }
        self.output = URL(fileURLWithPath: output).standardizedFileURL

        if let manifest = options["--manifest"] {
            guard options.count == 2, paths.isEmpty else {
                throw UsageError(reason: "--manifest already records the photos and settings; give only --output with it.")
            }
            let recorded = try CollageManifest.read(from: URL(fileURLWithPath: manifest))
            photos = recorded.photos
            settings = recorded.settings
            return
        }

        photos = []
        if let list = options["--inputs"] {
            do {
                photos = try JSONDecoder().decode([CollagePhoto].self, from: Data(contentsOf: URL(fileURLWithPath: list)))
            } catch {
                throw UsageError(reason: "\(list) is not a JSON array of {\"file\": ..., \"photoID\": ...} objects.")
            }
        }
        photos += try CollagePhoto.inputs(from: paths)
        settings = CollageSettings(
            layout: try Self.choice(options["--layout"], default: .grid, for: "--layout"),
            canvas: try Self.choice(options["--canvas"], default: .landscape, for: "--canvas"),
            printSize: try Self.choice(options["--print-size"], default: .size12x8, for: "--print-size"),
            background: try Self.choice(options["--background"], default: .white, for: "--background"))
    }

    static func choice<T: RawRepresentable & CaseIterable>(_ value: String?, default fallback: T,
                                                          for option: String) throws -> T where T.RawValue == String {
        guard let value else { return fallback }
        guard let choice = T(rawValue: value) else {
            throw UsageError(reason: "\(option) must be one of: \(T.allCases.map(\.rawValue).joined(separator: ", ")).")
        }
        return choice
    }
}

struct Result: Encodable {
    let status = "ok"
    let output: String
    let format: String
    let manifest: String
    let width: Int
    let height: Int
    let used: Int
    let skipped: [String]
}

func fail(_ message: String, code: Int32 = 1) -> Never {
    FileHandle.standardError.write(Data("compose-collage: \(message)\n".utf8))
    exit(code)
}

let tokens = Array(CommandLine.arguments.dropFirst())
switch tokens {
case ["--help"], ["-h"]:
    print(usage)
    exit(0)
case ["--version"]:
    print("compose-collage 0.3.0")
    exit(0)
default:
    break
}

let request: Request
do {
    request = try Request(tokens)
} catch let error as UsageError {
    fail(error.localizedDescription, code: 2)
} catch {
    fail(error.localizedDescription)
}

// The collage and its manifest are private to this macOS user.
umask(0o077)
do {
    let render = try Collage.render(request.photos, settings: request.settings, format: request.format)
    let manifestURL = request.output.deletingPathExtension().appendingPathExtension("manifest.json")
    do {
        try render.data.write(to: request.output, options: .atomic)
    } catch {
        fail("Could not write \(request.output.path). Check that its folder exists and is writable.")
    }
    try render.manifest(settings: request.settings).write(to: manifestURL)
    let pixels = request.settings.pixelSize
    let result = Result(output: request.output.path, format: render.format.rawValue, manifest: manifestURL.path, width: pixels.width,
                        height: pixels.height, used: render.used.count, skipped: render.skipped.map(\.file))
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    FileHandle.standardOutput.write(try encoder.encode(result) + Data([0x0A]))
} catch {
    fail(error.localizedDescription)
}
