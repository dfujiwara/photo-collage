import AVFoundation
import CollageCore
import Foundation
import ImageIO
import Photos

struct PhotosSource {
    let manager = PHImageManager.default()

    static func authorize() async -> PhotosAccess {
        var status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if status == .notDetermined { status = await PHPhotoLibrary.requestAuthorization(for: .readWrite) }
        switch status {
        case .authorized: return .authorized
        case .limited: return .limited
        case .restricted: return .restricted
        case .notDetermined: return .notDetermined
        default: return .denied
        }
    }

    /// The items of the given kinds captured in the window, never hidden ones: images other than
    /// screenshots as photos, videos, and Live Photos' motion. A Live Photo is listed once per kind
    /// asked for. Read-only.
    func fetch(in window: DateWindow, media: Set<MediaKind>) -> [Candidate] {
        let options = PHFetchOptions()
        options.includeHiddenAssets = false
        options.predicate = NSPredicate(format: "creationDate >= %@ AND creationDate < %@",
                                        window.start as NSDate, window.endExclusive as NSDate)
        // Photos alone are fetched as before --media existed.
        let result = media == [.photo] ? PHAsset.fetchAssets(with: .image, options: options)
            : PHAsset.fetchAssets(with: options)
        var candidates: [Candidate] = []
        result.enumerateObjects { asset, _, _ in
            guard let date = asset.creationDate else { return }
            for kind in Self.kinds(of: asset) where media.contains(kind) {
                candidates.append(Candidate(id: asset.localIdentifier, date: date, favorite: asset.isFavorite,
                                            width: asset.pixelWidth, height: asset.pixelHeight,
                                            kind: kind, duration: Self.duration(of: asset, as: kind)))
            }
        }
        return candidates
    }

    /// What `photos search` can list this asset as: a photo for an image other than a screenshot,
    /// a video, and also a live clip for a Live Photo.
    static func kinds(of asset: PHAsset) -> [MediaKind] {
        switch asset.mediaType {
        case .image:
            guard !asset.mediaSubtypes.contains(.photoScreenshot) else { return [] }
            return asset.mediaSubtypes.contains(.photoLive) ? [.photo, .live] : [.photo]
        case .video:
            return [.video]
        default:
            return []
        }
    }

    /// A Live Photo's motion lasts about this long. PhotoKit reports no length for it without
    /// loading the motion itself, which would be too slow for a search.
    static let liveMotionSeconds = 3.0

    /// The clip's length in seconds, or nil for a photo.
    static func duration(of asset: PHAsset, as kind: MediaKind) -> Double? {
        switch kind {
        case .photo: return nil
        case .video: return asset.duration
        case .live: return asset.duration > 0 ? asset.duration : liveMotionSeconds
        }
    }

    /// The user's albums (not smart albums), including those inside folders. Read-only.
    func albums() -> [Album] {
        Self.userAlbums { collection in
            Album(id: collection.localIdentifier, title: collection.localizedTitle ?? "",
                  photoCount: PHAsset.fetchAssets(in: collection, options: Self.searchable()).count)
        }
    }

    /// Each of the user's albums (not smart albums, including those inside folders), transformed.
    private static func userAlbums<T>(_ transform: (PHAssetCollection) -> T) -> [T] {
        let albums = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: nil)
        return (0..<albums.count).map { transform(albums.object(at: $0)) }
    }

    /// The IDs of the items, other than hidden ones, in the album with this local identifier, or nil
    /// if there is no such album. Search narrows them to the kinds asked for.
    func members(ofAlbum id: String) -> Set<String>? {
        guard let collection = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [id], options: nil)
            .firstObject else { return nil }
        let options = PHFetchOptions()
        options.includeHiddenAssets = false
        var ids: Set<String> = []
        PHAsset.fetchAssets(in: collection, options: options).enumerateObjects { asset, _, _ in
            ids.insert(asset.localIdentifier)
        }
        return ids
    }

    /// Images `photos search` can return: not hidden, not screenshots.
    private static func searchable() -> PHFetchOptions {
        let options = PHFetchOptions()
        options.includeHiddenAssets = false
        options.predicate = NSPredicate(format: "mediaType == %d AND (mediaSubtypes & %d) == 0",
                                        PHAssetMediaType.image.rawValue,
                                        PHAssetMediaSubtype.photoScreenshot.rawValue)
        return options
    }

    /// The photo or clip with this local identifier, or nil when there is none (or it is neither an
    /// image nor a video). A Live Photo is described as a live clip. Read-only.
    func metadata(id: String) -> PhotoMetadata? {
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject,
              let date = asset.creationDate else { return nil }
        let kind: MediaKind
        switch asset.mediaType {
        case .image: kind = asset.mediaSubtypes.contains(.photoLive) ? .live : .photo
        case .video: kind = .video
        default: return nil
        }
        let coordinate = asset.location?.coordinate
        return PhotoMetadata(id: asset.localIdentifier, date: date, width: asset.pixelWidth,
                             height: asset.pixelHeight, favorite: asset.isFavorite,
                             latitude: coordinate?.latitude, longitude: coordinate?.longitude,
                             kind: kind, duration: Self.duration(of: asset, as: kind))
    }

    /// The assets with these local identifiers, keyed by identifier; unknown IDs are absent. Read-only.
    func assets(withIds ids: [String]) -> [String: PHAsset] {
        var assets: [String: PHAsset] = [:]
        PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil).enumerateObjects { asset, _, _ in
            assets[asset.localIdentifier] = asset
        }
        return assets
    }

    /// The asset's original (unedited) image data and display orientation, downloaded from iCloud
    /// if needed: the same image `photos export` copies, so previews show what the collage will.
    /// Nil when it can't be loaded; `.timedOut` when the download stalls.
    func imageData(for asset: PHAsset) async -> Watchdog.Outcome<ImageData?> {
        let manager = manager
        return await Watchdog.run(idleTimeout: PhotoDownload.preview.idleTimeout) { request in
            let options = PHImageRequestOptions()
            options.isNetworkAccessAllowed = true
            options.deliveryMode = .highQualityFormat
            options.version = .original
            options.progressHandler = { _, _, _, _ in request.progress() }
            let id = manager.requestImageDataAndOrientation(for: asset, options: options) { data, _, orientation, _ in
                request.finish(data.map { ImageData(data: $0, orientation: orientation) })
            }
            return { manager.cancelImageRequest(id) }
        }
    }

    /// The video with the user's Photos edits applied, streamed or downloaded from iCloud if needed.
    /// Nil when it can't be loaded; `.timedOut` when the download stalls. Read-only.
    func video(for asset: PHAsset) async -> Watchdog.Outcome<Video?> {
        let manager = manager
        return await Watchdog.run(idleTimeout: PhotoDownload.preview.idleTimeout) { request in
            let options = PHVideoRequestOptions()
            options.isNetworkAccessAllowed = true
            options.version = .current
            options.deliveryMode = .mediumQualityFormat
            options.progressHandler = { _, _, _, _ in request.progress() }
            let id = manager.requestAVAsset(forVideo: asset, options: options) { video, _, _ in
                request.finish(video.map(Video.init))
            }
            return { manager.cancelImageRequest(id) }
        }
    }

    /// A library-wide summary for checking that nothing changed. Read-only.
    func fingerprint() -> LibraryFingerprint {
        let options = PHFetchOptions()
        options.includeHiddenAssets = true
        options.includeAllBurstAssets = true
        var assets: [LibraryFingerprint.Asset] = []
        PHAsset.fetchAssets(with: options).enumerateObjects { asset, _, _ in
            assets.append(LibraryFingerprint.Asset(id: asset.localIdentifier, modified: asset.modificationDate,
                                                   favorite: asset.isFavorite, hidden: asset.isHidden))
        }
        let albums = Self.userAlbums { collection in
            LibraryFingerprint.Album(id: collection.localIdentifier, title: collection.localizedTitle ?? "",
                                     assetCount: PHAsset.fetchAssets(in: collection, options: options).count)
        }
        return LibraryFingerprint(assets: assets, albums: albums)
    }
}

struct Video: @unchecked Sendable {
    let asset: AVAsset
}

struct ImageData: @unchecked Sendable {
    let data: Data
    let orientation: CGImagePropertyOrientation
}

extension PhotosSource {
    /// Copy the original file of each photo into `folder`, downloading from iCloud when needed.
    /// Never modifies the library and never replaces a file already in the folder.
    func exportOriginals(ids: [String], to folder: URL) async -> [PhotoResult] {
        let assets = assets(withIds: ids)
        var results: [PhotoResult] = []
        for id in ids {
            results.append(PhotoResult(id: id, outcome: await exportOriginal(of: assets[id], to: folder)))
        }
        return results
    }

    private func exportOriginal(of asset: PHAsset?, to folder: URL) async -> PhotoOutcome {
        guard let asset else { return .failed(.notFound) }
        guard asset.mediaType == .image else { return .failed(.notAPhoto) }
        // `.photo` is the original as imported, not an edited or downsampled render.
        guard let resource = PHAssetResource.assetResources(for: asset).first(where: { $0.type == .photo }) else {
            return .failed(.noOriginal)
        }
        let staging: URL
        do {
            staging = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                                  appropriateFor: folder, create: true)
        } catch {
            return .failed(.outputFailed)
        }
        defer { try? FileManager.default.removeItem(at: staging) }
        let download = staging.appendingPathComponent("original")
        switch await Self.download(resource, to: download) {
        case .timedOut:
            return .failed(.timedOut(.original))
        case .finished(let error?):
            return .failed(.unavailable(detail: error))
        case .finished(nil):
            break
        }
        // Moving fails rather than replacing an existing file, so retry with the next free name
        // if another file appears under the chosen one in the meantime.
        for _ in 0..<10 {
            let name = ExportNaming.fileName(for: resource.originalFilename) {
                FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path)
            }
            let destination = folder.appendingPathComponent(name)
            do {
                try FileManager.default.moveItem(at: download, to: destination)
                return .saved(destination)
            } catch CocoaError.fileWriteFileExists {
                continue
            } catch {
                return .failed(.outputFailed)
            }
        }
        return .failed(.outputFailed)
    }

    /// Streams the resource's data into `file`, downloading from iCloud if needed. Finishes with
    /// nil on success or a description of what went wrong; times out when the download stalls.
    private static func download(_ resource: PHAssetResource, to file: URL) async -> Watchdog.Outcome<String?> {
        guard FileManager.default.createFile(atPath: file.path, contents: nil),
              let handle = try? FileHandle(forWritingTo: file) else {
            return .finished("could not create a temporary file")
        }
        let writer = ChunkWriter(handle)
        defer { writer.close() }
        return await Watchdog.run(idleTimeout: PhotoDownload.original.idleTimeout) { request in
            let options = PHAssetResourceRequestOptions()
            options.isNetworkAccessAllowed = true
            options.progressHandler = { _ in request.progress() }
            let manager = PHAssetResourceManager.default()
            let id = manager.requestData(for: resource, options: options) { chunk in
                writer.write(chunk)
                request.progress()
            } completionHandler: { error in
                request.finish(error?.localizedDescription ?? writer.failure)
            }
            return { manager.cancelDataRequest(id) }
        }
    }
}

/// Writes downloaded chunks in order, remembering the first write error. Chunks that arrive
/// after `close()` (from a download stopped by a timeout) are dropped.
private final class ChunkWriter: @unchecked Sendable {
    private let handle: FileHandle
    private let lock = NSLock()
    private var error: String?
    private var closed = false

    init(_ handle: FileHandle) { self.handle = handle }

    func close() {
        lock.withLock {
            guard !closed else { return }
            closed = true
            try? handle.close()
        }
    }

    func write(_ chunk: Data) {
        lock.withLock {
            guard !closed, error == nil else { return }
            do { try handle.write(contentsOf: chunk) } catch { self.error = "could not write the file: \(error.localizedDescription)" }
        }
    }

    var failure: String? { lock.withLock { error } }
}
