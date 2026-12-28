import CollageCore
import CoreGraphics
import Darwin
import Foundation
import Photos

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

@main
struct PhotosCommand {
    static func main() async {
        let invocation: PhotosInvocation
        do {
            // scripts/photos launches the app with `open`, which starts it in /, so it passes the
            // caller's working directory for resolving relative paths.
            let cwd = ProcessInfo.processInfo.environment["PHOTO_COLLAGE_CWD"] ?? FileManager.default.currentDirectoryPath
            invocation = try PhotosInvocation(Array(CommandLine.arguments.dropFirst()),
                                              workingDirectory: URL(fileURLWithPath: cwd, isDirectory: true))
        } catch {
            fail(error.localizedDescription)
        }
        switch invocation {
        case .help:
            print(PhotosInvocation.usage)
        case .version:
            print(PhotosInvocation.versionText)
        case .search(let request):
            await search(request)
        case .thumbnails(let request):
            await thumbnails(request)
        case .albums:
            await albums()
        case .export(let request):
            await export(request)
        case .metadata(let id):
            await metadata(id)
        case .collage(let selection):
            // The collage and any newly created directories are private to this macOS user.
            umask(0o077)
            let reply = await collage(selection)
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

    /// Print an actionable message on stderr and exit nonzero.
    private static func fail(_ message: String) -> Never {
        FileHandle.standardError.write(Data("photos: \(message)\n".utf8))
        exit(1)
    }

    private static let permissionMessage =
        "Photos access is not allowed. Allow Photo Collage in System Settings → Privacy & Security → Photos, then try again."

    private static func search(_ request: SearchRequest) async {
        let authorization = await PhotosSource.authorize()
        guard authorization == .authorized || authorization == .limited else { fail(permissionMessage) }
        let photos = PhotosSource()
        var albumMembers: Set<String>?
        if let album = request.album {
            guard let members = photos.members(ofAlbum: album) else { fail(Album.unknown(album).message) }
            albumMembers = members
        }
        let results = request.results(photos.fetch(in: request.window).candidates, albumMembers: albumMembers)
        do {
            print(try SearchRequest.json(results))
        } catch {
            fail("Could not format the search results as JSON.")
        }
    }

    private static func thumbnails(_ request: ThumbnailsRequest) async {
        let authorization = await PhotosSource.authorize()
        guard authorization == .authorized || authorization == .limited else { fail(permissionMessage) }
        // Previews and any newly created folders are private to this macOS user.
        umask(0o077)
        var entries: [(id: String, outcome: ThumbnailOutcome)] = []
        do {
            try FileManager.default.createDirectory(at: request.output, withIntermediateDirectories: true)
            let photos = PhotosSource()
            let assets = photos.assets(withIds: request.ids)
            for id in request.ids {
                entries.append((id, await thumbnail(of: assets[id], to: request.file(for: id), request, photos)))
            }
        } catch {
            entries = request.ids.map { ($0, .failed(.outputFailed)) }
        }
        let report = ThumbnailReport(entries)
        do {
            print(try report.json())
        } catch {
            fail("Could not format the thumbnail results as JSON.")
        }
        if let message = report.failureMessage { fail(message) }
    }

    private static func thumbnail(of asset: PHAsset?, to file: URL, _ request: ThumbnailsRequest,
                                  _ photos: PhotosSource) async -> ThumbnailOutcome {
        guard let asset else { return .failed(.notFound) }
        guard let image = await photos.imageData(for: asset),
              let preview = try? request.preview(of: image.data, orientation: image.orientation)
        else { return .failed(.unavailable) }
        do {
            try preview.write(to: file, options: .atomic)
            return .saved(file)
        } catch {
            return .failed(.outputFailed)
        }
    }

    private static func albums() async {
        let authorization = await PhotosSource.authorize()
        guard authorization == .authorized || authorization == .limited else { fail(permissionMessage) }
        do {
            print(try Album.json(PhotosSource().albums()))
        } catch {
            fail("Could not format the album list as JSON.")
        }
    }

    private static func export(_ request: ExportRequest) async {
        let authorization = await PhotosSource.authorize()
        guard authorization == .authorized || authorization == .limited else { fail(permissionMessage) }
        // Exported originals and any newly created folders are private to this macOS user.
        umask(0o077)
        do {
            try FileManager.default.createDirectory(at: request.output, withIntermediateDirectories: true)
        } catch {
            fail("Could not create the output folder \(request.output.path). Choose a folder you can write to.")
        }
        let results = await PhotosSource().exportOriginals(ids: request.ids, to: request.output)
        do {
            print(try ExportResult.json(results))
        } catch {
            fail("Could not format the export results as JSON.")
        }
        if let summary = ExportResult.failureSummary(results) { fail(summary) }
    }

    private static func metadata(_ id: String) async {
        let authorization = await PhotosSource.authorize()
        guard authorization == .authorized || authorization == .limited else { fail(permissionMessage) }
        guard let photo = PhotosSource().metadata(id: id) else {
            fail("No photo has ID \(id). Use an ID printed by photos search.")
        }
        do {
            print(try photo.json())
        } catch {
            fail("Could not format the photo metadata as JSON.")
        }
    }

    private static func collage(_ selection: Selection) async -> Reply {
        let authorization = await PhotosSource.authorize()
        guard authorization == .authorized || authorization == .limited else {
            return .error("photos_permission", permissionMessage)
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
