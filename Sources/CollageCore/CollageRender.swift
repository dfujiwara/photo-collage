import CoreGraphics
import Foundation
import ImageIO

/// The file format a collage is written in.
public enum CollageFormat: String, CaseIterable, Codable, Sendable {
    /// A 300 dpi JPEG.
    case jpeg
    /// A single-page PDF whose page is the physical print size, holding the 300 dpi collage.
    case pdf
}

/// A rendered collage: the encoded file, the photos placed (in tile order), and those that
/// could not be read and were left out.
public struct CollageRender {
    public let data: Data
    public let format: CollageFormat
    public let used: [CollagePhoto]
    public let skipped: [CollagePhoto]

    /// The manifest that reproduces this collage.
    public func manifest(settings: CollageSettings) -> CollageManifest {
        CollageManifest(photos: used, settings: settings, format: format)
    }
}

extension Collage {
    /// Renders HEIC or JPEG files into one collage at the settings' print resolution. Each photo is
    /// drawn upright (EXIF orientation applied) and fitted into its tile. Only pixels are encoded:
    /// no source metadata (EXIF, GPS, identifiers) reaches the output. A PDF holds the same
    /// 300 dpi raster as the JPEG, filling one page of the print size.
    public static func render(_ photos: [CollagePhoto], settings: CollageSettings,
                              format: CollageFormat = .jpeg) throws -> CollageRender {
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
        let data = format == .pdf ? try pdf(placing: jpeg, size: size, dpi: PrintSize.dpi) : jpeg
        return CollageRender(data: data, format: format, used: used, skipped: skipped)
    }

    /// Wraps a JPEG in a one-page PDF sized to its print dimensions. The JPEG's compressed data is
    /// embedded as is, so the PDF carries the same pixels at the same resolution.
    static func pdf(placing jpeg: Data, size: CGSize, dpi: Int) throws -> Data {
        let points = CGRect(x: 0, y: 0, width: size.width * 72 / CGFloat(dpi), height: size.height * 72 / CGFloat(dpi))
        let output = NSMutableData()
        var mediaBox = points
        guard let provider = CGDataProvider(data: jpeg as CFData),
              let image = CGImage(jpegDataProviderSource: provider, decode: nil, shouldInterpolate: true,
                                  intent: .defaultIntent),
              let consumer = CGDataConsumer(data: output as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
            throw JPEGGrid.RenderError.cannotRender
        }
        context.beginPDFPage(nil)
        context.draw(image, in: points)
        context.endPDFPage()
        context.closePDF()
        return output as Data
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
