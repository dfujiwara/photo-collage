import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum CollageLayout: String, CaseIterable, Codable, Sendable { case grid, hero }
public enum CollageCanvas: String, CaseIterable, Codable, Sendable {
    case landscape, portrait, square

    var size: CGSize {
        switch self {
        case .landscape: return CGSize(width: 2400, height: 1600)
        case .portrait: return CGSize(width: 1600, height: 2400)
        case .square: return CGSize(width: 2000, height: 2000)
        }
    }
}
public enum CollageBackground: String, CaseIterable, Codable, Sendable { case charcoal, white }

public enum JPEGGrid {
    public static let maxPhotos = 20
    public static let maxDimension = 2400

    public enum RenderError: Error { case invalidImageCount, cannotRender }

    public static func render(_ images: [CGImage], layout: CollageLayout, canvas: CollageCanvas,
                              background: CollageBackground) throws -> Data {
        guard (1...maxPhotos).contains(images.count) else { throw RenderError.invalidImageCount }
        let size = canvas.size
        let tiles = Collage.tiles(count: images.count, layout: layout, canvas: canvas, size: size)
        return try Collage.draw(images, in: tiles, size: size, background: background, dpi: nil)
    }

    public static func encode(_ raster: CGImage, dpi: Int? = nil) throws -> Data {
        let bytes = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(bytes, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw RenderError.cannotRender
        }
        // Encode only raster pixels. Source EXIF, GPS, timestamps, and identifiers are not copied.
        var options: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.9]
        if let dpi {
            // Print resolution is a property of the output, not copied from any source.
            options[kCGImagePropertyDPIWidth] = dpi
            options[kCGImagePropertyDPIHeight] = dpi
        }
        CGImageDestinationAddImage(destination, raster, options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw RenderError.cannotRender }
        return bytes as Data
    }
}
