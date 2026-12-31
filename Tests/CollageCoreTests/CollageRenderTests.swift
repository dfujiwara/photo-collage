import CollageCore
import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

/// A temporary folder of image fixtures, removed when the test ends.
private final class Fixtures {
    let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("collage-fixtures-\(UUID().uuidString)", isDirectory: true)

    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: folder) }

    /// Writes a 200x100 stored raster whose left half is red and right half is blue, tagged with
    /// the given EXIF orientation and identifying metadata (camera, capture time, GPS, comment).
    func photo(_ name: String, orientation: Int = 1, type: UTType = .jpeg) throws -> URL {
        let width = 200, height = 100
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
        context.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
        context.fill(CGRect(x: width / 2, y: 0, width: width / 2, height: height))
        let url = folder.appendingPathComponent(name)
        let destination = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil)!
        let properties: [CFString: Any] = [
            kCGImagePropertyOrientation: orientation,
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFMake: "FixtureCam", kCGImagePropertyTIFFModel: "X1"],
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2026:04:05 12:00:00",
                                             kCGImagePropertyExifUserComment: "secret comment"],
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 35.6, kCGImagePropertyGPSLatitudeRef: "N",
                                            kCGImagePropertyGPSLongitude: 139.7, kCGImagePropertyGPSLongitudeRef: "E"],
        ]
        CGImageDestinationAddImage(destination, context.makeImage()!, properties as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))
        return url
    }
}

/// Decoded output pixels, addressed top-down as the image is viewed.
private struct Pixels {
    let width: Int, height: Int
    private let bytes: [UInt8]

    init(jpeg: Data) throws {
        let source = try #require(CGImageSourceCreateWithData(jpeg as CFData, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        width = image.width
        height = image.height
        var buffer = [UInt8](repeating: 0, count: width * height * 4)
        buffer.withUnsafeMutableBytes { raw in
            let context = CGContext(data: raw.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                                    bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        bytes = buffer
    }

    enum Color { case red, blue, white, paper, ink, other }

    func color(x: Int, y: Int) -> Color {
        let i = (y * width + x) * 4
        let (r, g, b) = (Int(bytes[i]), Int(bytes[i + 1]), Int(bytes[i + 2]))
        if r > 200 && g < 60 && b < 60 { return .red }
        if b > 200 && r < 60 && g < 60 { return .blue }
        if r > 250 && g > 250 && b > 250 { return .white }
        // Dark, nearly neutral text: not a red/blue blend, which has little green.
        if max(r, g, b) < 110 && max(r, g, b) - min(r, g, b) < 40 { return .ink }
        // The warm off-white background: light, with less blue than red.
        if r > 235 && g > 225 && b > 210 && r - b > 10 { return .paper }
        return .other
    }
}

private let portrait6x4 = LayoutPlan(title: "T", canvas: .portrait, printSize: .size6x4, order: ["A"], featured: ["A"],
                                     titleCorner: .bottomLeft)

/// The layout `render` uses for photos of the given upright aspect ratios, on a plan's canvas.
private func layout(_ aspects: [CGFloat], featured: Int, plan: LayoutPlan) -> CollageLayout {
    let pixels = plan.settings.pixelSize
    return Collage.layout(aspects.enumerated().map { LayoutPhoto(aspectRatio: $1, featured: $0 < featured) },
                          canvas: CGSize(width: pixels.width, height: pixels.height), titleCorner: plan.titleCorner)
}

/// The bounding box (Core Graphics coordinates) of every ink pixel in the image, or in `area` of
/// it, or nil if none.
private func inkBounds(_ pixels: Pixels, in area: CGRect? = nil) -> CGRect? {
    let rows = area.map { max(0, pixels.height - Int($0.maxY))..<min(pixels.height, pixels.height - Int($0.minY)) }
    let columns = area.map { max(0, Int($0.minX))..<min(pixels.width, Int($0.maxX)) }
    var box: CGRect?
    for y in rows ?? 0..<pixels.height {
        for x in columns ?? 0..<pixels.width where pixels.color(x: x, y: y) == .ink {
            let point = CGRect(x: x, y: pixels.height - 1 - y, width: 1, height: 1)
            box = box.map { $0.union(point) } ?? point
        }
    }
    return box
}

/// Five 2:1 and 1:2 photos, the first two featured, on a plan with the given title card text.
private func titled(_ title: String, subtitle: String, printSize: PrintSize = .size6x4,
                    in fixtures: Fixtures) throws -> (photos: [CollagePhoto], plan: LayoutPlan) {
    let photos = try (0..<5).map {
        CollagePhoto(file: try fixtures.photo("t\($0).jpg", orientation: $0 % 2 == 0 ? 1 : 6).path, photoID: "P\($0)")
    }
    let plan = LayoutPlan(title: title, subtitle: subtitle, canvas: .landscape, printSize: printSize,
                          order: photos.map { $0.photoID! }, featured: ["P0", "P1"], titleCorner: .topRight)
    return (photos, plan)
}

/// Samples a rectangle (Core Graphics coordinates) on a lattice, inset from its edges.
private func samples(_ rect: CGRect, in pixels: Pixels, inset: CGFloat = 6, step: Int = 15) -> [Pixels.Color] {
    let inner = rect.insetBy(dx: inset, dy: inset)
    var colors: [Pixels.Color] = []
    for y in stride(from: Int(inner.minY), to: Int(inner.maxY), by: step) {
        for x in stride(from: Int(inner.minX), to: Int(inner.maxX), by: step) {
            colors.append(pixels.color(x: x, y: pixels.height - 1 - y))
        }
    }
    return colors
}

/// Where a point of a placement's frame, given relative to the frame's centre before rotation, lands
/// on the canvas.
private func onCanvas(_ local: CGPoint, of placement: PhotoPlacement) -> CGPoint {
    let (c, s) = (cos(placement.rotation), sin(placement.rotation))
    return CGPoint(x: placement.frame.midX + local.x * c - local.y * s,
                   y: placement.frame.midY + local.x * s + local.y * c)
}

/// Whether a canvas point lies inside a placement's rotated frame, grown by `margin`.
private func covers(_ placement: PhotoPlacement, _ point: CGPoint, margin: CGFloat) -> Bool {
    let (c, s) = (cos(placement.rotation), sin(placement.rotation))
    let (dx, dy) = (point.x - placement.frame.midX, point.y - placement.frame.midY)
    let local = CGPoint(x: dx * c + dy * s, y: -dx * s + dy * c)
    return abs(local.x) <= placement.frame.width / 2 + margin && abs(local.y) <= placement.frame.height / 2 + margin
}

/// Samples, on a lattice, the points of one placement's rotated frame that `include` accepts (in
/// frame-local coordinates, origin at the centre) and that no photo drawn above it, nor the title
/// card, covers.
private func visibleSamples(of index: Int, in layout: CollageLayout, pixels: Pixels, step: CGFloat = 4,
                            include: (CGPoint) -> Bool) -> [Pixels.Color] {
    let placement = layout.photos[index]
    let above = layout.photos.filter { $0.zIndex > placement.zIndex }
    let (w, h) = (placement.frame.width / 2, placement.frame.height / 2)
    var colors: [Pixels.Color] = []
    for y in stride(from: -h, through: h, by: step) {
        for x in stride(from: -w, through: w, by: step) where include(CGPoint(x: x, y: y)) {
            let point = onCanvas(CGPoint(x: x, y: y), of: placement)
            if above.contains(where: { covers($0, point, margin: 6) })
                || layout.titleCard.insetBy(dx: -6, dy: -6).contains(point) { continue }
            colors.append(pixels.color(x: Int(point.x), y: pixels.height - 1 - Int(point.y)))
        }
    }
    return colors
}

@Suite struct CollageRenderTests {
    @Test func rotatedInputRendersUpright() throws {
        let fixtures = try Fixtures()
        // Orientation 6 means "rotate 90° clockwise to view": the stored left (red) half is the top.
        let photo = CollagePhoto(file: try fixtures.photo("rotated.jpg", orientation: 6).path, photoID: "A")

        let result = try Collage.render([photo], plan: portrait6x4, detectSubjects: noSubjects)
        let pixels = try Pixels(jpeg: result.data)

        #expect(pixels.width == 1200 && pixels.height == 1800)
        let frame = layout([0.5], featured: 1, plan: portrait6x4).photos[0].frame
        let top = pixels.height - Int(frame.maxY) + 20, bottom = pixels.height - Int(frame.minY) - 20
        #expect(pixels.color(x: Int(frame.midX), y: top) == .red)
        #expect(pixels.color(x: Int(frame.midX), y: bottom) == .blue)
    }

    @Test func photosFillTheirFramesWithNoLetterboxOnOffWhitePaper() throws {
        let fixtures = try Fixtures()
        // Wide 2:1 photos and tall 1:2 ones (orientation 6), featured and not.
        let photos = try (0..<5).map {
            CollagePhoto(file: try fixtures.photo("p\($0).jpg", orientation: $0 % 2 == 0 ? 1 : 6).path, photoID: "P\($0)")
        }
        let plan = LayoutPlan(title: "T", canvas: .landscape, printSize: .size6x4, order: photos.map { $0.photoID! },
                              featured: ["P0", "P1"], titleCorner: .topRight)

        // Nothing detected, so every crop is centred and shows both halves.
        let pixels = try Pixels(jpeg: Collage.render(photos, plan: plan, detectSubjects: noSubjects).data)

        let arrangement = layout([2, 0.5, 2, 0.5, 2], featured: 2, plan: plan)
        for (index, placement) in arrangement.photos.enumerated() {
            // The photo fills the frame inside its border; a letterbox would show paper or white.
            let image = CGSize(width: placement.imageFrame.width / 2 - 6, height: placement.imageFrame.height / 2 - 6)
            let colors = visibleSamples(of: index, in: arrangement, pixels: pixels) {
                abs($0.x) <= image.width && abs($0.y) <= image.height
            }
            #expect(!colors.contains(.paper) && !colors.contains(.white), "photo \(index) is letterboxed")
            #expect(colors.contains(.red) && colors.contains(.blue), "photo \(index) shows both halves")
        }
        // Every photo is a print with a white border: the smaller ones tilted, the featured ones with a
        // thinner border.
        for (index, placement) in arrangement.photos.enumerated() {
            #expect(placement.border > 0 && (index < 2 || placement.rotation != 0))
            #expect(index >= 2 || arrangement.photos.dropFirst(2).allSatisfy { placement.border < $0.border })
            // The middle of the border band, all the way round.
            let (w, h) = (placement.frame.width / 2, placement.frame.height / 2)
            let mid = placement.border / 2, band = CGFloat(3)
            let ring = visibleSamples(of: index, in: arrangement, pixels: pixels, step: 2) {
                let edge = min(w - abs($0.x), h - abs($0.y))
                return abs(edge - mid) <= band / 2
            }
            // Allow a few samples where JPEG blur at another print's edge, or the saturated photo a few
            // pixels inside a well-tilted print's band, tints the white.
            let white = ring.filter { $0 == .white }.count
            #expect(!ring.isEmpty && Double(white) >= 0.9 * Double(ring.count), "photo \(index) has no white border")
        }
        // Featured frames are visibly larger than the others.
        let areas = arrangement.photos.map { $0.frame.width * $0.frame.height }
        #expect(areas[0] > 2 * areas[2] && areas[1] > 2 * areas[4])
        // The margin is warm off-white paper and the title card is a white card.
        #expect(pixels.color(x: 5, y: 5) == .paper)
        #expect(pixels.color(x: pixels.width - 5, y: pixels.height - 5) == .paper)
        let card = samples(arrangement.titleCard, in: pixels)
        #expect(card.contains(.white) && !card.contains(.paper) && !card.contains(.red) && !card.contains(.blue))
    }

    @Test(arguments: [CGRect(x: 0.1, y: 0.3, width: 0.2, height: 0.4), CGRect(x: 0.7, y: 0.3, width: 0.2, height: 0.4)])
    func theCropIsCentredOnTheSubjectBoxDetectionSupplies(subject: CGRect) throws {
        let (expected, other): (Pixels.Color, Pixels.Color) = subject.midX < 0.5 ? (.red, .blue) : (.blue, .red)
        let fixtures = try Fixtures()
        // A 2:1 photo, red left and blue right, alone on a portrait page: its frame keeps close to its
        // shape but a little narrower, so the crop leaves out a strip of its width on the side away
        // from the subject, and more of the subject's colour shows.
        let photo = CollagePhoto(file: try fixtures.photo("wide.jpg").path, photoID: "A")
        let plan = LayoutPlan(title: "", canvas: .portrait, printSize: .size6x4, order: ["A"], featured: ["A"],
                              titleCorner: .bottomLeft)

        let pixels = try Pixels(jpeg: Collage.render([photo], plan: plan) { _ in
            SubjectBoxes(faces: [], subject: subject)
        }.data)

        let frame = layout([2], featured: 1, plan: plan).photos[0].imageFrame
        #expect(frame.width / frame.height < 1.9, "the frame must be narrower than the photo for this test")
        // Inset past the slight tilt, inside the border.
        let shown = samples(frame, in: pixels, inset: 20)
        #expect(shown.filter { $0 == expected }.count > shown.filter { $0 == other }.count)
    }

    @Test func anAnimalDetectionFindsIsKeptWholeLikeAFace() throws {
        let fixtures = try Fixtures()
        // A dog at the left end of a 2:1 photo, alone on a portrait page, whose frame is a little
        // narrower than the photo: the crop keeps the dog, as it would a face there.
        let photo = CollagePhoto(file: try fixtures.photo("wide.jpg").path, photoID: "A")
        let plan = LayoutPlan(title: "", canvas: .portrait, printSize: .size6x4, order: ["A"], featured: ["A"],
                              titleCorner: .bottomLeft)
        let dog = CGRect(x: 0, y: 0.3, width: 0.1, height: 0.3)

        let withDog = try Collage.render([photo], plan: plan, draft: true) { _ in SubjectBoxes(animals: [dog]) }
        let withFace = try Collage.render([photo], plan: plan, draft: true) { _ in SubjectBoxes(faces: [dog]) }

        let crop = withDog.layout.photos[0].crop
        #expect(crop.x < 1e-9 && crop.width < 1, "crop \(crop) leaves out the dog")
        let centred = try Collage.render([photo], plan: plan, draft: true, detectSubjects: noSubjects).layout.photos[0].crop
        #expect(centred.x > 0, "the frame must crop the photo's width for this test")
        #expect(withDog.layout == withFace.layout)
    }

    @Test func titleAndSubtitleAreDrawnInsideTheTitleCard() throws {
        let fixtures = try Fixtures()
        let (photos, plan) = try titled("Paint, Pumpkins & Christmas", subtitle: "October – December 2026", in: fixtures)

        let pixels = try Pixels(jpeg: Collage.render(photos, plan: plan, detectSubjects: noSubjects).data)

        let card = layout([2, 0.5, 2, 0.5, 2], featured: 2, plan: plan).titleCard
        let ink = try #require(inkBounds(pixels), "no text was drawn")
        #expect(card.insetBy(dx: -1, dy: -1).contains(ink), "text \(ink) spills outside the card \(card)")
        // Both lines are there: the text spans much of the card's height.
        #expect(ink.height > card.height * 0.3)
    }

    @Test func textScalesWithPrintSize() throws {
        let fixtures = try Fixtures()
        // The text's position and size as fractions of the card, at each print size.
        let relative = try [PrintSize.size6x4, .size12x8, .size18x12].map { size in
            let (photos, plan) = try titled("Paint, Pumpkins & Christmas", subtitle: "October – December 2026",
                                            printSize: size, in: fixtures)
            let pixels = try Pixels(jpeg: Collage.render(photos, plan: plan, detectSubjects: noSubjects).data)
            let card = layout([2, 0.5, 2, 0.5, 2], featured: 2, plan: plan).titleCard
            let ink = try #require(inkBounds(pixels, in: card.insetBy(dx: -20, dy: -20)))
            return CGRect(x: (ink.minX - card.minX) / card.width, y: (ink.minY - card.minY) / card.height,
                          width: ink.width / card.width, height: ink.height / card.height)
        }
        for other in relative.dropFirst() {
            for (a, b) in [(other.minX, relative[0].minX), (other.minY, relative[0].minY),
                           (other.width, relative[0].width), (other.height, relative[0].height)] {
                #expect(abs(a - b) < 0.02, "text at \(other) differs from 6x4's \(relative[0])")
            }
        }
    }

    @Test func longTitleStaysWithinTheCard() throws {
        let fixtures = try Fixtures()
        let (photos, plan) = try titled(
            "Paint, Pumpkins, Christmas Lights, Snow Days, Birthday Cake, Sandcastles, Fireworks & Autumn Leaves",
            subtitle: "January – December 2026", in: fixtures)

        let pixels = try Pixels(jpeg: Collage.render(photos, plan: plan, detectSubjects: noSubjects).data)

        let card = layout([2, 0.5, 2, 0.5, 2], featured: 2, plan: plan).titleCard
        let ink = try #require(inkBounds(pixels), "no text was drawn")
        #expect(card.insetBy(dx: -1, dy: -1).contains(ink), "text \(ink) spills outside the card \(card)")
    }

    @Test func titleAloneIsCentredOnTheCard() throws {
        let fixtures = try Fixtures()
        let (photos, plan) = try titled("Spring", subtitle: "", in: fixtures)

        let pixels = try Pixels(jpeg: Collage.render(photos, plan: plan, detectSubjects: noSubjects).data)

        let card = layout([2, 0.5, 2, 0.5, 2], featured: 2, plan: plan).titleCard
        let ink = try #require(inkBounds(pixels), "no text was drawn")
        #expect(card.contains(ink))
        // Glyph shapes sit a little off their line box, so allow a few percent of the card.
        #expect(abs(ink.midX - card.midX) < card.width * 0.03)
        #expect(abs(ink.midY - card.midY) < card.height * 0.06)
    }

    @Test func outputCarriesNoSourceMetadata() throws {
        let fixtures = try Fixtures()
        let photo = CollagePhoto(file: try fixtures.photo("tagged.jpg", orientation: 6).path, photoID: "A")
        let input = try #require(CGImageSourceCreateWithURL(URL(fileURLWithPath: photo.file) as CFURL, nil))
        let tagged = CGImageSourceCopyPropertiesAtIndex(input, 0, nil) as? [CFString: Any]
        #expect(tagged?[kCGImagePropertyGPSDictionary] != nil, "the fixture itself must carry GPS")

        let jpeg = try Collage.render([photo], plan: portrait6x4, detectSubjects: noSubjects).data

        let source = try #require(CGImageSourceCreateWithData(jpeg as CFData, nil))
        let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        #expect(properties[kCGImagePropertyGPSDictionary] == nil)
        #expect(properties[kCGImagePropertyIPTCDictionary] == nil)
        let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        #expect(tiff[kCGImagePropertyTIFFMake] == nil && tiff[kCGImagePropertyTIFFModel] == nil)
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        #expect(exif[kCGImagePropertyExifDateTimeOriginal] == nil && exif[kCGImagePropertyExifUserComment] == nil)
        // Pixels are already upright, so no orientation tag may rotate them again.
        #expect((properties[kCGImagePropertyOrientation] as? Int ?? 1) == 1)
        #expect(!String(decoding: jpeg, as: UTF8.self).contains("FixtureCam"))
        // The output does declare its own print resolution.
        #expect(properties[kCGImagePropertyDPIWidth] as? Int == 300)
        // JFIF readers need the density unit (1 = dots per inch), or 300 has no unit.
        let jfif = properties[kCGImagePropertyJFIFDictionary] as? [CFString: Any] ?? [:]
        #expect(jfif[kCGImagePropertyJFIFDensityUnit] as? Int == 1)
        #expect(jfif[kCGImagePropertyJFIFXDensity] as? Int == 300)
    }

    @Test func readsHEICAndSkipsUnreadableFiles() throws {
        let fixtures = try Fixtures()
        let heic = CollagePhoto(file: try fixtures.photo("a.heic", orientation: 6, type: .heic).path, photoID: "A/L0/001")
        let broken = fixtures.folder.appendingPathComponent("broken.jpg")
        try Data("not an image".utf8).write(to: broken)
        let missing = CollagePhoto(file: fixtures.folder.appendingPathComponent("missing.jpg").path)
        let unreadable = CollagePhoto(file: broken.path, photoID: "B/L0/001")

        let plan = LayoutPlan(title: "T", canvas: .portrait, printSize: .size6x4, order: ["B/L0/001", "A/L0/001"],
                              featured: ["A/L0/001"], titleCorner: .bottomLeft)
        let result = try Collage.render([unreadable, heic, missing], plan: plan, detectSubjects: noSubjects)

        #expect(result.used == [heic])
        #expect(result.skipped == [unreadable, missing])
        #expect(result.manifest.photos == [heic])
        let pixels = try Pixels(jpeg: result.data)
        let frame = layout([0.5], featured: 1, plan: plan).photos[0].frame
        #expect(pixels.color(x: Int(frame.midX), y: pixels.height - Int(frame.maxY) + 20) == .red)
        #expect(pixels.color(x: Int(frame.midX), y: pixels.height - Int(frame.minY) - 20) == .blue)
    }

    @Test func failsWhenNoPhotoCanBeRead() throws {
        let fixtures = try Fixtures()
        let missing = CollagePhoto(file: fixtures.folder.appendingPathComponent("missing.jpg").path)
        #expect(message { _ = try Collage.render([missing], plan: portrait6x4, detectSubjects: noSubjects) }
            == "None of the input photos could be read as an image. Check that the files still exist and are "
            + "HEIC or JPEG, or export the photos again.")
    }

    @Test(arguments: [RenderError.cannotDraw, .cannotEncode])
    func renderFailuresSayWhatToTry(error: RenderError) {
        #expect(error.localizedDescription.hasSuffix(
            "Close other apps or choose a smaller --print-size, then try again."))
    }
}
