import CollageCore
import CoreImage
import Foundation
import ImageIO
import Photos

struct PhotosSource {
    let manager = PHImageManager.default()
    let imageContext = CIContext(options: [.cacheIntermediates: false])

    static func authorize() async -> PHAuthorizationStatus {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if status != .notDetermined { return status }
        return await PHPhotoLibrary.requestAuthorization(for: .readWrite)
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

    func image(for asset: PHAsset) async -> CGImage? {
        let options = PHImageRequestOptions()
        options.isNetworkAccessAllowed = true
        options.deliveryMode = .highQualityFormat
        options.version = .current
        let result: (Data, CGImagePropertyOrientation)? = await withCheckedContinuation { continuation in
            // Unlike requestImage, this API delivers a single result, not a degraded preview followed by a final one.
            manager.requestImageDataAndOrientation(for: asset, options: options) { data, _, orientation, _ in
                continuation.resume(returning: data.map { ($0, orientation) })
            }
        }
        guard let (data, orientation) = result,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: JPEGGrid.maxDimension,
              ] as CFDictionary) else { return nil }
        if orientation == .up { return thumbnail }
        let oriented = CIImage(cgImage: thumbnail).oriented(orientation)
        return imageContext.createCGImage(oriented, from: oriented.extent)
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
    func imageData(for asset: PHAsset) async -> (data: Data, orientation: CGImagePropertyOrientation)? {
        let options = PHImageRequestOptions()
        options.isNetworkAccessAllowed = true
        options.deliveryMode = .highQualityFormat
        options.version = .current
        return await withCheckedContinuation { continuation in
            manager.requestImageDataAndOrientation(for: asset, options: options) { data, _, orientation, _ in
                continuation.resume(returning: data.map { ($0, orientation) })
            }
        }
    }
}
