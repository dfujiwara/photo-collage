import CoreGraphics
import Foundation

/// The canvas sides, clockwise from the top (Core Graphics coordinates: top is high y).
enum Side: Int, CaseIterable {
    case top, right, bottom, left

    var isHorizontal: Bool { self == .top || self == .bottom }
    /// Whether the side is at low coordinates: the left, or the bottom.
    var isLow: Bool { self == .left || self == .bottom }
    var opposite: Side { Side(rawValue: (rawValue + 2) % 4)! }

    /// The title corner's two sides, and the one the ring leaves the corner along, clockwise.
    static func of(_ corner: TitleCorner) -> (horizontal: Side, vertical: Side, outgoing: Side) {
        switch corner {
        case .topLeft: (.top, .left, .top)
        case .topRight: (.top, .right, .right)
        case .bottomRight: (.bottom, .right, .bottom)
        case .bottomLeft: (.bottom, .left, .left)
        }
    }
}

/// The structure of the wrap: a ring of bands along two or three sides of the canvas, around the
/// featured cluster in the rest. The title card sits in its corner, at the end of a band, and the
/// bands hold one cell per print, clockwise from the card. The seed picks the sides, nudges the
/// card, moves the cluster toward the unwrapped sides, spaces the cells and sizes them. Cells lie a
/// gap apart from each other, the card and the cluster, except in a ring so crowded that they would
/// otherwise vanish.
struct Ring {
    /// The area inside the ring, which the cells keep out of.
    let cluster: CGRect
    /// The part of the cluster area the featured photos fill: all of it, or less, centred, where all
    /// of it would take them past their target area.
    let room: CGRect
    /// Where in the cluster area the featured photos sit, on each axis from its low side (0) to its
    /// high side (1), where they leave some of it free: seeded, so seeds sharing a wrap place the
    /// cluster differently too.
    let spot: CGVector
    let titleCard: CGRect
    let cells: [CGRect]
    /// For each cell, whether its band runs along the top or bottom rather than up a side.
    let inHorizontalBand: [Bool]
    /// How many times the seeds have been through the list of wraps before this one: seeds sharing a
    /// wrap differ in it, and so in which prints reach deep and the corner the featured photos tuck at.
    let round: Int
    /// Toward the sides the ring leaves open, one unit across for each: (1, 0) with only the right open.
    let open: CGVector
    /// Whether the first print reaches deep, and so every other one from it; otherwise from the second.
    var deepFirst: Bool { round.isMultiple(of: 2) }
    /// Which of a featured shape's corners is tried first: every round but the first two moves it on,
    /// so that with deep and shallow swapping each round no two of the first rounds are alike.
    var tuckCorner: Int { (abs(round) + 1) / 2 }

    /// The title card's width over its height: a label a little wider than a 3:2 print, so a
    /// title and a subtitle sit on it comfortably.
    private static let cardAspect: CGFloat = 1.55
    /// The card's share of its band's depth, leaving the seed room to nudge it.
    private static let cardDepth: CGFloat = 0.85
    /// From this many prints the ring wraps three sides, so it reads as a ring and not a strip.
    private static let threeSidesFrom = 6
    /// A cell's length along its band: at most this share of the ring's thickness, so a print in a
    /// sparse band stays print-sized, and at least the smaller one, so none vanishes in a crowded band.
    /// Across its band a cell is at most `deepestCell` thicknesses deep, so a deepened band gives its
    /// prints a little more size and the rest as room to sit in and out.
    private static let longestCell: CGFloat = 1.3
    private static let shortestCell: CGFloat = 0.45
    private static let deepestCell: CGFloat = 1.4
    /// How much deeper than a print at the floor the thinnest band is, so that print can tilt in it
    /// without reaching over the cluster.
    private static let tiltRoom: CGFloat = 1.2
    /// Each cell's seeded size as a share of its slot, so neighbouring prints differ in size.
    private static let cellSizes: ClosedRange<CGFloat> = 0.85...1

    /// What the featured cluster asks of the ring.
    struct Cluster {
        /// The area the box round the featured frames should take: the bands thin, no further than a
        /// print cell at `printFloor` allows, until it reaches the upper bound, and the featured photos
        /// fill less of the cluster area where all of it would take them past that. Wraps that leave
        /// less than the lower bound even at their thinnest are not used; when every wrap does, only
        /// the roomiest are.
        let area: ClosedRange<CGFloat>
        let printFloor: CGFloat
        /// For a cluster area, the shapes (width over height) the featured photos fill; the bands
        /// deepen to bring the area to one of them.
        let shapes: (CGRect) -> ClosedRange<CGFloat>
        /// The area of the box round the featured frames filling a cluster area.
        let filledArea: (CGRect) -> CGFloat
    }

    /// What the seed fixes of the ring, the same for every candidate: everything but the card's nudge
    /// and the cells.
    struct Structure {
        let cluster: CGRect, room: CGRect, spot: CGVector, round: Int
        fileprivate let bands: [Side: CGRect]
        fileprivate let cardSize: CGSize, cardSide: Side
        fileprivate let corners: (horizontal: Side, vertical: Side, outgoing: Side)
        let prints: Int, thickness: CGFloat, natural: CGFloat, gap: CGFloat
    }

    /// The ring of a candidate: the structure, with the card nudged and the cells spaced and sized by
    /// `random`.
    init(_ structure: Structure, random: inout SeededRandom) {
        (cluster, room, spot, round) = (structure.cluster, structure.room, structure.spot, structure.round)
        let unwrapped = Side.allCases.filter { structure.bands[$0] == nil }
        open = CGVector(
            dx: unwrapped.reduce(0) { $0 + ($1 == .right ? 1 : $1 == .left ? -1 : 0) },
            dy: unwrapped.reduce(0) { $0 + ($1 == .top ? 1 : $1 == .bottom ? -1 : 0) })
        let nudge = CGVector(dx: random.unit(), dy: random.unit())
        titleCard = Self.titleCard(
            structure.cardSize, in: structure.bands[structure.cardSide]!, side: structure.cardSide,
            corner: structure.corners, gap: structure.gap, nudge: nudge)
        (cells, inHorizontalBand) = Self.cells(
            structure.prints, in: structure.bands, corner: structure.corners,
            card: titleCard, cardSide: structure.cardSide,
            thickness: structure.thickness, natural: structure.natural,
            deepFirst: round.isMultiple(of: 2), gap: structure.gap, random: &random)
    }
}

extension Ring {
    /// The seed's structure: `needs` gives, for a cluster area, the shapes the featured photos fill,
    /// and the bands deepen to bring the area to one of them; and the area of the box round the
    /// featured frames filling it, which the bands thin to bring within its band.
    static func structure(
        prints: Int, in bounds: CGRect, gap: CGFloat, corner: TitleCorner, seed: Int,
        cluster needs: Cluster
    ) -> Structure {
        let (target, least, printFloor) = (needs.area.upperBound, needs.area.lowerBound, needs.printFloor)
        let (clusterShapes, featuredArea) = (needs.shapes, needs.filledArea)
        let corners = Side.of(corner)
        // A wrap's natural thickness, from its length and the prints; the card keeps the size that
        // gives it, however thin the bands get, and its band keeps room for it.
        func card(_ sides: Set<Side>) -> (natural: CGFloat, side: Side, size: CGSize, floor: [Side: CGFloat]) {
            let natural = Self.thickness(prints: prints, sides: sides, in: bounds, gap: gap)
            let side = sides.contains(corners.horizontal) ? corners.horizontal : corners.vertical
            let size = Self.cardSize(thickness: natural, side: side, prints: prints)
            return (natural, side, size, [side: side.isHorizontal ? size.height : size.width])
        }
        // Bands thinner than the natural thickness leave the featured photos more room, but a print
        // cell keeps to the floor, with room to tilt. With no prints, only the card's band is left.
        func thinnest(_ natural: CGFloat) -> CGFloat {
            prints > 0 ? min(natural, Self.tiltRoom * printFloor / Self.cellSizes.lowerBound) : 0
        }
        // The cluster area a wrap leaves at a thickness, and the depths and insets that leave it, the
        // cluster `insetShare` of a band and its gap in from each unwrapped side.
        func layout(_ sides: Set<Side>, thickness: CGFloat, insetShare: (Side) -> CGFloat)
            -> (area: CGRect, depth: [Side: CGFloat], inset: [Side: CGFloat])
        {
            // No band thins below a print cell at the floor, and the card's keeps room for the card.
            let floor = Dictionary(
                uniqueKeysWithValues: sides.map { side in
                    (side, max(card(sides).floor[side] ?? 0, prints > 0 ? printFloor / Self.cellSizes.lowerBound : 0))
                })
            var depth = [Side: CGFloat]()
            for side in sides { depth[side] = max(thickness, floor[side] ?? 0) }
            var inset = [Side: CGFloat]()
            for side in Side.allCases where depth[side] == nil { inset[side] = (thickness + gap) * insetShare(side) }
            let area = Self.cluster(in: bounds, depth: depth, inset: inset, gap: gap)
            (depth, inset) = Self.fitting(
                area, to: clusterShapes(area), depth: depth, floor: floor, inset: inset,
                thickness: thickness)
            return (Self.cluster(in: bounds, depth: depth, inset: inset, gap: gap), depth, inset)
        }
        // Shares of the bounds, rounded, so a draft and the full-size collage, whose areas differ by
        // rounding error, rank and keep the wraps the same.
        func share(_ area: CGFloat) -> CGFloat { (100 * area / (bounds.width * bounds.height)).rounded() / 100 }
        let (sides, round) = Self.sides(
            prints: prints, corner: corners, landscape: bounds.width >= bounds.height,
            seed: seed, least: share(least)
        ) { option in
            // The most room this wrap leaves the featured photos: at its thinnest, the cluster against
            // the unwrapped sides.
            let natural = card(option).natural
            return share(featuredArea(layout(option, thickness: thinnest(natural), insetShare: { _ in 0 }).area))
        }
        let (natural, cardSide, cardSize, _) = card(sides)
        // Where the cluster sits is structure, so the seed fixes it for every candidate: drawn from a
        // stream of the seed's own, apart from the first candidate's, which is the seed itself.
        var structure = SeededRandom(seed: ~seed)
        let insets = Dictionary(uniqueKeysWithValues: Side.allCases.map { ($0, structure.unit()) })
        let spot = CGVector(dx: structure.unit(), dy: structure.unit())
        func seeded(_ side: Side) -> CGFloat {
            Self.unwrappedInset.lowerBound + (Self.unwrappedInset.upperBound - Self.unwrappedInset.lowerBound) * insets[
                side]!
        }
        // Thin the bands until the featured photos reach their target; then, if they still fall short,
        // move the cluster out toward the unwrapped sides.
        let thickness = Self.largest(in: thinnest(natural)...natural) {
            featuredArea(layout(sides, thickness: $0, insetShare: seeded).area) >= target
        }
        let insetScale = Self.largest(in: 0...1) { k in
            featuredArea(layout(sides, thickness: thickness, insetShare: { seeded($0) * k }).area) >= target
        }
        let (area, depth, _) = layout(sides, thickness: thickness, insetShare: { seeded($0) * insetScale })
        func shrunk(_ k: CGFloat) -> CGRect {
            area.insetBy(dx: area.width * (1 - k) / 2, dy: area.height * (1 - k) / 2)
        }
        return Structure(
            cluster: area, room: shrunk(Self.largest(in: 0...1) { featuredArea(shrunk($0)) <= target }),
            spot: spot, round: round, bands: Self.bands(depth, in: bounds, gap: gap),
            cardSize: cardSize, cardSide: cardSide, corners: corners,
            prints: prints, thickness: thickness, natural: natural, gap: gap)
    }

    /// The largest value in `range` that `holds`, which holds from the range's start up to some point;
    /// the start itself when it holds nowhere.
    private static func largest(in range: ClosedRange<CGFloat>, where holds: (CGFloat) -> Bool) -> CGFloat {
        if holds(range.upperBound) { return range.upperBound }
        var (low, high) = (range.lowerBound, range.upperBound)
        for _ in 0..<30 {
            let middle = (low + high) / 2
            if holds(middle) { low = middle } else { high = middle }
        }
        return low
    }

    /// How far the cluster sits in from an unwrapped side, as a share of a band and its gap: a seeded
    /// amount, so the cluster moves toward the middle by different amounts.
    private static let unwrappedInset: ClosedRange<CGFloat> = 0.2...0.7
    /// How far a band may thin or deepen to bring the cluster area to the featured photos' shape, as
    /// shares of its thickness: its prints stay prints and the ring stays one ring.
    private static let thinnestBand: CGFloat = 0.75
    private static let deepestBand: CGFloat = 2

    /// The depths and insets that bring the cluster area within `shapes`. The bands pinching the area
    /// thin first, as far as `floor` and `thinnestBand` allow; then the excess length on the other axis
    /// goes to the wrapped bands there, as far as `deepestBand` allows, and last to the unwrapped
    /// insets on that axis. What's left the featured photos leave as margin.
    private static func fitting(
        _ area: CGRect, to shapes: ClosedRange<CGFloat>, depth: [Side: CGFloat],
        floor: [Side: CGFloat], inset: [Side: CGFloat], thickness: CGFloat
    )
        -> (depth: [Side: CGFloat], inset: [Side: CGFloat])
    {
        guard area.width > 0, area.height > 0 else { return (depth, inset) }
        let shape = area.width / area.height
        guard !shapes.contains(shape) else { return (depth, inset) }
        let tooTall = shape < shapes.lowerBound
        let target = tooTall ? shapes.lowerBound : shapes.upperBound
        // The bands across the short dimension, and those across the long one.
        let (pinching, spare): ([Side], [Side]) =
            tooTall ? ([.left, .right], [.top, .bottom]) : ([.top, .bottom], [.left, .right])
        var (depth, inset) = (depth, inset)
        var (short, long) = tooTall ? (area.width, area.height) : (area.height, area.width)
        let scale = tooTall ? target : 1 / target
        let thin = pinching.filter { depth[$0] != nil }
        let need = long * scale - short
        for side in thin {
            let cut = max(
                0, min(need / CGFloat(thin.count), depth[side]! - max(floor[side] ?? 0, thinnestBand * thickness)))
            depth[side]! -= cut
            short += cut
        }
        var excess = long - short / scale
        let deepen = spare.filter { depth[$0] != nil }
        let share = excess / CGFloat(max(deepen.count, 1))
        for side in deepen {
            let grow = max(0, min(share, deepestBand * thickness - depth[side]!))
            depth[side]! += grow
            excess -= grow
        }
        let unwrapped = spare.filter { inset[$0] != nil }
        for side in unwrapped where excess > 0 { inset[side]! += excess / CGFloat(unwrapped.count) }
        return (depth, inset)
    }

    /// The wrapped sides. Each set includes a side of the title card's corner, and two sides are
    /// always next to each other, never opposite. From `threeSidesFrom` prints the ring always wraps
    /// three. The seed walks a list of the possible sets, so consecutive seeds give different
    /// structures; the list runs from the set that leaves the featured photos the most `room` to the
    /// least, so the first seeds give the best, and leaves out sets with less than `least` room, or
    /// when none has that much, all but the roomiest. Each round of the seeds through the list swaps
    /// which prints reach deep and moves the featured tuck, so seeds a round apart differ too (`round`).
    /// No prints get a single band, for the card.
    private static func sides(
        prints: Int, corner: (horizontal: Side, vertical: Side, outgoing: Side),
        landscape: Bool, seed: Int, least: CGFloat,
        room: (Set<Side>) -> CGFloat
    ) -> (sides: Set<Side>, round: Int) {
        let (h, v) = (corner.horizontal, corner.vertical)
        if prints == 0 {
            // The card's lone band along the side that leaves the featured photos the most room; along
            // the shorter page side where both leave the same.
            let (across, along): (Set<Side>, Set<Side>) = landscape ? ([v], [h]) : ([h], [v])
            return (room(along) > room(across) ? along : across, seed - 1)
        }
        let two: [Set<Side>] = [[h, v], [h, v.opposite], [v, h.opposite]]
        let three: [Set<Side>] = [
            [h, v, v.opposite], [h, v, h.opposite], [h, h.opposite, v.opposite],
            [v, v.opposite, h.opposite],
        ]
        let listed: [Set<Side>] =
            prints >= threeSidesFrom
            ? three
            : prints >= 4
                ? [two[0], three[0], two[1], three[1], two[2], three[2], three[3]]
                : two
        let ranked = listed.enumerated().map { ($0, room($1), $1) }.sorted { ($0.1, -$0.0) > ($1.1, -$1.0) }
        let enough = min(least, ranked[0].1)
        let options = ranked.filter { $0.1 >= enough }.map(\.2)
        let pick = ((seed - 1) % options.count + options.count) % options.count
        let round = (seed - 1 - pick) / options.count
        return (options[pick], round)
    }

    // "Ring" here is the ring of prints, not this type repeated.
    // swift-format-ignore: DontRepeatTypeInStaticProperties
    /// The ring's thickness, as a share of the canvas's short edge: at least enough for a readable print
    /// in a crowded ring, and at most enough to leave the featured photos most of the page.
    private static let thinnestRing: CGFloat = 0.14
    // swift-format-ignore: DontRepeatTypeInStaticProperties
    private static let thickestRing: CGFloat = 0.24

    /// Band thickness: a print cell's short side, so the ring's length shares out among the pieces
    /// (the card counts as one and a half) and shrinks as the count grows.
    private static func thickness(prints: Int, sides: Set<Side>, in bounds: CGRect, gap: CGFloat) -> CGFloat {
        let shortEdge = min(bounds.width, bounds.height)
        guard prints > 0 else { return 0.3 * shortEdge }
        let ringLength = sides.map { $0.isHorizontal ? bounds.width : bounds.height }.reduce(0, +)
        let along = ringLength / (CGFloat(prints) + 1.5) - gap
        return min(max(1.25 * along, thinnestRing * shortEdge), thickestRing * shortEdge)
    }

    /// The card: landscape and most of the band deep, or in a lone vertical band, as wide as the band.
    private static func cardSize(thickness: CGFloat, side: Side, prints: Int) -> CGSize {
        if !side.isHorizontal, prints == 0 { return CGSize(width: thickness, height: thickness / cardAspect) }
        return CGSize(width: cardAspect * cardDepth * thickness, height: cardDepth * thickness)
    }

    /// Bands: horizontal ones span the canvas, vertical ones run between them.
    private static func bands(_ depth: [Side: CGFloat], in bounds: CGRect, gap: CGFloat) -> [Side: CGRect] {
        var bands = [Side: CGRect]()
        for (side, d) in depth {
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
        return bands
    }

    /// The card in its corner of the band, nudged a seeded little inward along and across the band:
    /// `nudge` holds two seeded values in 0..<1.
    private static func titleCard(
        _ card: CGSize, in band: CGRect, side: Side,
        corner: (horizontal: Side, vertical: Side, outgoing: Side),
        gap: CGFloat, nudge: CGVector
    ) -> CGRect {
        let along = nudge.dx * gap * 0.5
        let slack = side.isHorizontal ? min(band.height - card.height, gap) : min(band.width - card.width, gap)
        let (alongX, alongY) = side.isHorizontal ? (along, slack * nudge.dy) : (slack * nudge.dy, along)
        func hug(_ low: CGFloat, _ high: CGFloat, _ size: CGFloat, atLow: Bool, by inset: CGFloat) -> CGFloat {
            atLow ? low + inset : high - size - inset
        }
        return CGRect(
            x: hug(band.minX, band.maxX, card.width, atLow: corner.vertical.isLow, by: alongX),
            y: hug(band.minY, band.maxY, card.height, atLow: corner.horizontal.isLow, by: alongY),
            width: card.width, height: card.height)
    }

    /// The cluster takes the rest: a gap in from each band, and `inset` in from each unwrapped side.
    private static func cluster(
        in bounds: CGRect, depth: [Side: CGFloat], inset: [Side: CGFloat],
        gap: CGFloat
    ) -> CGRect {
        var area = bounds
        for side in Side.allCases {
            let inset = depth[side].map { $0 + gap } ?? inset[side]!
            switch side {
            case .top: area.size.height -= inset
            case .bottom:
                area.origin.y += inset
                area.size.height -= inset
            case .left:
                area.origin.x += inset
                area.size.width -= inset
            case .right: area.size.width -= inset
            }
        }
        return area
    }

    /// Cells: the prints shared among the bands by free length, each band's free length split into
    /// seeded spans, clockwise. Each cell takes a seeded share of its span and of the thickness; the
    /// prints that will reach deep sit at the band's inner edge and the shallow ones at its outer
    /// edge, alternately. A cell's length follows the ring's `natural` thickness, so a sparse ring
    /// thinned to give the featured photos room still has print-sized cells.
    private static func cells(
        _ prints: Int, in bands: [Side: CGRect],
        corner: (horizontal: Side, vertical: Side, outgoing: Side),
        card: CGRect, cardSide: Side, thickness: CGFloat, natural: CGFloat, deepFirst: Bool,
        gap: CGFloat,
        random: inout SeededRandom
    ) -> (cells: [CGRect], horizontal: [Bool]) {
        let order = (0..<4).map { Side(rawValue: (corner.outgoing.rawValue + $0) % 4)! }.filter { bands[$0] != nil }
        let free = order.map { side -> (low: CGFloat, high: CGFloat) in
            let band = bands[side]!
            var (low, high) = side.isHorizontal ? (band.minX, band.maxX) : (band.minY, band.maxY)
            if side == cardSide {
                // The card sits at the band's low end (left, or bottom) or its high end.
                let cardAtLow = (side.isHorizontal ? corner.vertical : corner.horizontal).isLow
                if cardAtLow {
                    low = (side.isHorizontal ? card.maxX : card.maxY) + gap
                } else {
                    high = (side.isHorizontal ? card.minX : card.minY) - gap
                }
            }
            return (low, max(high, low))
        }
        var cells: [CGRect] = []
        var horizontal: [Bool] = []
        let counts = share(prints, by: free.map { $0.high - $0.low })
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
                let size = cellSizes.lowerBound + (cellSizes.upperBound - cellSizes.lowerBound) * random.unit()
                let length = size * max(shortestCell * thickness, min(high - low - gap, longestCell * natural))
                let depth = size * min(across, deepestCell * thickness)
                let middle = (low + high) / 2
                // Deep prints at the inner edge: the top band's bottom, the right band's left, and so on.
                let inner = cells.count.isMultiple(of: 2) == deepFirst
                horizontal.append(side.isHorizontal)
                cells.append(
                    side.isHorizontal
                        ? CGRect(
                            x: middle - length / 2, y: (side == .top) == inner ? band.minY : band.maxY - depth,
                            width: length, height: depth)
                        : CGRect(
                            x: (side == .right) == inner ? band.minX : band.maxX - depth, y: middle - length / 2,
                            width: depth, height: length))
            }
        }
        return (cells, horizontal)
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
