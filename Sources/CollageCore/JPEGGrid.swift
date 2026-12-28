import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum CollageLayout: String { case grid, hero }
public enum CollageCanvas: String {
    case landscape, portrait, square

    var size: CGSize {
        switch self {
        case .landscape: return CGSize(width: 2400, height: 1600)
        case .portrait: return CGSize(width: 1600, height: 2400)
        case .square: return CGSize(width: 2000, height: 2000)
        }
    }
}
public enum CollageBackground: String { case charcoal, white }

public enum JPEGGrid {
    public static let maxPhotos = 20
    public static let maxDimension = 2400

    public enum RenderError: Error { case invalidImageCount, cannotRender }

    public static func render(_ images: [CGImage], layout: CollageLayout, canvas: CollageCanvas,
                              background: CollageBackground) throws -> Data {
        guard (1...maxPhotos).contains(images.count) else { throw RenderError.invalidImageCount }
        let size = canvas.size
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height),
                                      bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
            throw RenderError.cannotRender
        }
        let shade: CGFloat = background == .white ? 1 : 0.09
        context.setFillColor(red: shade, green: shade, blue: shade, alpha: 1)
        context.fill(CGRect(origin: .zero, size: size))
        context.interpolationQuality = .high
        for (image, tile) in zip(images, tiles(count: images.count, layout: layout, canvas: canvas)) {
            context.draw(image, in: fit(width: image.width, height: image.height, in: tile))
        }
        guard let raster = context.makeImage() else { throw RenderError.cannotRender }
        return try encode(raster)
    }

    public static func encode(_ raster: CGImage) throws -> Data {
        let bytes = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(bytes, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw RenderError.cannotRender
        }
        // Encode only raster pixels. Source EXIF, GPS, timestamps, and identifiers are not copied.
        let options = [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary
        CGImageDestinationAddImage(destination, raster, options)
        guard CGImageDestinationFinalize(destination) else { throw RenderError.cannotRender }
        return bytes as Data
    }

    static func tiles(count: Int, layout: CollageLayout, canvas: CollageCanvas) -> [CGRect] {
        guard count > 0 else { return [] }
        let gap: CGFloat = 28
        let bounds = CGRect(origin: .zero, size: canvas.size).insetBy(dx: gap, dy: gap)
        if layout == .hero && count > 1 {
            if canvas == .portrait {
                let height = floor((bounds.height - gap) * 0.53)
                let hero = CGRect(x: bounds.minX, y: bounds.maxY - height, width: bounds.width, height: height)
                let rest = CGRect(x: bounds.minX, y: bounds.minY, width: bounds.width, height: hero.minY - gap - bounds.minY)
                return [hero] + grid(count: count - 1, in: rest, gap: gap)
            }
            let width = floor((bounds.width - gap) * 0.53)
            let hero = CGRect(x: bounds.minX, y: bounds.minY, width: width, height: bounds.height)
            let rest = CGRect(x: hero.maxX + gap, y: bounds.minY, width: bounds.maxX - hero.maxX - gap, height: bounds.height)
            return [hero] + grid(count: count - 1, in: rest, gap: gap)
        }
        return grid(count: count, in: bounds, gap: gap, targetTileAspect: canvas == .landscape ? 1.5 : 1)
    }

    private static func grid(count: Int, in bounds: CGRect, gap: CGFloat, targetTileAspect: CGFloat = 1) -> [CGRect] {
        let aspect = bounds.width / bounds.height
        let estimated = Int((Double(count) * aspect / targetTileAspect).squareRoot().rounded())
        let columns = max(1, min(count, estimated))
        let rows = (count + columns - 1) / columns
        let tileWidth = floor((bounds.width - CGFloat(columns - 1) * gap) / CGFloat(columns))
        let tileHeight = floor((bounds.height - CGFloat(rows - 1) * gap) / CGFloat(rows))
        return (0..<count).map { index in
            let row = index / columns
            let column = index % columns
            let rowCount = min(columns, count - row * columns)
            let rowWidth = CGFloat(rowCount) * tileWidth + CGFloat(rowCount - 1) * gap
            let x = bounds.midX - rowWidth / 2 + CGFloat(column) * (tileWidth + gap)
            let y = bounds.maxY - tileHeight - CGFloat(row) * (tileHeight + gap)
            return CGRect(x: x, y: y, width: tileWidth, height: tileHeight)
        }
    }

    static func fit(width: Int, height: Int, in tile: CGRect) -> CGRect {
        let scale = min(tile.width / CGFloat(width), tile.height / CGFloat(height))
        let w = CGFloat(width) * scale
        let h = CGFloat(height) * scale
        return CGRect(x: tile.midX - w / 2, y: tile.midY - h / 2, width: w, height: h)
    }
}
