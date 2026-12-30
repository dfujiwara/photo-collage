import AVFoundation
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
        } catch let usage as UsageError {
            fail(PhotosFailure(usage))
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
        case .exportClips(let request):
            await exportClips(request)
        case .metadata(let id):
            await metadata(id)
        case .fingerprint:
            await fingerprint()
        }
        finish(0)
    }

    /// Exit, first recording the status where scripts/photos asked for it: `open` doesn't pass
    /// an app's exit status on, so the script reads it from this file instead.
    private static func finish(_ status: Int32) -> Never {
        if let path = ProcessInfo.processInfo.environment["PHOTO_COLLAGE_STATUS"] {
            try? Data("\(status)\n".utf8).write(to: URL(fileURLWithPath: path))
        }
        exit(status)
    }

    /// Print an actionable message on stderr and exit nonzero.
    private static func fail(_ failure: PhotosFailure) -> Never {
        FileHandle.standardError.write(Data("photos: \(failure.message)\n".utf8))
        finish(failure.exitCode)
    }

    private static func fail(_ message: String) -> Never {
        fail(PhotosFailure(message))
    }

    /// Exit with the access failure unless the library can be read.
    private static func requireAccess() async {
        if let failure = PhotosFailure(access: await PhotosSource.authorize()) { fail(failure) }
    }

    private static func search(_ request: SearchRequest) async {
        await requireAccess()
        let photos = PhotosSource()
        var albumMembers: Set<String>?
        if let album = request.album {
            guard let members = photos.members(ofAlbum: album) else { fail(Album.unknown(album).message) }
            albumMembers = members
        }
        let results = request.results(photos.fetch(in: request.window, media: request.media),
                                      albumMembers: albumMembers)
        do {
            print(try SearchRequest.json(results, media: request.media))
        } catch {
            fail("Could not format the search results as JSON.")
        }
    }

    private static func thumbnails(_ request: ThumbnailsRequest) async {
        await requireAccess()
        // Previews and any newly created folders are private to this macOS user.
        umask(0o077)
        var results: [PhotoResult] = []
        do {
            try FileManager.default.createDirectory(at: request.output, withIntermediateDirectories: true)
            let photos = PhotosSource()
            let assets = photos.assets(withIds: request.ids)
            for id in request.ids {
                results.append(PhotoResult(id: id, outcome: await thumbnail(of: assets[id], to: request.file(for: id),
                                                                            request, photos)))
            }
        } catch {
            results = request.ids.map { PhotoResult(id: $0, outcome: .failed(.outputFailed)) }
        }
        let report = ThumbnailReport(results)
        do {
            print(try report.json())
        } catch {
            fail("Could not format the thumbnail results as JSON.")
        }
        if let failure = report.failure { fail(failure) }
    }

    private static func thumbnail(of asset: PHAsset?, to file: URL, _ request: ThumbnailsRequest,
                                  _ photos: PhotosSource) async -> PhotoOutcome {
        guard let asset else { return .failed(.notFound) }
        let preview: Data
        let isLivePhoto = asset.mediaType == .image && asset.mediaSubtypes.contains(.photoLive)
        switch request.source(isVideo: asset.mediaType == .video, isLivePhoto: isLivePhoto) {
        case .clipMiddleFrame:
            guard case .finished(let loaded) = await photos.video(for: asset) else { return .failed(.timedOut(.preview)) }
            guard let video = loaded, let frame = try? await request.middleFrame(of: video.asset)
            else { return .failed(.unavailable()) }
            preview = frame
        case .motionMiddleFrame:
            guard let staging = try? FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                                             appropriateFor: request.output, create: true)
            else { return .failed(.outputFailed) }
            defer { try? FileManager.default.removeItem(at: staging) }
            let motion = staging.appendingPathComponent("motion.mov")
            switch await photos.liveMotion(of: asset, to: motion) {
            case .timedOut: return .failed(.timedOut(.preview))
            case .finished(let error?): return .failed(.unavailable(detail: error))
            case .finished(nil): break
            }
            guard let frame = try? await request.middleFrame(of: AVURLAsset(url: motion))
            else { return .failed(.unavailable()) }
            preview = frame
        case .image:
            // A Live Photo's still is the key frame Photos picked from its motion.
            guard case .finished(let loaded) = await photos.imageData(for: asset) else {
                return .failed(.timedOut(.preview))
            }
            guard let image = loaded, let still = try? request.preview(of: image.data, orientation: image.orientation)
            else { return .failed(.unavailable()) }
            preview = still
        }
        do {
            try preview.write(to: file, options: .atomic)
            return .saved(file)
        } catch {
            return .failed(.outputFailed)
        }
    }

    private static func albums() async {
        await requireAccess()
        do {
            print(try Album.json(PhotosSource().albums()))
        } catch {
            fail("Could not format the album list as JSON.")
        }
    }

    private static func export(_ request: ExportRequest) async {
        await requireAccess()
        // Exported originals and any newly created folders are private to this macOS user.
        umask(0o077)
        do {
            try FileManager.default.createDirectory(at: request.output, withIntermediateDirectories: true)
        } catch {
            fail("Could not create the output folder \(request.output.path). Choose a folder you can write to.")
        }
        let report = ExportReport(await PhotosSource().exportOriginals(ids: request.ids, to: request.output))
        do {
            print(try report.json())
        } catch {
            fail("Could not format the export results as JSON.")
        }
        if let failure = report.failure { fail(failure) }
    }

    private static func exportClips(_ request: ClipExportRequest) async {
        await requireAccess()
        // Exported clips and any newly created folders are private to this macOS user.
        umask(0o077)
        do {
            try FileManager.default.createDirectory(at: request.output, withIntermediateDirectories: true)
        } catch {
            fail("Could not create the output folder \(request.output.path). Choose a folder you can write to.")
        }
        let report = ExportReport(clips: await PhotosSource().exportClips(ids: request.ids, quality: request.quality,
                                                                          to: request.output))
        do {
            print(try report.json())
        } catch {
            fail("Could not format the export results as JSON.")
        }
        if let failure = report.failure { fail(failure) }
    }

    private static func fingerprint() async {
        await requireAccess()
        do {
            print(try PhotosSource().fingerprint().json())
        } catch {
            fail("Could not format the library fingerprint as JSON.")
        }
    }

    private static func metadata(_ id: String) async {
        await requireAccess()
        guard let photo = await PhotosSource().metadata(id: id) else {
            fail("No photo has ID \(id). Use an ID printed by photos search.")
        }
        do {
            print(try photo.json())
        } catch {
            fail("Could not format the photo metadata as JSON.")
        }
    }
}
