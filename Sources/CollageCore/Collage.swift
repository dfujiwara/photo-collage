import CoreGraphics
import Foundation

public enum CollageLayout: String, CaseIterable, Codable, Sendable { case grid, hero }
public enum CollageCanvas: String, CaseIterable, Codable, Sendable {
    case landscape, portrait, square
}
public enum CollageBackground: String, CaseIterable, Codable, Sendable { case charcoal, white }

/// Physical print size, named long edge × short edge in inches.
public enum PrintSize: String, CaseIterable, Codable, Sendable {
    case size6x4 = "6x4"
    case size12x8 = "12x8"
    case size18x12 = "18x12"

    public static let dpi = 300

    var inches: (long: Int, short: Int) {
        switch self {
        case .size6x4: return (6, 4)
        case .size12x8: return (12, 8)
        case .size18x12: return (18, 12)
        }
    }
}

public struct PixelSize: Equatable, Sendable {
    public let width: Int
    public let height: Int
}

/// Everything besides the photos that determines a collage's appearance.
public struct CollageSettings: Codable, Equatable, Sendable {
    public var layout: CollageLayout
    public var canvas: CollageCanvas
    public var printSize: PrintSize
    public var background: CollageBackground

    public init(layout: CollageLayout, canvas: CollageCanvas, printSize: PrintSize, background: CollageBackground) {
        self.layout = layout
        self.canvas = canvas
        self.printSize = printSize
        self.background = background
    }

    /// Output dimensions at 300 dpi. A square canvas uses the paper's short edge.
    public var pixelSize: PixelSize {
        let long = printSize.inches.long * PrintSize.dpi
        let short = printSize.inches.short * PrintSize.dpi
        switch canvas {
        case .landscape: return PixelSize(width: long, height: short)
        case .portrait: return PixelSize(width: short, height: long)
        case .square: return PixelSize(width: short, height: short)
        }
    }
}

/// Collage geometry and rendering. Rectangles use Core Graphics coordinates: origin at the
/// bottom-left of the canvas, in pixels. Tiles are returned in reading order (top-left first).
public enum Collage {
    public static let maxPhotos = 20

    public static func tiles(count: Int, settings: CollageSettings) -> [CGRect] {
        let pixels = settings.pixelSize
        return tiles(count: count, layout: settings.layout, canvas: settings.canvas,
                     size: CGSize(width: pixels.width, height: pixels.height))
    }

    /// The largest rectangle with the image's aspect ratio that fits in the tile, centered.
    public static func fit(_ image: CGSize, in tile: CGRect) -> CGRect {
        let scale = min(tile.width / image.width, tile.height / image.height)
        let w = image.width * scale
        let h = image.height * scale
        return CGRect(x: tile.midX - w / 2, y: tile.midY - h / 2, width: w, height: h)
    }

    static func tiles(count: Int, layout: CollageLayout, canvas: CollageCanvas, size: CGSize) -> [CGRect] {
        guard count > 0 else { return [] }
        // The margin and gaps scale with the canvas: 28 px on a 1600 px short edge.
        let gap = (min(size.width, size.height) * 28 / 1600).rounded()
        let bounds = CGRect(origin: .zero, size: size).insetBy(dx: gap, dy: gap)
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
}
