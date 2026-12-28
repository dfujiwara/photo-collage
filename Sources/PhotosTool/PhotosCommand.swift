import CollageCore
import CoreGraphics
import Darwin
import Foundation

private struct Reply: Encodable {
    let status: String
    let code: String?
    let message: String?
    let path: String?
    let used: Int?
    let requested: Int?
    let unavailable: Int?
    let limited: Bool?

    static func error(_ code: String, _ message: String) -> Reply {
        Reply(status: "error", code: code, message: message, path: nil,
              used: nil, requested: nil, unavailable: nil, limited: nil)
    }

    static func empty(limited: Bool) -> Reply {
        Reply(status: "empty", code: nil, message: nil, path: nil,
              used: 0, requested: nil, unavailable: nil, limited: limited)
    }

    static func saved(at url: URL, used: Int, requested: Int, unavailable: Int, limited: Bool) -> Reply {
        Reply(status: "ok", code: nil, message: nil, path: url.path,
              used: used, requested: requested, unavailable: unavailable, limited: limited)
    }
}

private struct Arguments {
    static let usage = "Usage: scripts/photos --from YYYY-MM-DD --through YYYY-MM-DD [--count 1-12]"
    let selection: Selection

    struct InvalidArguments: LocalizedError {
        var errorDescription: String? { Arguments.usage }
    }

    init(_ tokens: [String]) throws {
        var fields: [String: String] = [:]
        guard tokens.count.isMultiple(of: 2) else { throw InvalidArguments() }
        for index in stride(from: 0, to: tokens.count, by: 2) {
            let key = tokens[index]
            guard ["--from", "--through", "--count"].contains(key), fields[key] == nil else {
                throw InvalidArguments()
            }
            fields[key] = tokens[index + 1]
        }
        guard let from = fields["--from"], let through = fields["--through"] else { throw InvalidArguments() }
        guard let count = Int(fields["--count"] ?? "6") else { throw RequestError.invalidCount }
        selection = try Selection(window: DateWindow(from: from, through: through), count: count)
    }
}

@main
struct PhotosCommand {
    static func main() async {
        let tokens = Array(CommandLine.arguments.dropFirst())
        switch tokens {
        case ["--help"]:
            print(Arguments.usage)
        case ["--version"]:
            print("photos 0.1.0")
        default:
            // The collage and any newly created directories are private to this macOS user.
            umask(0o077)
            let reply = await run(tokens)
            do {
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
                let data = try encoder.encode(reply)
                FileHandle.standardOutput.write(data + Data([0x0A]))
            } catch {
                print(#"{"status":"error","code":"response_failed","message":"Could not format the result."}"#)
            }
        }
    }

    private static func run(_ tokens: [String]) async -> Reply {
        let selection: Selection
        do {
            selection = try Arguments(tokens).selection
        } catch {
            return .error("invalid_arguments", error.localizedDescription)
        }

        let authorization = await PhotosSource.authorize()
        guard authorization == .authorized || authorization == .limited else {
            return .error("photos_permission", "Allow Photo Collage in System Settings → Privacy & Security → Photos, then try again.")
        }

        let photos = PhotosSource()
        let library = photos.fetch(in: selection.window)
        let ranked = selection.ranked(library.candidates)
        let limited = authorization == .limited
        guard !ranked.isEmpty else { return .empty(limited: limited) }

        var selected: [(Candidate, CGImage)] = []
        var unavailable = 0
        // Try alternatives when a selected asset can't be downloaded or decoded, but don't
        // attempt to download an entire library if iCloud is offline.
        for candidate in ranked {
            if let asset = library.assets[candidate.id], let image = await photos.image(for: asset) {
                selected.append((candidate, image))
                if selected.count == selection.count { break }
            } else {
                unavailable += 1
            }
        }
        guard !selected.isEmpty else {
            return .error("photos_unavailable", "Photos matched but could not be loaded. Check iCloud Photos and try again.")
        }
        selected.sort { Candidate.byDate($0.0, $1.0) }
        do {
            let jpeg = try JPEGGrid.render(selected.map { $0.1 }, layout: .grid, canvas: .landscape, background: .charcoal)
            let folder = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Pictures/Collages", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appendingPathComponent("collage-\(UUID().uuidString.lowercased()).jpg")
            try jpeg.write(to: file, options: .withoutOverwriting)
            return .saved(at: file, used: selected.count, requested: selection.count,
                          unavailable: unavailable, limited: limited)
        } catch {
            return .error("output_failed", "Could not render or save a JPEG to ~/Pictures/Collages/.")
        }
    }
}
