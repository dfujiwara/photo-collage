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

/// A colour in sRGB, each component 0...1.
public struct RGBColor: Equatable, Sendable {
    public var red: CGFloat
    public var green: CGFloat
    public var blue: CGFloat

    public init(red: CGFloat, green: CGFloat, blue: CGFloat) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    public static let white = RGBColor(red: 1, green: 1, blue: 1)

    var cgColor: CGColor { CGColor(srgbRed: red, green: green, blue: blue, alpha: 1) }
}

/// A rendered collage: the encoded file, the photos placed (in reading order), those that could not
/// be read and were left out, and the arrangement drawn.
public struct CollageRender {
    public let data: Data
    public let format: CollageFormat
    public let used: [CollagePhoto]
    public let skipped: [CollagePhoto]
    /// The plan drawn, with `featured` the photos actually drawn large.
    public let plan: LayoutPlan
    public let seed: Int
    /// Every used photo's placement.
    public let layout: RecordedLayout

    /// The manifest that records this collage.
    public var manifest: CollageManifest {
        CollageManifest(photos: used, plan: plan, seed: seed, layout: layout, format: format)
    }

    /// The layout file a draft writes, from which the final collage is drawn the same way.
    public var layoutFile: LayoutFile { LayoutFile(plan: plan, seed: seed, layout: layout) }
}

extension Collage {
    /// The warm off-white paper every collage is drawn on.
    public static let paper = RGBColor(red: 0.965, green: 0.941, blue: 0.894)

    /// Renders HEIC or JPEG files, given in reading order, into one collage at the plan's print
    /// resolution. Photos whose ID the plan features are drawn large; every photo is drawn upright
    /// (EXIF orientation applied) and cropped to fill its frame. Only pixels are encoded: no source
    /// metadata (EXIF, GPS, identifiers) reaches the output. A PDF holds the same 300 dpi raster as
    /// the JPEG, filling one page of the print size. The seed fixes the smaller prints' scatter.
    /// `draft` instead renders a small JPEG with no print resolution,
    /// `CollageSettings.draftPixelSize`, of the same arrangement. Each photo is passed to
    /// `detectSubjects` (on-device Vision by default) once, at most `detectionLongEdge` pixels on its
    /// long edge; crops aim at its subject, and no photo above it nor the title card covers its faces or animals.
    /// Vision blocks its thread while it works, so call this from a thread outside Swift's
    /// concurrency pool, such as compose-collage's main thread.
    @available(*, noasync, message: "Vision blocks its thread; call ComposeRequest.run() with await instead.")
    public static func render(_ photos: [CollagePhoto], plan: LayoutPlan, seed: Int = defaultSeed,
                              format: CollageFormat = .jpeg, draft: Bool = false,
                              detectSubjects: SubjectDetector = { VisionSubjects.detect(in: $0) }) throws -> CollageRender {
        try checkCount(photos)
        let canvas = canvasSize(plan, draft: draft)
        var skipped: [CollagePhoto] = []
        var sources: [Source] = []
        for photo in photos {
            let url = URL(fileURLWithPath: photo.file)
            if let size = uprightSize(at: url), let sample = uprightImage(at: url, maxPixelSize: detectionLongEdge) {
                sources.append(Source(photo: photo, size: size, sample: sample))
            } else {
                skipped.append(photo)
            }
        }
        guard !sources.isEmpty else { throw CollageError.noPhotosLoaded }

        let requested = Set(plan.featured)
        let arranged = sources.map { source in
            let boxes = detectSubjects(source.sample!)
            return LayoutPhoto(aspectRatio: source.size.width / source.size.height,
                               featured: requested.contains(source.id), faces: boxes.faces, animals: boxes.animals,
                               subject: boxes.subject)
        }
        let layout = Collage.layout(arranged, canvas: canvas, titleCorner: plan.titleCorner, seed: seed)
        let featured = Set(featuredIndices(arranged).map { sources[$0].id })
        return try finish(sources, layout: layout, plan: plan, featured: featured, seed: seed, canvas: canvas,
                          format: format, draft: draft, given: photos, skipped: skipped)
    }

    /// Renders photos at the placements recorded in a draft's layout file or a manifest, with no new
    /// arrangement and no subject detection, so the collage matches the recorded one exactly. Each
    /// photo is matched to its placement by Photos ID. A photo that cannot be read is left out,
    /// leaving its place empty.
    public static func render(_ photos: [CollagePhoto], recorded: RecordedLayout, plan: LayoutPlan,
                              seed: Int = defaultSeed, format: CollageFormat = .jpeg,
                              draft: Bool = false) throws -> CollageRender {
        try checkCount(photos)
        let canvas = canvasSize(plan, draft: draft)
        let placements = Dictionary(zip(recorded.ids, recorded.layout(on: canvas).photos),
                                    uniquingKeysWith: { first, _ in first })
        var skipped: [CollagePhoto] = []
        var sources: [Source] = []
        var drawn: [PhotoPlacement] = []
        for photo in photos {
            let id = photo.photoID ?? photo.file
            if let placement = placements[id], let size = uprightSize(at: URL(fileURLWithPath: photo.file)) {
                sources.append(Source(photo: photo, size: size, sample: nil))
                drawn.append(placement)
            } else {
                skipped.append(photo)
            }
        }
        let layout = CollageLayout(photos: drawn, titleCard: recorded.titleCard.rect(in: canvas))
        return try finish(sources, layout: layout, plan: plan, featured: Set(plan.featured), seed: seed,
                          canvas: canvas, format: format, draft: draft, given: photos, skipped: skipped,
                          recorded: recorded)
    }

    /// One photo to draw: its file, its upright size, and the small image detection saw, if any.
    private struct Source {
        let photo: CollagePhoto
        let size: CGSize
        let sample: CGImage?

        var id: String { photo.photoID ?? photo.file }
    }

    private static func checkCount(_ photos: [CollagePhoto]) throws {
        guard !photos.isEmpty else { throw CollageError.noPhotos }
        guard photos.count <= maxPhotos else { throw CollageError.tooManyPhotos(photos.count) }
    }

    private static func canvasSize(_ plan: LayoutPlan, draft: Bool) -> CGSize {
        let pixels = draft ? plan.settings.draftPixelSize : plan.settings.pixelSize
        return CGSize(width: pixels.width, height: pixels.height)
    }

    /// Decodes each source only as large as its frame needs and draws the layout. A source whose
    /// header reads but whose pixels do not is left out, leaving its place empty.
    private static func finish(_ sources: [Source], layout: CollageLayout, plan: LayoutPlan, featured: Set<String>,
                               seed: Int, canvas: CGSize, format: CollageFormat, draft: Bool,
                               given photos: [CollagePhoto], skipped: [CollagePhoto],
                               recorded: RecordedLayout? = nil) throws -> CollageRender {
        var skipped = skipped
        var used: [(source: Source, image: CGImage, placement: PhotoPlacement)] = []
        for (source, placement) in zip(sources, layout.photos) {
            if let image = decode(source, for: placement.imageFrame) {
                used.append((source, image, placement))
            } else {
                skipped.append(source.photo)
            }
        }
        guard !used.isEmpty else { throw CollageError.noPhotosLoaded }
        let drawn = CollageLayout(photos: used.map(\.placement), titleCard: layout.titleCard)
        var drawnPlan = plan
        // Keep the plan's order of featured photos, then any the layout chose in their place.
        let usedIDs = used.map(\.source.id)
        drawnPlan.featured = plan.featured.filter { featured.contains($0) && usedIDs.contains($0) }
            + usedIDs.filter { featured.contains($0) && !plan.featured.contains($0) }
        let jpeg = try draw(used.map(\.image), layout: drawn, size: canvas, dpi: draft ? nil : PrintSize.dpi,
                            plan: drawnPlan)
        let data = format == .pdf ? try pdf(placing: jpeg, size: canvas, dpi: PrintSize.dpi) : jpeg
        // Report skipped photos in the order they were given.
        let order = photos.map(\.file)
        skipped.sort { order.firstIndex(of: $0.file)! < order.firstIndex(of: $1.file)! }
        return CollageRender(data: data, format: format, used: used.map(\.source.photo), skipped: skipped,
                             plan: drawnPlan, seed: seed,
                             // Pass a recorded layout on as it was read, so its numbers stay exactly the same.
                             layout: recorded?.keeping(Set(usedIDs)) ?? RecordedLayout(drawn, ids: usedIDs, canvas: canvas))
    }

    /// The source decoded at least as large as `frame` needs, reusing the detection sample when it
    /// is large enough; nil when the pixels cannot be read.
    private static func decode(_ source: Source, for frame: CGRect) -> CGImage? {
        let scale = max(frame.width / source.size.width, frame.height / source.size.height)
        let longest = max(source.size.width, source.size.height)
        let needed = Int(min(longest, (longest * scale).rounded(.up)))
        if let sample = source.sample, max(sample.width, sample.height) >= needed { return sample }
        return uprightImage(at: URL(fileURLWithPath: source.photo.file), maxPixelSize: needed) ?? source.sample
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


    /// The long edge, in pixels, of every image subject detection sees, so detection gets the same
    /// size of input whether it is given a preview or an original.
    static let detectionLongEdge = 512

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
                     plan: LayoutPlan) throws -> Data {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height),
                                      bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
            throw RenderError.cannotDraw
        }
        context.setFillColor(paper.cgColor)
        context.fill(CGRect(origin: .zero, size: size))
        context.interpolationQuality = .high
        for (image, placement) in zip(images, layout.photos).sorted(by: { $0.1.zIndex < $1.1.zIndex }) {
            let frame = placement.frame, crop = placement.crop
            context.saveGState()
            context.translateBy(x: frame.midX, y: frame.midY)
            context.rotate(by: placement.rotation)
            let print = CGRect(x: -frame.width / 2, y: -frame.height / 2, width: frame.width, height: frame.height)
            if placement.border > 0 {
                context.setFillColor(RGBColor.white.cgColor)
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
        context.setFillColor(RGBColor.white.cgColor)
        context.fill(layout.titleCard)
        drawTitleText(for: plan, in: layout.titleCard, context: context)
        guard let raster = context.makeImage() else { throw RenderError.cannotDraw }
        return try JPEG.encode(raster, dpi: dpi)
    }
}
