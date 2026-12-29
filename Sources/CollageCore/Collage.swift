import CoreGraphics
import Foundation

public enum CollageCanvas: String, CaseIterable, Codable, Sendable {
    case landscape, portrait, square
}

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

    /// The same shape with its long edge `longEdge` pixels, each edge rounded to the nearest pixel.
    func scaled(toLongEdge longEdge: Int) -> PixelSize {
        let long = max(width, height)
        func scaled(_ edge: Int) -> Int { max(1, (edge * longEdge + long / 2) / long) }
        return PixelSize(width: scaled(width), height: scaled(height))
    }
}

/// The page a collage is drawn on: its shape and its physical print size.
public struct CollageSettings: Codable, Equatable, Sendable {
    public var canvas: CollageCanvas
    public var printSize: PrintSize

    public init(canvas: CollageCanvas = .landscape, printSize: PrintSize = .size12x8) {
        self.canvas = canvas
        self.printSize = printSize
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

    /// The long edge of a draft, in pixels.
    public static let draftLongEdge = 1024

    /// A draft's dimensions: the canvas's shape, 1024 pixels on the long edge.
    public var draftPixelSize: PixelSize { pixelSize.scaled(toLongEdge: Self.draftLongEdge) }
}

/// The canvas corner that holds the title card.
public enum TitleCorner: String, CaseIterable, Codable, Sendable {
    case topLeft = "top-left"
    case topRight = "top-right"
    case bottomLeft = "bottom-left"
    case bottomRight = "bottom-right"

    var isTop: Bool { self == .topLeft || self == .topRight }
    var isLeft: Bool { self == .topLeft || self == .bottomLeft }
}

/// Collage geometry and rendering. Rectangles use Core Graphics coordinates: origin at the
/// bottom-left of the canvas.
public enum Collage {
    public static let maxPhotos = 20
    public static let maxFeatured = 3

    /// The seed used when none is given.
    public static let defaultSeed = 1
}
