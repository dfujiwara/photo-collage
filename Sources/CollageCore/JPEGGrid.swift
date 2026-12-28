import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum CollageLayout: String, CaseIterable, Codable, Sendable { case grid, hero }
public enum CollageCanvas: String, CaseIterable, Codable, Sendable {
    case landscape, portrait, square
}
public enum CollageBackground: String, CaseIterable, Codable, Sendable { case charcoal, white }

public enum JPEGGrid {
    public enum RenderError: Error { case cannotRender }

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
