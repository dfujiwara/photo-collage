import CollageCore
import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

let utc = TimeZone(identifier: "UTC")!

/// The `photos` command a space-separated line parses to, with dates in UTC and relative paths
/// resolved against `directory`.
func photos(_ line: String, in directory: String = "/Users/me/work") throws -> PhotosInvocation {
    try PhotosInvocation(
        line.split(separator: " ").map(String.init), timeZone: utc,
        workingDirectory: URL(fileURLWithPath: directory))
}

/// A temporary folder, removed when the last reference to it goes.
class TemporaryFolder {
    let folder: URL

    init(_ prefix: String = "collage-test") throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: folder) }

    func file(_ name: String) -> URL { folder.appendingPathComponent(name).standardizedFileURL }

    /// Writes `name` with the given text and returns its URL.
    @discardableResult
    func write(_ name: String, _ text: String) throws -> URL {
        let url = file(name)
        try Data(text.utf8).write(to: url)
        return url
    }

    /// Writes a solid-coloured JPEG of the given size and returns its URL.
    @discardableResult
    func jpeg(
        _ name: String, width: Int, height: Int,
        red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0
    ) throws -> URL {
        let url = file(name)
        try JPEG.encode(solidImage(width: width, height: height, red: red, green: green, blue: blue)).write(to: url)
        return url
    }

    /// Writes a 200x100 stored raster whose left half is red and right half is blue, tagged with
    /// the given EXIF orientation and identifying metadata (camera, capture time, GPS, comment).
    func photo(_ name: String, orientation: Int = 1, type: UTType = .jpeg) throws -> URL {
        let width = 200
        let height = 100
        let context = rgbContext(width: width, height: height)
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
        context.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
        context.fill(CGRect(x: width / 2, y: 0, width: width / 2, height: height))
        let url = file(name)
        let destination = try #require(
            CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
        let properties: [CFString: Any] = [
            kCGImagePropertyOrientation: orientation,
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFMake: "FixtureCam", kCGImagePropertyTIFFModel: "X1"],
            kCGImagePropertyExifDictionary: [
                kCGImagePropertyExifDateTimeOriginal: "2026:04:05 12:00:00",
                kCGImagePropertyExifUserComment: "secret comment",
            ],
            kCGImagePropertyGPSDictionary: [
                kCGImagePropertyGPSLatitude: 35.6, kCGImagePropertyGPSLatitudeRef: "N",
                kCGImagePropertyGPSLongitude: 139.7, kCGImagePropertyGPSLongitudeRef: "E",
            ],
        ]
        CGImageDestinationAddImage(destination, context.makeImage()!, properties as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))
        return url
    }
}

/// An sRGB raster filled with one colour.
func solidImage(width: Int, height: Int, red: CGFloat, green: CGFloat, blue: CGFloat) -> CGImage {
    let context = rgbContext(width: width, height: height)
    context.setFillColor(red: red, green: green, blue: blue, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    return context.makeImage()!
}

private func rgbContext(width: Int, height: Int) -> CGContext {
    CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
}
