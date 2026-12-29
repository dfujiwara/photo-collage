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

    enum Color { case red, blue, white, other }

    func color(x: Int, y: Int) -> Color {
        let i = (y * width + x) * 4
        let (r, g, b) = (Int(bytes[i]), Int(bytes[i + 1]), Int(bytes[i + 2]))
        if r > 200 && g < 60 && b < 60 { return .red }
        if b > 200 && r < 60 && g < 60 { return .blue }
        if r > 230 && g > 230 && b > 230 { return .white }
        return .other
    }
}

private let portrait6x4 = CollageSettings(layout: .grid, canvas: .portrait, printSize: .size6x4, background: .white)

@Suite struct CollageRenderTests {
    @Test func rotatedInputRendersUpright() throws {
        let fixtures = try Fixtures()
        // Orientation 6 means "rotate 90° clockwise to view": the stored left (red) half is the top.
        let photo = CollagePhoto(file: try fixtures.photo("rotated.jpg", orientation: 6).path)

        let result = try Collage.render([photo], settings: portrait6x4)
        let pixels = try Pixels(jpeg: result.data)

        #expect(pixels.width == 1200 && pixels.height == 1800)
        #expect(pixels.color(x: 600, y: 400) == .red)
        #expect(pixels.color(x: 600, y: 1400) == .blue)
        // Upright, the photo is tall (1:2), so it is pillarboxed in the white background.
        #expect(pixels.color(x: 60, y: 900) == .white)
    }

    @Test func outputCarriesNoSourceMetadata() throws {
        let fixtures = try Fixtures()
        let photo = CollagePhoto(file: try fixtures.photo("tagged.jpg", orientation: 6).path)
        let input = try #require(CGImageSourceCreateWithURL(URL(fileURLWithPath: photo.file) as CFURL, nil))
        let tagged = CGImageSourceCopyPropertiesAtIndex(input, 0, nil) as? [CFString: Any]
        #expect(tagged?[kCGImagePropertyGPSDictionary] != nil, "the fixture itself must carry GPS")

        let jpeg = try Collage.render([photo], settings: portrait6x4).data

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

        let result = try Collage.render([unreadable, heic, missing], settings: portrait6x4)

        #expect(result.used == [heic])
        #expect(result.skipped == [unreadable, missing])
        #expect(result.manifest(settings: portrait6x4).photos == [heic])
        let pixels = try Pixels(jpeg: result.data)
        #expect(pixels.color(x: 600, y: 400) == .red)
        #expect(pixels.color(x: 600, y: 1400) == .blue)
    }

    @Test func failsWhenNoPhotoCanBeRead() throws {
        let fixtures = try Fixtures()
        let missing = CollagePhoto(file: fixtures.folder.appendingPathComponent("missing.jpg").path)
        #expect(message { _ = try Collage.render([missing], settings: portrait6x4) }
            == "None of the input photos could be read as an image. Check that the files still exist and are "
            + "HEIC or JPEG, or export the photos again.")
    }

    @Test func aFolderThatCannotBeListedSaysHowToFixIt() throws {
        let fixtures = try Fixtures()
        let folder = fixtures.folder.appendingPathComponent("locked", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: folder.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path) }
        #expect(message { _ = try CollagePhoto.inputs(from: [folder.path]) }
            == "Could not list the photos in \(folder.path). Check that the folder exists and that you can read it.")
    }

    @Test(arguments: [RenderError.cannotDraw, .cannotEncode])
    func renderFailuresSayWhatToTry(error: RenderError) {
        #expect(error.localizedDescription.hasSuffix(
            "Close other apps or choose a smaller --print-size, then try again."))
    }

    @Test func foldersExpandToTheirHEICAndJPEGFilesInNameOrder() throws {
        let fixtures = try Fixtures()
        let folder = fixtures.folder.appendingPathComponent("export", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for name in ["IMG_10.jpg", "IMG_2.HEIC", "notes.txt", ".hidden.jpg", "IMG_3.jpeg"] {
            try Data().write(to: folder.appendingPathComponent(name))
        }
        let single = try fixtures.photo("single.jpg")

        let photos = try CollagePhoto.inputs(from: [single.path, folder.path])

        #expect(photos.map { URL(fileURLWithPath: $0.file).lastPathComponent }
            == ["single.jpg", "IMG_2.HEIC", "IMG_3.jpeg", "IMG_10.jpg"])
        #expect(photos.allSatisfy { $0.photoID == nil })
    }

    @Test func inputsThatAreNeitherImagesNorFoldersAreRejected() throws {
        let fixtures = try Fixtures()
        let text = fixtures.folder.appendingPathComponent("notes.txt")
        try Data().write(to: text)
        let missing = fixtures.folder.appendingPathComponent("gone.jpg").path
        #expect(message { _ = try CollagePhoto.inputs(from: [text.path]) }
            == "\(text.path) is not a HEIC or JPEG file or a folder.")
        #expect(message { _ = try CollagePhoto.inputs(from: [missing]) }
            == "\(missing) is not a HEIC or JPEG file or a folder.")
    }
}
