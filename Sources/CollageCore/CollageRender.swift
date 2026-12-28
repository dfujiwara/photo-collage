import CoreGraphics
import Foundation
import ImageIO

/// A rendered collage: the JPEG bytes, the photos placed (in tile order), and those that
/// could not be read and were left out.
public struct CollageRender {
    public let jpeg: Data
    public let used: [CollagePhoto]
    public let skipped: [CollagePhoto]

    /// The manifest that reproduces this collage.
    public func manifest(settings: CollageSettings) -> CollageManifest {
        CollageManifest(photos: used, settings: settings)
    }
}

extension Collage {
    /// Renders HEIC or JPEG files into one JPEG at the settings' print resolution. Each photo is
    /// drawn upright (EXIF orientation applied) and fitted into its tile. Only pixels are encoded:
    /// no source metadata (EXIF, GPS, identifiers) reaches the output.
    public static func render(_ photos: [CollagePhoto], settings: CollageSettings) throws -> CollageRender {
        guard !photos.isEmpty else { throw CollageError.noPhotos }
        guard photos.count <= maxPhotos else { throw CollageError.tooManyPhotos(photos.count) }
        // Tile size depends on how many photos load, so measure with the full count; decoding
        // slightly larger than needed when some are skipped costs nothing in quality.
        let longest = tiles(count: photos.count, settings: settings).map { max($0.width, $0.height) }.max() ?? 0
        var used: [CollagePhoto] = []
        var skipped: [CollagePhoto] = []
        var images: [CGImage] = []
        for photo in photos {
            if let image = uprightImage(at: URL(fileURLWithPath: photo.file), maxPixelSize: Int(longest.rounded(.up))) {
                used.append(photo)
                images.append(image)
            } else {
                skipped.append(photo)
            }
        }
        guard !images.isEmpty else { throw CollageError.noPhotosLoaded }
        let pixels = settings.pixelSize
        let size = CGSize(width: pixels.width, height: pixels.height)
        let jpeg = try draw(images, in: tiles(count: images.count, settings: settings), size: size,
                            background: settings.background, dpi: PrintSize.dpi)
        return CollageRender(jpeg: jpeg, used: used, skipped: skipped)
    }

    static func uprightImage(at url: URL, maxPixelSize: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceShouldCacheImmediately: true,
        ] as CFDictionary)
    }

    static func draw(_ images: [CGImage], in tiles: [CGRect], size: CGSize, background: CollageBackground,
                     dpi: Int?) throws -> Data {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height),
                                      bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
            throw JPEGGrid.RenderError.cannotRender
        }
        let shade: CGFloat = background == .white ? 1 : 0.09
        context.setFillColor(red: shade, green: shade, blue: shade, alpha: 1)
        context.fill(CGRect(origin: .zero, size: size))
        context.interpolationQuality = .high
        for (image, tile) in zip(images, tiles) {
            context.draw(image, in: fit(CGSize(width: image.width, height: image.height), in: tile))
        }
        guard let raster = context.makeImage() else { throw JPEGGrid.RenderError.cannotRender }
        return try JPEGGrid.encode(raster, dpi: dpi)
    }
}
