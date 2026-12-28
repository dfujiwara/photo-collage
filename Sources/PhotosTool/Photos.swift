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

    /// Images captured in the window, excluding hidden photos and screenshots. Read-only.
    func fetch(in window: DateWindow) -> (candidates: [Candidate], assets: [String: PHAsset]) {
        let options = PHFetchOptions()
        options.includeHiddenAssets = false
        options.predicate = NSPredicate(format: "creationDate >= %@ AND creationDate < %@",
                                        window.start as NSDate, window.endExclusive as NSDate)
        let result = PHAsset.fetchAssets(with: .image, options: options)
        var candidates: [Candidate] = []
        var assets: [String: PHAsset] = [:]
        result.enumerateObjects { asset, _, _ in
            guard !asset.mediaSubtypes.contains(.photoScreenshot), let date = asset.creationDate else { return }
            let id = asset.localIdentifier
            candidates.append(Candidate(id: id, date: date, favorite: asset.isFavorite,
                                        width: asset.pixelWidth, height: asset.pixelHeight))
            assets[id] = asset
        }
        return (candidates, assets)
    }

    /// The user's albums (not smart albums), including those inside folders. Read-only.
    func albums() -> [Album] {
        var albums: [Album] = []
        PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: nil)
            .enumerateObjects { collection, _, _ in
                albums.append(Album(id: collection.localIdentifier, title: collection.localizedTitle ?? "",
                                    photoCount: PHAsset.fetchAssets(in: collection, options: Self.searchable()).count))
            }
        return albums
    }

    /// The IDs of the searchable photos in the album with this local identifier, or nil if there is no such album.
    func members(ofAlbum id: String) -> Set<String>? {
        guard let collection = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [id], options: nil)
            .firstObject else { return nil }
        var ids: Set<String> = []
        PHAsset.fetchAssets(in: collection, options: Self.searchable()).enumerateObjects { asset, _, _ in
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

    /// The photo with this local identifier, or nil when there is none (or it isn't an image). Read-only.
    func metadata(id: String) -> PhotoMetadata? {
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject,
              asset.mediaType == .image, let date = asset.creationDate else { return nil }
        let coordinate = asset.location?.coordinate
        return PhotoMetadata(id: asset.localIdentifier, date: date, width: asset.pixelWidth,
                             height: asset.pixelHeight, favorite: asset.isFavorite,
                             latitude: coordinate?.latitude, longitude: coordinate?.longitude)
    }

    /// The assets with these local identifiers, keyed by identifier; unknown IDs are absent. Read-only.
    func assets(withIds ids: [String]) -> [String: PHAsset] {
        var assets: [String: PHAsset] = [:]
        PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil).enumerateObjects { asset, _, _ in
            assets[asset.localIdentifier] = asset
        }
        return assets
    }

    /// The asset's current image data and display orientation, downloaded from iCloud if needed.
    /// Nil when it can't be loaded; `.timedOut` when the download stalls.
    func imageData(for asset: PHAsset) async -> Watchdog.Outcome<ImageData?> {
        let manager = manager
        return await Watchdog.run(idleTimeout: ThumbnailsRequest.downloadIdleTimeout) { request in
            let options = PHImageRequestOptions()
            options.isNetworkAccessAllowed = true
            options.deliveryMode = .highQualityFormat
            options.version = .current
            options.progressHandler = { _, _, _, _ in request.progress() }
            let id = manager.requestImageDataAndOrientation(for: asset, options: options) { data, _, orientation, _ in
                request.finish(data.map { ImageData(data: $0, orientation: orientation) })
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
        var albums: [LibraryFingerprint.Album] = []
        PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: nil)
            .enumerateObjects { collection, _, _ in
                albums.append(LibraryFingerprint.Album(
                    id: collection.localIdentifier, title: collection.localizedTitle ?? "",
                    assetCount: PHAsset.fetchAssets(in: collection, options: options).count))
            }
        return LibraryFingerprint(assets: assets, albums: albums)
    }
}

struct ImageData: @unchecked Sendable {
    let data: Data
    let orientation: CGImagePropertyOrientation
}

extension PhotosSource {
    /// Copy the original file of each photo into `folder`, downloading from iCloud when needed.
    /// Never modifies the library and never replaces a file already in the folder.
    func exportOriginals(ids: [String], to folder: URL) async -> [ExportResult] {
        var assets: [String: PHAsset] = [:]
        PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil).enumerateObjects { asset, _, _ in
            assets[asset.localIdentifier] = asset
        }
        var results: [ExportResult] = []
        for id in ids {
            results.append(ExportResult(id: id, outcome: await exportOriginal(of: assets[id], to: folder)))
        }
        return results
    }

    private func exportOriginal(of asset: PHAsset?, to folder: URL) async -> ExportResult.Outcome {
        guard let asset else {
            return .failed("No photo with this ID is in the library, or Photo Collage has only limited access to it.")
        }
        guard asset.mediaType == .image else { return .failed("This item is not a photo.") }
        // `.photo` is the original as imported, not an edited or downsampled render.
        guard let resource = PHAssetResource.assetResources(for: asset).first(where: { $0.type == .photo }) else {
            return .failed("Photos has no original image file for this photo.")
        }
        let staging: URL
        do {
            staging = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                                  appropriateFor: folder, create: true)
        } catch {
            return .failed("Could not create a temporary file next to the output folder.")
        }
        defer { try? FileManager.default.removeItem(at: staging) }
        let download = staging.appendingPathComponent("original")
        switch await Self.download(resource, to: download) {
        case .timedOut:
            return .failed(ExportRequest.timedOutMessage)
        case .finished(let error?):
            return .failed("Could not read the original (\(error)). "
                           + "If it is in iCloud, check the network and iCloud Photos, then try again.")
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
                return .exported(destination)
            } catch CocoaError.fileWriteFileExists {
                continue
            } catch {
                return .failed("Could not save the file to \(folder.path).")
            }
        }
        return .failed("Could not find a free file name in \(folder.path).")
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
        return await Watchdog.run(idleTimeout: ExportRequest.downloadIdleTimeout) { request in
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
