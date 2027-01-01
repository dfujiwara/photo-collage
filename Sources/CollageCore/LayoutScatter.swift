import CoreGraphics
import Foundation

/// Places one print from its ring cell: grown and pushed over the nearest featured photo's nearest edge
/// or corner by seeded amounts, alternately deep and shallow around the ring, then kept inside the canvas
/// and off the title card. The caller accepts or refuses each try (it must keep faces clear). The
/// search tries shallower reaches and spots slid along the cluster's edges and round its corners
/// before shrinking the print. Failing that it settles for a spot over a neighbouring print or the
/// cluster, tilted, then straightened as the last resort; nil when nothing is accepted.
struct Scatter {
    let canvas: CGRect
    let clearance: CGFloat
    let titleCard: CGRect
    /// The featured photos, tilt included: a print reaches over them but covers at most a quarter of each.
    let featured: [PhotoPlacement]
    /// The boxes round the featured photos' turned frames.
    private let outlines: [CGRect]
    let overlap: CGFloat
    /// No print grows past this area, so featured photos stay the largest.
    let largestArea: CGFloat
    /// The print's border, which keeps its width as the print grows or shrinks, so the photo inside
    /// keeps its shape and its crop keeps its faces.
    let border: CGFloat
    /// No print shrinks so far that its shorter side is less than this.
    let floor: CGFloat

    init(
        canvas: CGRect, clearance: CGFloat, titleCard: CGRect, featured: [PhotoPlacement], overlap: CGFloat,
        largestArea: CGFloat, border: CGFloat, floor: CGFloat
    ) {
        (self.canvas, self.clearance, self.titleCard, self.featured) = (canvas, clearance, titleCard, featured)
        (self.overlap, self.largestArea, self.border, self.floor) = (overlap, largestArea, border, floor)
        outlines = featured.map(Collage.outline)
    }

    /// The most of one featured photo's area a single print may cover, so they stay the anchors.
    private static let largestCover: CGFloat = 0.25
    /// The least of its own area a print must lay over another photo to count as reaching over it:
    /// more than a brush of the borders.
    private static let leastReach: CGFloat = 0.03
    /// How far a print reaches into the cluster, as a share of its own size: alternately deep and
    /// shallow around the ring, so neighbouring prints don't line up along the band.
    private static let deepReach: ClosedRange<CGFloat> = 0.34...0.45
    private static let shallowReach: ClosedRange<CGFloat> = 0.05...0.12
    /// The seeded reach first, then shallower ones, which clear more of the featured faces.
    private static let reachSteps: [CGFloat] = [1, 0.6, 0.3]
    /// How far spots slide along the featured photo's edge and round its corners, in cell lengths,
    /// nearest first: far enough to reach a free stretch of edge or a neighbouring print. Slides along
    /// the edge come before slides across it, which would undo the print's seeded reach.
    private static let slideSteps: [CGFloat] = [0.3, 0.6, 0.9, 1.2]
    /// How far a print tucked over a neighbour's edge lies over it, as a share of the print: enough to
    /// read as an overlap, little enough to clear most of the neighbour.
    private static let tuckShare: CGFloat = 0.12
    /// Each shrink of a print that found no spot, and how many before giving up on that tier.
    private static let shrinkStep: CGFloat = 0.9
    private static let shrinkSteps = 10

    /// `alongX` says the cell's band runs left to right, so slides along it are horizontal.
    func place(
        _ cell: CGRect, deep: Bool, alongX: Bool, tilt: CGFloat, neighbours: [PhotoPlacement],
        random: inout SeededRandom,
        accept: (_ frame: CGRect, _ rotation: CGFloat) -> PhotoPlacement?
    ) -> PhotoPlacement? {
        // Draw every random value up front, so each print uses the same number of draws.
        let growth = overlap * (0.6 + 0.4 * random.unit())
        let reaches = deep ? Self.deepReach : Self.shallowReach
        let depth = reaches.lowerBound + (reaches.upperBound - reaches.lowerBound) * random.unit()
        let jitter = CGVector(dx: (random.unit() * 2 - 1) * 0.04, dy: (random.unit() * 2 - 1) * 0.04)

        let maxScale = (largestArea / (cell.width * cell.height)).squareRoot()
        let startScale = max(1, min(1 + growth, maxScale))
        // The scale that brings the print's shorter side down to the floor.
        let shortSide = min(cell.width, cell.height)
        let leastScale = min(1, (floor - 2 * border) / (shortSide - 2 * border))
        let target = nearestFeatured(to: cell)
        let along = Self.slideSteps.flatMap { k in
            alongX
                ? [CGVector(dx: -k, dy: 0), CGVector(dx: k, dy: 0)]
                : [CGVector(dx: 0, dy: -k), CGVector(dx: 0, dy: k)]
        }
        let across = along.map { CGVector(dx: $0.dy, dy: $0.dx) }
        let slides = [CGVector(dx: 0, dy: 0)] + along + across
        func slid(_ centre: CGPoint) -> [CGPoint] {
            slides.map { CGPoint(x: centre.x + $0.dx * cell.width, y: centre.y + $0.dy * cell.height) }
        }
        let reaching = Self.reachSteps.map {
            reachingOver(
                cell, target, depth: depth * $0, jitter: jitter,
                further: deep ? alongX : nil)
        }
        let over = reaching.map(slid).transposed()
        let anyPhoto = featured + neighbours
        // Over the cluster, tilted; then over any photo already down, tilted; then over one, straight.
        // A print settling for a neighbour may also stay in its band, slid along, or tuck just over the
        // nearest edge of each photo already down, nearest first.
        for (rotation, targets) in [(tilt, featured), (tilt, anyPhoto), (0, anyPhoto)] {
            var scale = startScale
            for step in 0..<Self.shrinkSteps {
                // The last shrink stops at the floor, and none goes past it.
                if step > 0, scale * Self.shrinkStep < leastScale {
                    guard scale > leastScale else { break }
                    scale = leastScale
                } else if step > 0 {
                    scale *= Self.shrinkStep
                }
                let image = CGSize(width: (cell.width - 2 * border) * scale, height: (cell.height - 2 * border) * scale)
                let size = CGSize(width: image.width + 2 * border, height: image.height + 2 * border)
                let centres =
                    targets.count == featured.count
                    ? over
                    : over + slid(CGPoint(x: cell.midX, y: cell.midY)) + tucking(cell, size: size, under: anyPhoto)
                for centre in centres {
                    guard let frame = fit(size, around: centre, rotation: rotation),
                        reachesOver(frame, any: targets), coversLittle(frame),
                        let placement = accept(frame, rotation)
                    else { continue }
                    return placement
                }
            }
        }
        // The caller falls back to the cell itself, tilted inside it: it lies inside the margins, a gap
        // from the card, the cluster and every other cell.
        return nil
    }

    /// Centres that lay a print of this size just over an edge of each photo, by `tuckShare` of the
    /// print, nearest photo first: over the edge facing the cell, then the two edges beside it; on each,
    /// near the cell's own position along it and at its two ends, where faces are fewer.
    private func tucking(_ cell: CGRect, size: CGSize, under photos: [PhotoPlacement]) -> [CGPoint] {
        let centre = CGPoint(x: cell.midX, y: cell.midY)
        let nearest = photos.map(\.frame).sorted {
            hypot($0.midX - centre.x, $0.midY - centre.y) < hypot($1.midX - centre.x, $1.midY - centre.y)
        }
        return nearest.flatMap { frame -> [CGPoint] in
            let (dx, dy) = (centre.x - frame.midX, centre.y - frame.midY)
            let facingSide = abs(dx) * frame.height >= abs(dy) * frame.width
            // Each edge as an axis (horizontal: the left or right edge) and a direction.
            let (sx, sy): (CGFloat, CGFloat) = (dx < 0 ? -1 : 1, dy < 0 ? -1 : 1)
            let edges: [(Bool, CGFloat)] =
                facingSide ? [(true, sx), (false, sy), (false, -sy)] : [(false, sy), (true, sx), (true, -sx)]
            return edges.flatMap { horizontal, direction -> [CGPoint] in
                if horizontal {
                    let x = frame.midX + direction * (frame.width + size.width * (1 - 2 * Self.tuckShare)) / 2
                    let ends = (frame.height + size.height) / 2 - Self.tuckShare * size.height
                    return [
                        min(max(centre.y, frame.midY - ends), frame.midY + ends), frame.midY - ends, frame.midY + ends,
                    ]
                    .map { CGPoint(x: x, y: $0) }
                }
                let y = frame.midY + direction * (frame.height + size.height * (1 - 2 * Self.tuckShare)) / 2
                let ends = (frame.width + size.width) / 2 - Self.tuckShare * size.width
                return [min(max(centre.x, frame.midX - ends), frame.midX + ends), frame.midX - ends, frame.midX + ends]
                    .map { CGPoint(x: $0, y: y) }
            }
        }
    }

    /// Whether the frame covers at most a quarter of every featured photo. The overlap is measured
    /// against the box around the photo's turned frame, so it never undercounts.
    private func coversLittle(_ frame: CGRect) -> Bool {
        zip(featured, outlines).allSatisfy { photo, outline in
            let shared = frame.intersection(outline)
            return shared.isNull
                || shared.width * shared.height <= Self.largestCover * photo.frame.width * photo.frame.height
        }
    }

    /// Whether the frame lays a real part of itself over one of these photos' frames.
    private func reachesOver(_ frame: CGRect, any photos: [PhotoPlacement]) -> Bool {
        photos.contains { photo in
            let shared = frame.intersection(photo.frame)
            return !shared.isNull && shared.width * shared.height > Self.leastReach * frame.width * frame.height
        }
    }

    /// The gap between two spans on one axis; 0 when they overlap.
    private static func distance(_ low: CGFloat, _ high: CGFloat, _ start: CGFloat, _ end: CGFloat) -> CGFloat {
        max(0, start - high, low - end)
    }

    /// The outline of the featured photo nearest the cell, which its print reaches over.
    private func nearestFeatured(to cell: CGRect) -> CGRect {
        func gap(_ r: CGRect) -> CGFloat {
            hypot(
                Self.distance(cell.minX, cell.maxX, r.minX, r.maxX), Self.distance(cell.minY, cell.maxY, r.minY, r.maxY)
            )
        }
        return outlines.min { gap($0) < gap($1) } ?? cell
    }

    /// The centre that moves the cell over the featured photo nearest it, `cluster`: on each axis, far
    /// enough that the cell reaches `depth` of its size into the photo's span. A cell beside an edge
    /// reaches over that edge; one beyond a corner, over the corner. A deep print reaches across its
    /// band by `depth` of its mean side, from wherever its cell lies, even over the photo already in a
    /// band thinner than it, so it still reaches deeper than its shallow neighbours, whatever their
    /// sizes; `further` says whether that band runs left to right, and is nil for a shallow print.
    private func reachingOver(
        _ cell: CGRect, _ cluster: CGRect, depth: CGFloat, jitter: CGVector,
        further alongX: Bool?
    ) -> CGPoint {
        func shift(
            _ low: CGFloat, _ high: CGFloat, _ start: CGFloat, _ end: CGFloat, _ size: CGFloat,
            across: Bool
        ) -> CGFloat {
            let mean = (cell.width + cell.height) / 2
            if low + high < start + end {
                return across ? max(0, start - high) + depth * mean : max(0, start + depth * size - high)
            }
            return across ? min(0, end - low) - depth * mean : min(0, end - depth * size - low)
        }
        return CGPoint(
            x: cell.midX + jitter.dx * cell.width
                + shift(cell.minX, cell.maxX, cluster.minX, cluster.maxX, cell.width, across: alongX == false),
            y: cell.midY + jitter.dy * cell.height
                + shift(cell.minY, cell.maxY, cluster.minY, cluster.maxY, cell.height, across: alongX == true))
    }

    /// The frame of this size and tilt nearest `centre` whose rotated outline stays inside the
    /// canvas and clear of the title card, or nil when there is none nearby.
    private func fit(_ size: CGSize, around centre: CGPoint, rotation: CGFloat) -> CGRect? {
        let reach = TurnedFrame(CGRect(origin: .zero, size: size), rotation: rotation).outline.size
        let room = canvas.insetBy(dx: clearance, dy: clearance)
        guard reach.width <= room.width, reach.height <= room.height else { return nil }
        func clamp(_ middle: CGPoint) -> CGPoint {
            CGPoint(
                x: min(max(middle.x, room.minX + reach.width / 2), room.maxX - reach.width / 2),
                y: min(max(middle.y, room.minY + reach.height / 2), room.maxY - reach.height / 2))
        }
        func outline(_ middle: CGPoint) -> CGRect {
            CGRect(
                x: middle.x - reach.width / 2, y: middle.y - reach.height / 2, width: reach.width, height: reach.height)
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
        return CGRect(
            x: middle.x - size.width / 2, y: middle.y - size.height / 2, width: size.width, height: size.height)
    }
}
