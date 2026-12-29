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
    public var draftPixelSize: PixelSize {
        let full = pixelSize
        let long = max(full.width, full.height)
        func scaled(_ edge: Int) -> Int { (edge * Self.draftLongEdge + long / 2) / long }
        return PixelSize(width: scaled(full.width), height: scaled(full.height))
    }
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

/// What the layout needs to know about one photo.
public struct LayoutPhoto: Equatable, Sendable {
    /// Upright width divided by upright height.
    public var aspectRatio: CGFloat
    public var featured: Bool

    public init(aspectRatio: CGFloat, featured: Bool) {
        self.aspectRatio = aspectRatio
        self.featured = featured
    }
}

/// Where and how one photo is drawn.
public struct PhotoPlacement: Equatable, Sendable {
    /// The frame on the canvas, before rotation.
    public var frame: CGRect
    /// Radians, counter-clockwise about the frame's centre.
    public var rotation: CGFloat
    /// The part of the photo shown in the frame, in unit coordinates of the upright photo
    /// (0...1 on both axes, origin bottom-left). It always has the frame's aspect ratio.
    public var crop: CGRect
    /// Drawing order: lower values are drawn first, so higher ones lie on top.
    public var zIndex: Int
    /// The white print border, drawn inside the frame; 0 for a borderless photo.
    public var border: CGFloat = 0

    /// The part of the frame the photo fills, inside its border.
    public var imageFrame: CGRect { frame.insetBy(dx: border, dy: border) }
}

/// A collage arrangement: one placement per photo, in the order the photos were given, and the
/// title card's rectangle. The title card is drawn above every photo.
public struct CollageLayout: Equatable, Sendable {
    public var photos: [PhotoPlacement]
    public var titleCard: CGRect
}

/// Collage geometry and rendering. Rectangles use Core Graphics coordinates: origin at the
/// bottom-left of the canvas.
public enum Collage {
    public static let maxPhotos = 20
    public static let maxFeatured = 3

    /// The seed used when none is given.
    public static let defaultSeed = 1

    /// Arranges photos on a canvas of any size: the geometry is proportional to the canvas, so a
    /// small draft and the full-size collage have the same arrangement. Featured photos share the
    /// large area, untilted and borderless. The others are white-bordered prints, each slightly
    /// tilted and tucked over its neighbours and the featured photos, scattered around a strip beside
    /// the large area on the title card's side; the title card sits in the chosen corner and no print
    /// covers it. Overlap eases off as the count grows. With 1-3 photos every photo is featured; when
    /// none is, the first one is. The seed fixes the tilts, overlap and offsets: the same photos and
    /// seed always give the same placements.
    public static func layout(_ photos: [LayoutPhoto], canvas: CGSize, titleCorner: TitleCorner,
                              seed: Int = defaultSeed) -> CollageLayout {
        var featured = photos.indices.filter { photos[$0].featured }
        if photos.count <= maxFeatured {
            featured += photos.indices.filter { !featured.contains($0) }
        } else if featured.isEmpty {
            featured = [0]
        }
        let small = photos.indices.filter { !featured.contains($0) }

        // The margin and gaps scale with the canvas: 28 units on a 1600-unit short edge.
        let unit = min(canvas.width, canvas.height) / 1600
        let gap = unit * 28
        let bounds = CGRect(origin: .zero, size: canvas).insetBy(dx: gap, dy: gap)
        // The strip runs along the long side, so it is a column on a landscape or square canvas.
        let vertical = canvas.width >= canvas.height
        let fraction: CGFloat = small.isEmpty ? 0.28 : 0.30 + 0.15 * CGFloat(min(small.count, 17)) / 17
        let stripEdge: CGRectEdge = vertical ? (titleCorner.isLeft ? .minXEdge : .maxXEdge)
            : (titleCorner.isTop ? .maxYEdge : .minYEdge)
        let length = (vertical ? bounds.width : bounds.height) * fraction
        let (strip, rest) = bounds.divided(atDistance: length, from: stripEdge)
        let main = rest.divided(atDistance: gap, from: stripEdge).remainder

        var frames = [CGRect](repeating: .zero, count: photos.count)
        for (index, frame) in zip(featured, featuredFrames(featured.count, in: main, gap: gap)) {
            frames[index] = frame
        }
        let (titleCard, cells) = stripCells(small.count, in: strip, gap: gap, corner: titleCorner)

        var rotations = [CGFloat](repeating: 0, count: photos.count)
        var random = SeededRandom(seed: seed)
        let scatter = Scatter(canvas: CGRect(origin: .zero, size: canvas), clearance: gap / 2, titleCard: titleCard,
                              overlap: overlap(forPrints: small.count), towardMain: stripEdge,
                              largestArea: 0.9 * featured.map { frames[$0].width * frames[$0].height }.min()!)
        for (index, cell) in zip(small, cells) {
            (frames[index], rotations[index]) = scatter.place(cell, random: &random)
        }

        let border = unit * 22
        let order = featured + small
        let placements = photos.indices.map { index in
            let edge = featured.contains(index) ? 0 : border
            let inner = frames[index].insetBy(dx: edge, dy: edge).size
            return PhotoPlacement(frame: frames[index], rotation: rotations[index],
                                  crop: fillCrop(aspectRatio: photos[index].aspectRatio, frame: inner),
                                  zIndex: order.firstIndex(of: index)!, border: edge)
        }
        return CollageLayout(photos: placements, titleCard: titleCard)
    }

    /// How much each print grows past its cell, as a fraction of the cell: a lot for a few prints,
    /// easing off as the count grows so that many photos don't turn into a pile.
    private static func overlap(forPrints count: Int) -> CGFloat {
        let crowding = CGFloat(min(max(count - 4, 0), 13)) / 13
        return 0.24 - 0.16 * crowding
    }

    /// The centred part of a photo, in unit coordinates, that fills a frame of the given size
    /// without letterboxing.
    public static func fillCrop(aspectRatio: CGFloat, frame: CGSize) -> CGRect {
        let frameRatio = frame.width / frame.height
        if aspectRatio > frameRatio {
            let width = frameRatio / aspectRatio
            return CGRect(x: (1 - width) / 2, y: 0, width: width, height: 1)
        }
        let height = aspectRatio / frameRatio
        return CGRect(x: 0, y: (1 - height) / 2, width: 1, height: height)
    }

    /// One frame for one featured photo; two split the area along its long side; with three, the
    /// first takes half and the other two share the other half.
    private static func featuredFrames(_ count: Int, in area: CGRect, gap: CGFloat) -> [CGRect] {
        guard count > 1 else { return [area] }
        let wide = area.width >= area.height
        let edge: CGRectEdge = wide ? .minXEdge : .maxYEdge
        let half = ((wide ? area.width : area.height) - gap) / 2
        let first = area.divided(atDistance: half, from: edge).slice
        let second = area.divided(atDistance: half + gap, from: edge).remainder
        guard count > 2 else { return [first, second] }
        let otherEdge: CGRectEdge = wide ? .maxYEdge : .minXEdge
        let quarter = ((wide ? second.height : second.width) - gap) / 2
        return [first, second.divided(atDistance: quarter, from: otherEdge).slice,
                second.divided(atDistance: quarter + gap, from: otherEdge).remainder]
    }

    /// Splits the strip into a grid: the title card takes the cell (or two, once there are many
    /// photos) in the chosen corner, and the photos fill the other cells in reading order.
    private static func stripCells(_ count: Int, in strip: CGRect, gap: CGFloat,
                                   corner: TitleCorner) -> (title: CGRect, cells: [CGRect]) {
        var span = count >= 6 ? 2 : 1
        func columns(_ cells: Int) -> Int {
            let estimate = Int((Double(cells) * strip.width / strip.height).squareRoot().rounded())
            return max(1, min(cells, estimate))
        }
        var cols = columns(count + span)
        if cols < span { span = 1; cols = columns(count + span) }
        let rows = (count + span + cols - 1) / cols
        let width = (strip.width - CGFloat(cols - 1) * gap) / CGFloat(cols)
        let height = (strip.height - CGFloat(rows - 1) * gap) / CGFloat(rows)
        func cell(row: Int, column: Int, columns: Int = 1) -> CGRect {
            CGRect(x: strip.minX + CGFloat(column) * (width + gap),
                   y: strip.maxY - height - CGFloat(row) * (height + gap),
                   width: width * CGFloat(columns) + gap * CGFloat(columns - 1), height: height)
        }
        let titleRow = corner.isTop ? 0 : rows - 1
        let titleColumn = corner.isLeft ? 0 : cols - span
        let title = cell(row: titleRow, column: titleColumn, columns: span)
        var cells: [CGRect] = []
        for row in 0..<rows {
            for column in 0..<cols where cells.count < count {
                if row == titleRow && (titleColumn..<titleColumn + span).contains(column) { continue }
                cells.append(cell(row: row, column: column))
            }
        }
        return (title, cells)
    }
}

/// Places one print around its strip cell: tilted, grown and shifted toward the featured photos by
/// seeded amounts, then kept inside the canvas and off the title card.
private struct Scatter {
    let canvas: CGRect
    let clearance: CGFloat
    let titleCard: CGRect
    let overlap: CGFloat
    /// The strip's edge of the canvas; prints shift away from it, over the featured photos.
    let towardMain: CGRectEdge
    /// No print grows past this area, so featured photos stay the largest.
    let largestArea: CGFloat

    static let minTilt: CGFloat = 1.5 * .pi / 180
    static let maxTilt: CGFloat = 4.5 * .pi / 180

    func place(_ cell: CGRect, random: inout SeededRandom) -> (frame: CGRect, rotation: CGFloat) {
        // Draw every random value up front, so each print uses the same number of draws.
        let tilt = (Self.minTilt + (Self.maxTilt - Self.minTilt) * random.unit()) * (random.unit() < 0.5 ? -1 : 1)
        let growth = overlap * (0.6 + 0.4 * random.unit())
        let shift = overlap * 0.5 * random.unit()
        let jitter = CGVector(dx: (random.unit() * 2 - 1) * 0.05, dy: (random.unit() * 2 - 1) * 0.05)

        let cap = (largestArea / (cell.width * cell.height)).squareRoot()
        var scale = max(1, min(1 + growth, cap))
        var centre = CGPoint(x: cell.midX + jitter.dx * cell.width, y: cell.midY + jitter.dy * cell.height)
        switch towardMain {
        case .minXEdge: centre.x += shift * cell.width
        case .maxXEdge: centre.x -= shift * cell.width
        case .minYEdge: centre.y += shift * cell.height
        case .maxYEdge: centre.y -= shift * cell.height
        }
        for _ in 0..<12 {
            let size = CGSize(width: cell.width * scale, height: cell.height * scale)
            if let frame = fit(size, around: centre, rotation: tilt) { return (frame, tilt) }
            scale *= 0.92
        }
        // The cell itself, untilted, always fits: it lies inside the margins, a gap from the card.
        return (cell, 0)
    }

    /// The frame of this size and tilt nearest `centre` whose rotated outline stays inside the
    /// canvas and clear of the title card, or nil when there is none nearby.
    private func fit(_ size: CGSize, around centre: CGPoint, rotation: CGFloat) -> CGRect? {
        let reach = CGSize(width: size.width * abs(cos(rotation)) + size.height * abs(sin(rotation)),
                           height: size.width * abs(sin(rotation)) + size.height * abs(cos(rotation)))
        let room = canvas.insetBy(dx: clearance, dy: clearance)
        guard reach.width <= room.width, reach.height <= room.height else { return nil }
        func clamp(_ c: CGPoint) -> CGPoint {
            CGPoint(x: min(max(c.x, room.minX + reach.width / 2), room.maxX - reach.width / 2),
                    y: min(max(c.y, room.minY + reach.height / 2), room.maxY - reach.height / 2))
        }
        func outline(_ c: CGPoint) -> CGRect {
            CGRect(x: c.x - reach.width / 2, y: c.y - reach.height / 2, width: reach.width, height: reach.height)
        }
        var c = clamp(centre)
        let card = titleCard.insetBy(dx: -clearance, dy: -clearance)
        let box = outline(c)
        if box.intersects(card) {
            // Move off the card the shorter way, horizontally or vertically.
            let dx = box.midX > card.midX ? card.maxX - box.minX : card.minX - box.maxX
            let dy = box.midY > card.midY ? card.maxY - box.minY : card.minY - box.maxY
            if abs(dx) < abs(dy) { c.x += dx } else { c.y += dy }
            c = clamp(c)
            // A print pushed flush against the card's clearance counts as clear, at every canvas size.
            let slack = clearance / 100
            if outline(c).intersects(card.insetBy(dx: slack, dy: slack)) { return nil }
        }
        return CGRect(x: c.x - size.width / 2, y: c.y - size.height / 2, width: size.width, height: size.height)
    }
}

/// SplitMix64: a small, fast generator whose sequence depends only on its seed.
struct SeededRandom {
    private var state: UInt64

    init(seed: Int) { state = UInt64(bitPattern: Int64(seed)) }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// A value in 0..<1.
    mutating func unit() -> CGFloat { CGFloat(next() >> 11) / CGFloat(1 << 53) }
}
