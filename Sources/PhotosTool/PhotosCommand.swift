import CollageCore
import Darwin
import Foundation
import Photos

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
}
