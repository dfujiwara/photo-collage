import CoreGraphics
import Foundation

/// What the layout needs to know about one photo.
public struct LayoutPhoto: Equatable, Sendable {
    /// Upright width divided by upright height.
    public var aspectRatio: CGFloat
    public var featured: Bool
    /// Faces found in the photo, in unit coordinates of the upright photo (origin bottom-left).
    /// No photo drawn above this one, nor the title card, covers the part of a face that shows.
    public var faces: [CGRect]
    /// The box the crop is aimed at, in the same coordinates; nil centres the crop.
    public var subject: CGRect?

    public init(aspectRatio: CGFloat, featured: Bool, faces: [CGRect] = [], subject: CGRect? = nil) {
        self.aspectRatio = aspectRatio
        self.featured = featured
        self.faces = faces
        self.subject = subject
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

extension Collage {
    /// Arranges photos on a canvas of any size: the geometry is proportional to the canvas, so a
    /// small draft and the full-size collage have the same arrangement. Featured photos form a
    /// cluster of thinly bordered prints, barely tilted. The others are white-bordered prints, each tilted 3-8 degrees,
    /// laid in one ring around two or three sides of the cluster and tucked over its edges and over
    /// each other; the title card is a piece of that ring in the chosen corner, no print covers it,
    /// and the prints follow the ring clockwise from it. The more prints, the smaller they get and the
    /// more they overlap. With 1-3 photos every photo is featured; when none is, the first one is. No
    /// photos give a layout holding only the title card. The seed fixes the structure (which sides
    /// the ring wraps, where the cluster sits, how the ring is spaced) and each print's tilt, overlap
    /// and offset: the same photos and seed always give the same placements.
    public static func layout(_ photos: [LayoutPhoto], canvas: CGSize, titleCorner: TitleCorner,
                              seed: Int = defaultSeed) -> CollageLayout {
        let featured = featuredIndices(photos)
        let small = photos.indices.filter { !featured.contains($0) }

        // The margin and gaps scale with the canvas: 28 units on a 1600-unit short edge.
        let unit = min(canvas.width, canvas.height) / 1600
        let gap = unit * 28
        let bounds = CGRect(origin: .zero, size: canvas).insetBy(dx: gap, dy: gap)
        var random = SeededRandom(seed: seed)
        let ring = Ring(prints: small.count, in: bounds, gap: gap, corner: titleCorner, seed: seed, random: &random)

        let (printBorder, featuredBorder) = (unit * 22, unit * 12)
        func placement(_ index: Int, frame: CGRect, rotation: CGFloat) -> PhotoPlacement {
            let edge = featured.contains(index) ? featuredBorder : printBorder
            return PhotoPlacement(frame: frame, rotation: rotation,
                                  crop: fillCrop(aspectRatio: photos[index].aspectRatio,
                                                 frame: frame.insetBy(dx: edge, dy: edge).size,
                                                 subject: photos[index].subject),
                                  zIndex: 0, border: edge)
        }

        // The featured cluster: the first arrangement in which no featured photo covers a face of
        // one drawn before it. Each photo tilts within half a gap of its frame, so it stays on the
        // canvas and off the title card.
        let tilts = featured.map { _ in featuredTilt(random: &random) }
        var placements = photos.indices.map { placement($0, frame: .zero, rotation: 0) }
        for arrangement in featuredFrames(featured.count, in: ring.cluster, gap: gap) {
            let cluster = zip(featured, zip(arrangement, tilts)).map { index, frameAndTilt in
                placement(index, frame: frameAndTilt.0.shrunk(toHoldTilt: frameAndTilt.1, slack: gap / 2),
                          rotation: frameAndTilt.1)
            }
            let clear = cluster.indices.allSatisfy { later in
                let outline = Self.outline(of: cluster[later])
                return (0..<later).allSatisfy { earlier in
                    !faceBoxes(photos[featured[earlier]].faces, in: cluster[earlier]).contains(where: outline.intersects)
                }
            }
            for (index, featuredPlacement) in zip(featured, cluster) { placements[index] = featuredPlacement }
            if clear { break }
        }
        let smallestFeatured = featured.map { placements[$0].frame.width * placements[$0].frame.height }.min() ?? 0
        // Each print's own cell, kept well under the featured frames' size.
        let cells = ring.cells.map { $0.shrunk(toArea: 0.8 * smallestFeatured) }

        // Faces already on the canvas, which no print placed after them may cover.
        var covered = featured.flatMap { faceBoxes(photos[$0].faces, in: placements[$0]) }
        let scatter = Scatter(canvas: CGRect(origin: .zero, size: canvas), clearance: gap / 2, titleCard: ring.titleCard,
                              cluster: ring.cluster, featured: featured.map { frames[$0] },
                              overlap: overlap(forPrints: small.count), largestArea: 0.9 * smallestFeatured)
        for (position, (index, cell)) in zip(small, cells).enumerated() {
            let tilt = printTilt(at: position, random: &random)
            // A later print may fall back to its own cell, so no face may be placed there.
            let laterCells = cells[(position + 1)...]
            placements[index] = scatter.place(cell, tilt: tilt, random: &random) { frame, rotation in
                let candidate = placement(index, frame: frame, rotation: rotation)
                let outline = Self.outline(of: candidate)
                guard !covered.contains(where: outline.intersects) else { return nil }
                let faces = faceBoxes(photos[index].faces, in: candidate)
                guard !faces.contains(where: { face in laterCells.contains(where: face.intersects) }) else { return nil }
                return candidate
            } ?? placement(index, frame: cell, rotation: 0)
            covered += faceBoxes(photos[index].faces, in: placements[index])
        }

        for (z, index) in (featured + small).enumerated() { placements[index].zIndex = z }
        return CollageLayout(photos: placements, titleCard: ring.titleCard)
    }

    /// The tilt of the print at this position around the ring, clockwise from the title card: 3-8
    /// degrees by a seeded amount, leaning the other way from its neighbours so the page doesn't lean.
    /// Every other print, from the first, tilts at least 5 degrees, so the prints average at least 4.
    private static func printTilt(at position: Int, random: inout SeededRandom) -> CGFloat {
        let degree = CGFloat.pi / 180
        let even = position.isMultiple(of: 2)
        let minTilt = (even ? 5 : 3) * degree, maxTilt = 8 * degree
        return (minTilt + (maxTilt - minTilt) * random.unit()) * (even ? 1 : -1)
    }

    /// The tilt of a featured photo: a seeded 0-1.5 degrees either way, so it stays a calm anchor.
    private static func featuredTilt(random: inout SeededRandom) -> CGFloat {
        let maxTilt: CGFloat = 1.5 * .pi / 180
        return maxTilt * (random.unit() * 2 - 1)
    }

    /// The photos drawn large: those flagged featured, or the first when none is; with 1-3 photos,
    /// every photo.
    static func featuredIndices(_ photos: [LayoutPhoto]) -> [Int] {
        var featured = photos.indices.filter { photos[$0].featured }
        if photos.count <= maxFeatured {
            featured += photos.indices.filter { !featured.contains($0) }
        } else if featured.isEmpty {
            featured = [0]
        }
        return featured
    }

    /// The canvas boxes around the parts of faces (unit coordinates of the upright photo) that a
    /// placement shows, turned with it.
    static func faceBoxes(_ faces: [CGRect], in placement: PhotoPlacement) -> [CGRect] {
        let crop = placement.crop, image = placement.imageFrame, frame = placement.frame
        return faces.compactMap { face in
            let visible = face.intersection(crop)
            guard !visible.isNull, !visible.isEmpty else { return nil }
            return boundingBox(corners(of: visible).map { point in
                CGPoint(x: image.minX + (point.x - crop.minX) / crop.width * image.width,
                        y: image.minY + (point.y - crop.minY) / crop.height * image.height)
            }, turnedBy: placement.rotation, about: CGPoint(x: frame.midX, y: frame.midY))
        }
    }

    /// The axis-aligned box around a placement's turned frame.
    static func outline(of placement: PhotoPlacement) -> CGRect {
        let frame = placement.frame
        return boundingBox(corners(of: frame), turnedBy: placement.rotation,
                           about: CGPoint(x: frame.midX, y: frame.midY))
    }

    private static func corners(of rect: CGRect) -> [CGPoint] {
        [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
         CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.maxX, y: rect.maxY)]
    }

    private static func boundingBox(_ points: [CGPoint], turnedBy angle: CGFloat, about centre: CGPoint) -> CGRect {
        let (cosine, sine) = (cos(angle), sin(angle))
        let turned = points.map { p in
            CGPoint(x: centre.x + (p.x - centre.x) * cosine - (p.y - centre.y) * sine,
                    y: centre.y + (p.x - centre.x) * sine + (p.y - centre.y) * cosine)
        }
        let xs = turned.map(\.x), ys = turned.map(\.y)
        return CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
    }

    /// How much each print grows past its cell, as a fraction of the cell: the more prints share the
    /// ring, the smaller their cells and the more they overlap each other.
    private static func overlap(forPrints count: Int) -> CGFloat {
        let crowding = CGFloat(min(max(count - 4, 0), 13)) / 13
        return 0.14 + 0.12 * crowding
    }

    /// The part of a photo, in unit coordinates, that fills a frame of the given size without
    /// letterboxing: centred on the subject box as far as the photo's edges allow, or on the photo's
    /// centre when there is no subject.
    public static func fillCrop(aspectRatio: CGFloat, frame: CGSize, subject: CGRect? = nil) -> CGRect {
        let frameRatio = frame.width / frame.height
        let centre = subject.map { CGPoint(x: $0.midX, y: $0.midY) } ?? CGPoint(x: 0.5, y: 0.5)
        func start(_ length: CGFloat, around middle: CGFloat) -> CGFloat {
            min(max(middle - length / 2, 0), 1 - length)
        }
        if aspectRatio > frameRatio {
            let width = frameRatio / aspectRatio
            return CGRect(x: start(width, around: centre.x), y: 0, width: width, height: 1)
        }
        let height = aspectRatio / frameRatio
        return CGRect(x: 0, y: start(height, around: centre.y), width: 1, height: height)
    }

    /// Arrangements of the featured photos in the cluster area, the preferred first. One photo takes
    /// the area. Two split it along its long side, and three give the first half and split the other
    /// half for the other two. The first arrangement overlaps neighbours a little, staggered so each
    /// overlap sits at their corners; the second staggers them the other way; the last, always
    /// usable, sets them a gap apart.
    private static func featuredFrames(_ count: Int, in area: CGRect, gap: CGFloat) -> [[CGRect]] {
        guard count > 1 else { return [[area]] }
        let wide = area.width >= area.height
        // How much of its length each photo gives up, across the split, so the overlaps fall at corners.
        let stagger: CGFloat = 0.25
        // Each split overlaps its two parts by 8% of a part's length, or sets them `gap` apart.
        func split(_ area: CGRect, overlapping: Bool) -> [CGRect] {
            func spacing(_ length: CGFloat) -> CGFloat { overlapping ? -0.08 * length / 2 : gap }
            let edge: CGRectEdge = wide ? .minXEdge : .maxYEdge
            let length = wide ? area.width : area.height
            let half = (length - spacing(length)) / 2
            let first = area.divided(atDistance: half, from: edge).slice
            let second = area.divided(atDistance: half + spacing(length), from: edge).remainder
            guard count > 2 else { return [first, second] }
            let otherEdge: CGRectEdge = wide ? .maxYEdge : .minXEdge
            let otherLength = wide ? second.height : second.width
            let quarter = (otherLength - spacing(otherLength)) / 2
            return [first, second.divided(atDistance: quarter, from: otherEdge).slice,
                    second.divided(atDistance: quarter + spacing(otherLength), from: otherEdge).remainder]
        }
        // Trims a frame across its split to (1 - stagger) of its length, kept at the high or low end.
        func trim(_ frame: CGRect, across: Bool, high: Bool) -> CGRect {
            // Across the split of two photos is the other axis from the long side.
            let alongX = across != wide
            let cut = (alongX ? frame.width : frame.height) * stagger
            let edge: CGRectEdge = alongX ? (high ? .minXEdge : .maxXEdge) : (high ? .minYEdge : .maxYEdge)
            return frame.divided(atDistance: cut, from: edge).remainder
        }
        func staggered(flipped: Bool) -> [CGRect] {
            let frames = split(area, overlapping: true)
            if count == 2 {
                return [trim(frames[0], across: true, high: !flipped), trim(frames[1], across: true, high: flipped)]
            }
            // The first reaches the other two at their inner corners; those two stagger against each
            // other along the long side.
            return [trim(frames[0], across: true, high: !flipped), frames[1],
                    trim(frames[2], across: false, high: !(wide != flipped))]
        }
        return [staggered(flipped: false), staggered(flipped: true), split(area, overlapping: false)]
    }
}

/// Places one print from its ring cell: grown and pushed over the featured cluster's nearest edge or
/// corner by seeded amounts, then kept inside the canvas and off the title card. The caller accepts
/// or refuses each try (it must keep faces clear). The search tries shallower reaches and spots slid
/// along the cluster's edges and round its corners before shrinking the print, settles for a spot
/// that reaches over no featured photo only after that, and straightens the print last; nil when
/// nothing is accepted.
private struct Scatter {
    let canvas: CGRect
    let clearance: CGFloat
    let titleCard: CGRect
    /// The area holding the featured photos, which every print reaches over.
    let cluster: CGRect
    /// The featured photos' frames: a print reaches over them but covers at most a quarter of each.
    let featured: [CGRect]
    let overlap: CGFloat
    /// No print grows past this area, so featured photos stay the largest.
    let largestArea: CGFloat

    /// The most of one featured photo's area a single print may cover, so they stay the anchors.
    private static let largestCover: CGFloat = 0.25
    /// The least of its own area a print must lay over a featured photo to count as reaching over it.
    private static let leastReach: CGFloat = 0.03

    func place(_ cell: CGRect, tilt: CGFloat, random: inout SeededRandom,
               accept: (_ frame: CGRect, _ rotation: CGFloat) -> PhotoPlacement?) -> PhotoPlacement? {
        // Draw every random value up front, so each print uses the same number of draws.
        let growth = overlap * (0.6 + 0.4 * random.unit())
        let depth = 0.15 + 0.2 * random.unit()
        let jitter = CGVector(dx: (random.unit() * 2 - 1) * 0.04, dy: (random.unit() * 2 - 1) * 0.04)

        let maxScale = (largestArea / (cell.width * cell.height)).squareRoot()
        let startScale = max(1, min(1 + growth, maxScale))
        // The seeded spot first, then shallower reaches, then spots slid along the edges and round
        // the corners, nearest first.
        let depths = [depth, depth * 0.6, depth * 0.3]
        let slides: [CGVector] = [CGVector(dx: 0, dy: 0)] + [0.3, 0.6, 0.9, 1.2].flatMap { k in
            [CGVector(dx: -k, dy: 0), CGVector(dx: k, dy: 0), CGVector(dx: 0, dy: -k), CGVector(dx: 0, dy: k)]
        }
        let centres = slides.flatMap { slide in
            depths.map { reach in
                let centre = reachingOver(cell, depth: reach, jitter: jitter)
                return CGPoint(x: centre.x + slide.dx * cell.width, y: centre.y + slide.dy * cell.height)
            }
        }
        for (rotation, mustReach) in [(tilt, true), (tilt, false), (0, false)] {
            var scale = startScale
            for _ in 0..<12 {
                let size = CGSize(width: cell.width * scale, height: cell.height * scale)
                for centre in centres {
                    guard let frame = fit(size, around: centre, rotation: rotation),
                          coversLittle(frame), !mustReach || reachesOver(frame),
                          let placement = accept(frame, rotation) else { continue }
                    return placement
                }
                scale *= 0.92
            }
        }
        // The caller falls back to the cell itself, untilted: it lies inside the margins, a gap from
        // the card, the cluster and every other cell.
        return nil
    }

    /// Whether the frame covers at most a quarter of every featured photo.
    private func coversLittle(_ frame: CGRect) -> Bool {
        featured.allSatisfy { photo in
            let shared = frame.intersection(photo)
            return shared.isNull || shared.width * shared.height <= Self.largestCover * photo.width * photo.height
        }
    }

    /// Whether the frame lays a real part of itself over a featured photo.
    private func reachesOver(_ frame: CGRect) -> Bool {
        featured.contains { photo in
            let shared = frame.intersection(photo)
            return !shared.isNull && shared.width * shared.height > Self.leastReach * frame.width * frame.height
        }
    }

    /// The centre that moves the cell over the cluster: on each axis, far enough that the cell
    /// reaches `depth` of its size into the cluster's span. A cell beside an edge reaches over that
    /// edge; one beyond a corner, over the corner.
    private func reachingOver(_ cell: CGRect, depth: CGFloat, jitter: CGVector) -> CGPoint {
        func shift(_ low: CGFloat, _ high: CGFloat, _ start: CGFloat, _ end: CGFloat, _ size: CGFloat) -> CGFloat {
            if low + high < start + end { return max(0, start + depth * size - high) }
            return min(0, end - depth * size - low)
        }
        return CGPoint(x: cell.midX + jitter.dx * cell.width
                           + shift(cell.minX, cell.maxX, cluster.minX, cluster.maxX, cell.width),
                       y: cell.midY + jitter.dy * cell.height
                           + shift(cell.minY, cell.maxY, cluster.minY, cluster.maxY, cell.height))
    }

    /// The frame of this size and tilt nearest `centre` whose rotated outline stays inside the
    /// canvas and clear of the title card, or nil when there is none nearby.
    private func fit(_ size: CGSize, around centre: CGPoint, rotation: CGFloat) -> CGRect? {
        let reach = CGSize(width: size.width * abs(cos(rotation)) + size.height * abs(sin(rotation)),
                           height: size.width * abs(sin(rotation)) + size.height * abs(cos(rotation)))
        let room = canvas.insetBy(dx: clearance, dy: clearance)
        guard reach.width <= room.width, reach.height <= room.height else { return nil }
        func clamp(_ middle: CGPoint) -> CGPoint {
            CGPoint(x: min(max(middle.x, room.minX + reach.width / 2), room.maxX - reach.width / 2),
                    y: min(max(middle.y, room.minY + reach.height / 2), room.maxY - reach.height / 2))
        }
        func outline(_ middle: CGPoint) -> CGRect {
            CGRect(x: middle.x - reach.width / 2, y: middle.y - reach.height / 2, width: reach.width, height: reach.height)
        }
        var middle = clamp(centre)
        let card = titleCard.insetBy(dx: -clearance, dy: -clearance)
        let box = outline(middle)
        if box.intersects(card) {
            // Move off the card the shorter way, horizontally or vertically.
            let dx = box.midX > card.midX ? card.maxX - box.minX : card.minX - box.maxX
            let dy = box.midY > card.midY ? card.maxY - box.minY : card.minY - box.maxY
            if abs(dx) < abs(dy) { middle.x += dx } else { middle.y += dy }
            middle = clamp(middle)
            // A print pushed flush against the card's clearance counts as clear, at every canvas size.
            let slack = clearance / 100
            if outline(middle).intersects(card.insetBy(dx: slack, dy: slack)) { return nil }
        }
        return CGRect(x: middle.x - size.width / 2, y: middle.y - size.height / 2, width: size.width, height: size.height)
    }
}

/// The structure of the wrap: a ring of bands along two or three sides of the canvas, around the
/// featured cluster in the rest. The title card sits in its corner, at the end of a band, and the
/// bands hold one cell per print, clockwise from the card. The seed picks the sides, nudges the
/// card, moves the cluster toward the unwrapped sides and spaces the cells. Cells lie a gap apart
/// from each other, the card and the cluster.
private struct Ring {
    private(set) var cluster: CGRect = .zero
    private(set) var titleCard: CGRect = .zero
    private(set) var cells: [CGRect] = []

    /// The canvas sides, clockwise from the top (Core Graphics coordinates: top is high y).
    private enum Side: Int, CaseIterable {
        case top, right, bottom, left
        var isHorizontal: Bool { self == .top || self == .bottom }
        var opposite: Side { Side(rawValue: (rawValue + 2) % 4)! }
    }

    init(prints: Int, in bounds: CGRect, gap: CGFloat, corner: TitleCorner, seed: Int, random: inout SeededRandom) {
        let shortEdge = min(bounds.width, bounds.height)
        let horizontal: Side = corner.isTop ? .top : .bottom
        let vertical: Side = corner.isLeft ? .left : .right
        let sides = Self.sides(prints: prints, horizontal: horizontal, vertical: vertical,
                               landscape: bounds.width >= bounds.height, seed: seed)

        // Band thickness: a print cell's short side, so the ring's length shares out among the pieces
        // (the card counts as one and a half) and shrinks as the count grows.
        let ringLength = sides.map { $0.isHorizontal ? bounds.width : bounds.height }.reduce(0, +)
        let along = ringLength / (CGFloat(prints) + 1.5) - gap
        let thickness = prints == 0 ? 0.3 * shortEdge : min(max(1.25 * along, 0.14 * shortEdge), 0.26 * shortEdge)

        // The card is in the corner's horizontal band when there is one: landscape, as deep as most
        // of the band.
        let cardSide = sides.contains(horizontal) ? horizontal : vertical
        var card = CGSize(width: 1.55 * 0.85 * thickness, height: 0.85 * thickness)
        if !cardSide.isHorizontal, prints == 0 { card = CGSize(width: thickness, height: thickness / 1.55) }
        var depth = [Side: CGFloat]()
        for side in sides { depth[side] = thickness }
        if !cardSide.isHorizontal { depth[cardSide] = max(thickness, card.width) }

        // Bands: horizontal ones span the canvas, vertical ones run between them.
        var bands = [Side: CGRect]()
        for side in sides {
            let d = depth[side]!
            switch side {
            case .top: bands[side] = CGRect(x: bounds.minX, y: bounds.maxY - d, width: bounds.width, height: d)
            case .bottom: bands[side] = CGRect(x: bounds.minX, y: bounds.minY, width: bounds.width, height: d)
            case .left, .right:
                let low = depth[.bottom].map { bounds.minY + $0 + gap } ?? bounds.minY
                let high = depth[.top].map { bounds.maxY - $0 - gap } ?? bounds.maxY
                let x = side == .left ? bounds.minX : bounds.maxX - d
                bands[side] = CGRect(x: x, y: low, width: d, height: high - low)
            }
        }

        // The card, nudged a little inward along and across its band.
        let nudge = CGVector(dx: random.unit() * gap * 0.5, dy: random.unit())
        let band = bands[cardSide]!
        if cardSide.isHorizontal {
            let slack = min(band.height - card.height, gap)
            let x = corner.isLeft ? band.minX + nudge.dx : band.maxX - card.width - nudge.dx
            let y = corner.isTop ? band.maxY - card.height - slack * nudge.dy : band.minY + slack * nudge.dy
            titleCard = CGRect(origin: CGPoint(x: x, y: y), size: card)
        } else {
            let slack = min(band.width - card.width, gap)
            let x = corner.isLeft ? band.minX + slack * nudge.dy : band.maxX - card.width - slack * nudge.dy
            let y = corner.isTop ? band.maxY - card.height - nudge.dx : band.minY + nudge.dx
            titleCard = CGRect(origin: CGPoint(x: x, y: y), size: card)
        }

        // The cluster takes the rest, moved a seeded way in from each unwrapped side so it sits
        // nearer the middle.
        var area = bounds
        for side in Side.allCases {
            let inset = depth[side].map { $0 + gap } ?? (thickness + gap) * (0.2 + 0.5 * random.unit())
            switch side {
            case .top: area.size.height -= inset
            case .bottom: area.origin.y += inset; area.size.height -= inset
            case .left: area.origin.x += inset; area.size.width -= inset
            case .right: area.size.width -= inset
            }
        }
        cluster = area

        // Cells: share the prints among the bands by free length, then split each band's free
        // length into seeded spans, clockwise.
        let outgoing: Side = corner == .topLeft ? .top : corner == .topRight ? .right
            : corner == .bottomRight ? .bottom : .left
        let order = (0..<4).map { Side(rawValue: (outgoing.rawValue + $0) % 4)! }.filter(sides.contains)
        let free = order.map { side -> (low: CGFloat, high: CGFloat) in
            let band = bands[side]!
            var (low, high) = side.isHorizontal ? (band.minX, band.maxX) : (band.minY, band.maxY)
            if side == cardSide {
                // The card sits at the band's low end (left, or bottom) or its high end.
                if side.isHorizontal ? corner.isLeft : !corner.isTop {
                    low = (side.isHorizontal ? titleCard.maxX : titleCard.maxY) + gap
                } else {
                    high = (side.isHorizontal ? titleCard.minX : titleCard.minY) - gap
                }
            }
            return (low, max(high, low))
        }
        let counts = Self.share(prints, by: free.map { $0.high - $0.low })
        for ((side, span), count) in zip(zip(order, free), counts) where count > 0 {
            let weights = (0..<count).map { _ in 0.75 + 0.5 * random.unit() }
            let total = weights.reduce(0, +)
            var start = span.low
            var spans: [(CGFloat, CGFloat)] = []
            for weight in weights {
                let length = (span.high - span.low) * weight / total
                spans.append((start, start + length))
                start += length
            }
            // Clockwise: the top runs left to right and the right top to bottom, and so on.
            if side == .right || side == .bottom { spans.reverse() }
            let band = bands[side]!
            let across = side.isHorizontal ? band.height : band.width
            for (low, high) in spans {
                let length = max(0, min(high - low - gap, 1.3 * thickness))
                let middle = (low + high) / 2
                cells.append(side.isHorizontal
                    ? CGRect(x: middle - length / 2, y: band.minY, width: length, height: across)
                    : CGRect(x: band.minX, y: middle - length / 2, width: across, height: length))
            }
        }
    }

    /// The wrapped sides. Each set includes a side of the title card's corner; the seed walks a fixed
    /// list, so consecutive seeds always give different structures. Prints too few for three sides
    /// get two; none get a single band, for the card.
    private static func sides(prints: Int, horizontal h: Side, vertical v: Side, landscape: Bool, seed: Int) -> Set<Side> {
        if prints == 0 { return [landscape ? v : h] }
        let options: [Set<Side>] = prints + 1 >= 5
            ? [[h, v, v.opposite], [h, v], [h, v, h.opposite], [h, h.opposite], [h, h.opposite, v.opposite],
               [v, v.opposite], [v, v.opposite, h.opposite]]
            : [[h, v], [h, h.opposite], [v, v.opposite], [h, v.opposite], [v, h.opposite]]
        let pick = ((seed - 1) % options.count + options.count) % options.count
        return options[pick]
    }

    /// Shares `count` among bands by their lengths, largest remainders first.
    private static func share(_ count: Int, by lengths: [CGFloat]) -> [Int] {
        let total = lengths.reduce(0, +)
        guard total > 0 else { return lengths.indices.map { $0 == 0 ? count : 0 } }
        let exact = lengths.map { CGFloat(count) * $0 / total }
        var shares = exact.map { Int($0) }
        let byRemainder = exact.indices.sorted { exact[$0] - CGFloat(shares[$0]) > exact[$1] - CGFloat(shares[$1]) }
        for index in byRemainder.prefix(count - shares.reduce(0, +)) { shares[index] += 1 }
        return shares
    }
}

extension CGRect {
    /// This rectangle, shrunk about its centre only as far as needed so that turned by `angle` it
    /// lies inside the original grown by `slack` on every side.
    fileprivate func shrunk(toHoldTilt angle: CGFloat, slack: CGFloat) -> CGRect {
        let (c, s) = (abs(cos(angle)), abs(sin(angle)))
        let k = Swift.min(1, (width + 2 * slack) / (width * c + height * s),
                          (height + 2 * slack) / (width * s + height * c))
        return insetBy(dx: width * (1 - k) / 2, dy: height * (1 - k) / 2)
    }

    /// This rectangle, shrunk about its centre to at most `area`.
    fileprivate func shrunk(toArea area: CGFloat) -> CGRect {
        let current = width * height
        guard current > area, current > 0 else { return self }
        let k = (area / current).squareRoot()
        return insetBy(dx: width * (1 - k) / 2, dy: height * (1 - k) / 2)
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
