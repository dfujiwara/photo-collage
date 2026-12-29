import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The file format a collage is written in.
public enum CollageFormat: String, CaseIterable, Codable, Sendable {
    /// A 300 dpi JPEG.
    case jpeg
    /// A single-page PDF whose page is the physical print size, holding the 300 dpi collage.
    case pdf
}

/// Core Graphics could not produce an image, most likely for lack of memory.
public enum RenderError: LocalizedError {
    case cannotDraw
    case cannotEncode

    public var errorDescription: String? {
        let remedy = "Close other apps or choose a smaller --print-size, then try again."
        switch self {
        case .cannotDraw: return "Could not draw the collage in memory. \(remedy)"
        case .cannotEncode: return "Could not encode the image as a JPEG. \(remedy)"
        }
    }
}

/// JPEG output for collages and previews.
public enum JPEG {
    /// Encodes only the raster's pixels: no EXIF, GPS, timestamps or identifiers from any source.
    /// `dpi`, when given, is recorded as the print resolution.
    public static func encode(_ raster: CGImage, dpi: Int? = nil) throws -> Data {
        let bytes = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(bytes, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw RenderError.cannotEncode
        }
        var options: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.9]
        if let dpi {
            options[kCGImagePropertyDPIWidth] = dpi
            options[kCGImagePropertyDPIHeight] = dpi
        }
        CGImageDestinationAddImage(destination, raster, options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw RenderError.cannotEncode }
        var data = bytes as Data
        if dpi != nil { markJFIFDensityInInches(&data) }
        return data
    }

    /// ImageIO writes the JFIF density with unit 0 (no unit), whatever the options say, so
    /// readers that trust JFIF see 300 as an aspect ratio. Set the unit to 1, dots per inch.
    private static func markJFIFDensityInInches(_ data: inout Data) {
        // SOI, APP0 marker, 2-byte length, "JFIF\0", 2-byte version, then the unit byte.
        let header: [UInt8] = [0xFF, 0xD8, 0xFF, 0xE0]
        let unit = data.startIndex + 13
        guard data.count > unit, Array(data.prefix(4)) == header,
              data[data.startIndex + 6 ..< data.startIndex + 11] == Data("JFIF\0".utf8) else { return }
        data[unit] = 1
    }
}

/// A rendered collage: the encoded file, the photos placed (in reading order), and those that
/// could not be read and were left out.
public struct CollageRender {
    public let data: Data
    public let format: CollageFormat
    public let used: [CollagePhoto]
    public let skipped: [CollagePhoto]
    public let seed: Int

    /// The manifest that reproduces this collage.
    public func manifest(plan: LayoutPlan) -> CollageManifest {
        CollageManifest(photos: used, plan: plan, seed: seed, format: format)
    }
}

extension Collage {
    /// The warm off-white paper every collage is drawn on.
    public static let paper = (red: 0.965, green: 0.941, blue: 0.894)

    /// Renders HEIC or JPEG files, given in reading order, into one collage at the plan's print
    /// resolution. Photos whose ID the plan features are drawn large; every photo is drawn upright
    /// (EXIF orientation applied) and cropped to fill its frame. Only pixels are encoded: no source
    /// metadata (EXIF, GPS, identifiers) reaches the output. A PDF holds the same 300 dpi raster as
    /// the JPEG, filling one page of the print size. The seed fixes the smaller prints' scatter.
    /// `draft` instead renders a small JPEG with no print resolution,
    /// `CollageSettings.draftPixelSize`, of the same arrangement. Each decoded photo is passed to
    /// `detectSubjects` (on-device Vision by default) once; crops aim at its subject, and no photo
    /// above it nor the title card covers its faces. Vision blocks its thread while it works, so call
    /// this from a thread outside Swift's concurrency pool, such as compose-collage's main thread.
    public static func render(_ photos: [CollagePhoto], plan: LayoutPlan, seed: Int = defaultSeed,
                              format: CollageFormat = .jpeg, draft: Bool = false,
                              detectSubjects: SubjectDetector = VisionSubjects.detect) throws -> CollageRender {
        guard !photos.isEmpty else { throw CollageError.noPhotos }
        guard photos.count <= maxPhotos else { throw CollageError.tooManyPhotos(photos.count) }
        let pixels = draft ? plan.settings.draftPixelSize : plan.settings.pixelSize
        let size = CGSize(width: pixels.width, height: pixels.height)
        let featured = Set(plan.featured)

        var skipped: [CollagePhoto] = []
        var readable: [(photo: CollagePhoto, size: CGSize)] = []
        for photo in photos {
            if let upright = uprightSize(at: URL(fileURLWithPath: photo.file)) {
                readable.append((photo, upright))
            } else {
                skipped.append(photo)
            }
        }
        // Decode each photo only as large as its frame needs, and find its subject in the decoded
        // image. Subjects can move frames, so arrange again until every photo has its subject and is
        // decoded large enough. A photo whose header reads but whose pixels do not is left out, and
        // the rest are arranged again without it.
        var decoded: [String: CGImage] = [:]
        var subjects: [String: SubjectBoxes] = [:]
        while true {
            guard !readable.isEmpty else { throw CollageError.noPhotosLoaded }
            let layout = Collage.layout(readable.map {
                let boxes = subjects[$0.photo.file] ?? .none
                return LayoutPhoto(aspectRatio: $0.size.width / $0.size.height,
                                   featured: $0.photo.photoID.map(featured.contains) ?? false,
                                   faces: boxes.faces, subject: boxes.subject)
            }, canvas: size, titleCorner: plan.titleCorner, seed: seed)
            var failed: Int?
            var found = false
            for (index, entry) in readable.enumerated() {
                let file = entry.photo.file
                let frame = layout.photos[index].imageFrame
                let scale = max(frame.width / entry.size.width, frame.height / entry.size.height)
                let longest = max(entry.size.width, entry.size.height)
                // Never below the detection size, so detection always gets the same input size.
                let needed = Int(min(longest, max((longest * scale).rounded(.up), CGFloat(detectionLongEdge))))
                if let image = decoded[file], max(image.width, image.height) >= needed { continue }
                guard let image = uprightImage(at: URL(fileURLWithPath: file), maxPixelSize: needed) else {
                    failed = index
                    break
                }
                decoded[file] = image
                if subjects[file] == nil {
                    subjects[file] = detectSubjects(scaledForDetection(image))
                    found = true
                }
            }
            if let failed {
                skipped.append(readable.remove(at: failed).photo)
                continue
            }
            if found { continue }
            let images = readable.map { decoded[$0.photo.file]! }
            let jpeg = try draw(images, layout: layout, size: size, dpi: draft ? nil : PrintSize.dpi,
                                title: plan.title, subtitle: plan.subtitle)
            let data = format == .pdf ? try pdf(placing: jpeg, size: size, dpi: PrintSize.dpi) : jpeg
            // Report skipped photos in the order they were given.
            let order = photos.map(\.file)
            skipped.sort { order.firstIndex(of: $0.file)! < order.firstIndex(of: $1.file)! }
            return CollageRender(data: data, format: format, used: readable.map(\.photo), skipped: skipped,
                                 seed: seed)
        }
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
            throw RenderError.cannotDraw
        }
        context.beginPDFPage(nil)
        context.draw(image, in: points)
        context.endPDFPage()
        context.closePDF()
        return output as Data
    }

    /// The long edge, in pixels, of every image subject detection sees.
    static let detectionLongEdge = 512

    /// The image shrunk to `detectionLongEdge` on its long edge (smaller ones are left alone). A draft
    /// decodes the 512 px preview and the final the full-size original; detection on such different
    /// sizes could find different boxes and move the prints, so the final would not match the chosen
    /// draft. At one fixed size a preview and its original give nearly the same input, and so the
    /// same boxes.
    static func scaledForDetection(_ image: CGImage) -> CGImage {
        let longest = max(image.width, image.height)
        guard longest > detectionLongEdge,
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return image }
        let width = max(1, (image.width * detectionLongEdge + longest / 2) / longest)
        let height = max(1, (image.height * detectionLongEdge + longest / 2) / longest)
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
            return image
        }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage() ?? image
    }

    /// The photo's pixel size once its EXIF orientation is applied, read from its header.
    static func uprightSize(at url: URL) -> CGSize? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int, width > 0, height > 0 else { return nil }
        let orientation = properties[kCGImagePropertyOrientation] as? Int ?? 1
        // Orientations 5-8 turn the stored image a quarter turn.
        return orientation >= 5 ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
    }

    static func uprightImage(at url: URL, maxPixelSize: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(1, maxPixelSize),
            kCGImageSourceShouldCacheImmediately: true,
        ] as CFDictionary)
    }

    /// Draws the photos on the paper in z-order, each a white print border (when it has one) with
    /// the photo cropped to fill the frame inside it, turned by its rotation; then the title card
    /// above them, carrying the title and subtitle.
    static func draw(_ images: [CGImage], layout: CollageLayout, size: CGSize, dpi: Int?,
                     title: String = "", subtitle: String = "") throws -> Data {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height),
                                      bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
            throw RenderError.cannotDraw
        }
        context.setFillColor(red: paper.red, green: paper.green, blue: paper.blue, alpha: 1)
        context.fill(CGRect(origin: .zero, size: size))
        context.interpolationQuality = .high
        for (image, placement) in zip(images, layout.photos).sorted(by: { $0.1.zIndex < $1.1.zIndex }) {
            let frame = placement.frame, crop = placement.crop
            context.saveGState()
            context.translateBy(x: frame.midX, y: frame.midY)
            context.rotate(by: placement.rotation)
            let print = CGRect(x: -frame.width / 2, y: -frame.height / 2, width: frame.width, height: frame.height)
            if placement.border > 0 {
                context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
                context.fill(print)
            }
            let local = print.insetBy(dx: placement.border, dy: placement.border)
            context.clip(to: local)
            let drawn = CGSize(width: local.width / crop.width, height: local.height / crop.height)
            context.draw(image, in: CGRect(x: local.minX - crop.minX * drawn.width,
                                           y: local.minY - crop.minY * drawn.height,
                                           width: drawn.width, height: drawn.height))
            context.restoreGState()
        }
        context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        context.fill(layout.titleCard)
        drawTitleText(title: title, subtitle: subtitle, in: layout.titleCard, context: context)
        guard let raster = context.makeImage() else { throw RenderError.cannotDraw }
        return try JPEG.encode(raster, dpi: dpi)
    }
}
