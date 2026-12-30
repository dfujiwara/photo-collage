import CoreGraphics
import Foundation

/// What the layout needs to know about one photo.
public struct LayoutPhoto: Equatable, Sendable {
    /// Upright width divided by upright height.
    public var aspectRatio: CGFloat
    public var featured: Bool
    /// Faces found in the photo, in unit coordinates of the upright photo (origin bottom-left).
    /// Every crop holds them whole, and no photo drawn above this one, nor the title card, covers them.
    public var faces: [CGRect]
    /// Cats and dogs found in the photo, in the same coordinates, protected exactly as faces are.
    public var animals: [CGRect]
    /// The box the crop is aimed at, in the same coordinates; nil centres the crop.
    public var subject: CGRect?

    public init(aspectRatio: CGFloat, featured: Bool, faces: [CGRect] = [], animals: [CGRect] = [],
                subject: CGRect? = nil) {
        self.aspectRatio = aspectRatio
        self.featured = featured
        self.faces = faces
        self.animals = animals
        self.subject = subject
    }

    /// The boxes no crop cuts and nothing drawn above covers: the faces and the animals alike. The
    /// layout's face rule (and its fallbacks) applies to every one of them.
    var protected: [CGRect] { faces + animals }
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

    public init(frame: CGRect, rotation: CGFloat, crop: CGRect, zIndex: Int, border: CGFloat = 0) {
        (self.frame, self.rotation, self.crop, self.zIndex, self.border) = (frame, rotation, crop, zIndex, border)
    }

    /// The part of the frame the photo fills, inside its border.
    public var imageFrame: CGRect { frame.insetBy(dx: border, dy: border) }
}

/// A collage arrangement: one placement per photo, in the order the photos were given, and the
/// title card's rectangle. The title card is drawn above every photo.
public struct CollageLayout: Equatable, Sendable {
    public var photos: [PhotoPlacement]
    public var titleCard: CGRect

    public init(photos: [PhotoPlacement], titleCard: CGRect) {
        (self.photos, self.titleCard) = (photos, titleCard)
    }
}

extension Collage {
    /// A ring cell's area at most, as a share of the smallest featured frame: under the cap below,
    /// so a print still has room to grow over its neighbours.
    private static let cellShare: CGFloat = 0.45
    /// A print's area at most, as a share of the smallest featured frame, so featured photos stay the largest.
    private static let largestPrintShare: CGFloat = 0.55
    /// The most any frame's shape may differ from its photo's, either way: a fifth, so the photo still
    /// reads as itself and the crop leaves little out.
    static let largestStretch: CGFloat = 1.2
    /// Each shrink of a print left in its own cell that would still cover a face or bury a photo, and
    /// how many it may take.
    private static let fallbackShrink: CGFloat = 0.9
    private static let fallbackShrinks = 12

    /// Arranges photos on a canvas of any size: the geometry is proportional to the canvas, so a
    /// small draft and the full-size collage have the same arrangement. Every photo is a print with a
    /// white border, and every crop holds the photo's faces whole: where a frame's shape would cut a
    /// face, the frame changes shape instead. A cat or dog counts as a face throughout: every rule
    /// below that keeps a face whole and uncovered keeps an animal so too.
    ///
    /// Featured photos form a cluster of frames shaped like their photos (stretched by at most a
    /// fifth to fill the space), barely tilted, thinly bordered and tucked slightly over each other's
    /// corners where no face is. The box round the cluster takes its target share of the canvas
    /// (`Tuning.clusterShare`), as far as the ring around it can thin: the fewer the photos, the larger
    /// the share, and one featured photo takes it alone where three share it. The others, each tilted 3-8 degrees, are laid in one ring around two
    /// or three sides of the cluster (two sides only when next to each other, three from six prints),
    /// reaching alternately deeper and shallower and varying in size, tucked over the cluster's edges
    /// and over each other. The title card is a piece of that ring in the chosen corner, no print
    /// covers it, and the prints follow the ring clockwise from it. A print that finds no face-free
    /// spot over the cluster settles for one over a neighbouring print, is straightened only as the
    /// last resort, and if even that fails keeps its tilt inside its own ring cell. No photo is buried:
    /// the photos above it and the title card leave at least `Tuning.visibleShare` of each showing, and a
    /// print that would bury one looks for another spot exactly as for a face. The more prints, the
    /// smaller they get and the more they overlap, but no print's shorter side is less than
    /// `Tuning.printFloor` of the canvas's short edge, unless a print left in its own cell can keep a
    /// face or animal clear, or leave its neighbours showing, no other way.
    ///
    /// With 1-3 photos every photo is featured; when none is, the first one is. No photos give a
    /// layout holding only the title card. The seed fixes the structure (which sides the ring wraps,
    /// which corners the featured photos tuck at, which prints reach deep) and its candidates
    /// (`layoutCandidates`); the layout is the best-scoring candidate (`score`), the first of those
    /// scoring equally. The same photos and seed always give the same placements.
    public static func layout(_ photos: [LayoutPhoto], canvas: CGSize, titleCorner: TitleCorner,
                              seed: Int = defaultSeed) -> CollageLayout {
        var best: (layout: CollageLayout, value: Double)?
        for candidate in layoutCandidates(photos, canvas: canvas, titleCorner: titleCorner, seed: seed) {
            let value = score(candidate, canvas: canvas).value
            if best.map({ value > $0.value }) ?? true { best = (candidate, value) }
        }
        return best!.layout
    }

    /// The `Tuning.candidates` layouts a seed chooses among. They share the seed's structure and differ
    /// in everything its sub-seeds draw: where the cluster sits within its room and how its photos
    /// tilt, where the title card is nudged, how the ring is spaced, and each print's tilt, reach, size
    /// and offset. The first candidate's sub-seed is the seed itself.
    public static func layoutCandidates(_ photos: [LayoutPhoto], canvas: CGSize, titleCorner: TitleCorner,
                                        seed: Int = defaultSeed) -> [CollageLayout] {
        var subSeeds = SeededRandom(seed: seed)
        return (0..<max(1, Tuning.candidates)).map { k in
            let stream = k == 0 ? seed : Int(truncatingIfNeeded: subSeeds.next())
            return arrange(photos, canvas: canvas, titleCorner: titleCorner, seed: seed, stream: stream)
        }
    }

    /// One candidate: the structure from `seed`, every seeded amount drawn from `stream`.
    private static func arrange(_ photos: [LayoutPhoto], canvas: CGSize, titleCorner: TitleCorner,
                                seed: Int, stream: Int) -> CollageLayout {
        let featured = featuredIndices(photos)
        let small = photos.indices.filter { !featured.contains($0) }

        // The margin and gaps scale with the canvas: 28 units on a 1600-unit short edge.
        let unit = min(canvas.width, canvas.height) / 1600
        let gap = unit * 28
        let bounds = CGRect(origin: .zero, size: canvas).insetBy(dx: gap, dy: gap)
        var random = SeededRandom(seed: stream)
        let (printBorder, featuredBorder) = (unit * 22, unit * 12)
        let featuredPhotos = featured.map { photos[$0] }
        let featuredCluster = FeaturedCluster(featuredPhotos, border: featuredBorder)
        let canvasArea = canvas.width * canvas.height
        let ring = Ring(prints: small.count, in: bounds, gap: gap, corner: titleCorner, seed: seed, random: &random,
                        clusterArea: Tuning.clusterShare(photoCount: photos.count).upperBound * canvasArea,
                        leastClusterArea: Tuning.clusterShare(photoCount: photos.count).lowerBound * canvasArea,
                        printFloor: Tuning.printFloor * min(canvas.width, canvas.height),
                        clusterShapes: { featuredCluster.shapes(in: $0) },
                        featuredArea: { featuredCluster.filledArea(in: $0) })

        func placement(_ index: Int, frame: CGRect, rotation: CGFloat) -> PhotoPlacement {
            let edge = featured.contains(index) ? featuredBorder : printBorder
            let photo = photos[index]
            return PhotoPlacement(frame: frame, rotation: rotation,
                                  crop: fillCrop(aspectRatio: photo.aspectRatio,
                                                 frame: frame.insetBy(dx: edge, dy: edge).size,
                                                 subject: photo.subject, faces: photo.protected),
                                  zIndex: 0, border: edge)
        }

        // The featured cluster: the first arrangement in which no featured photo covers a face of
        // one drawn before it. Each photo tilts within half a gap of its frame, so it stays on the
        // canvas and off the title card.
        let tilts = featured.map { _ in featuredTilt(random: &random) }
        var placements = photos.indices.map { placement($0, frame: .zero, rotation: 0) }
        let arrangements = featuredCluster.arrangements(in: ring.room, gap: gap, seed: seed)
        for arrangement in arrangements {
            let cluster = zip(featured, zip(arrangement, tilts)).map { index, frameAndTilt in
                placement(index, frame: frameAndTilt.0.shrunk(toHoldTilt: frameAndTilt.1, slack: gap / 2,
                                                              border: featuredBorder),
                          rotation: frameAndTilt.1)
            }
            let clear = cluster.indices.allSatisfy { later in
                let outline = Self.outline(of: cluster[later])
                return (0..<later).allSatisfy { earlier in
                    !faceBoxes(photos[featured[earlier]].protected, in: cluster[earlier]).contains(where: outline.intersects)
                }
            }
            for (index, featuredPlacement) in zip(featured, cluster) { placements[index] = featuredPlacement }
            if clear { break }
        }
        let anchors = featured.map { placements[$0] }
        let smallestFeatured = anchors.map { $0.frame.width * $0.frame.height }.min() ?? 0
        let floor = Tuning.printFloor * min(canvas.width, canvas.height)
        // Each print's own cell, kept under the featured frames' size, shaped close to its photo so
        // its crop holds the photo's faces whole, and no smaller than the floor.
        let cells = zip(small, ring.cells).map { index, cell in
            cell.shrunk(toArea: cellShare * smallestFeatured)
                .reshaped(toImageRatioIn: printShapes(photos[index]), border: printBorder, within: bounds)
                .grown(toShortSide: floor, border: printBorder)
                .moved(outOf: ring.cluster, within: bounds)
        }

        // Faces already on the canvas, which no print placed after them may cover.
        var covered = featured.flatMap { faceBoxes(photos[$0].protected, in: placements[$0]) }
        // What shows of each photo already on the canvas, which no print placed after it may bury.
        var showing = featured.map { Showing(placements[$0], under: ring.titleCard) }
        for (later, index) in featured.enumerated() {
            for earlier in 0..<later { showing[earlier].cover(placements[index]) }
        }
        let scatter = Scatter(canvas: CGRect(origin: .zero, size: canvas), clearance: gap / 2, titleCard: ring.titleCard,
                              featured: anchors, overlap: overlap(forPrints: small.count),
                              largestArea: largestPrintShare * smallestFeatured, border: printBorder, floor: floor)
        var prints: [PhotoPlacement] = []
        for (position, (index, cell)) in zip(small, cells).enumerated() {
            let tilt = printTilt(at: position, random: &random)
            // A later print may fall back to its own cell, tilted a quarter gap past it, so no face
            // may be placed there.
            let laterCells = cells[(position + 1)...].map { $0.insetBy(dx: -gap / 4, dy: -gap / 4) }
            placements[index] = scatter.place(cell, deep: position.isMultiple(of: 2) == ring.deepFirst,
                                              alongX: ring.inHorizontalBand[position],
                                              tilt: tilt, neighbours: prints,
                                              random: &random) { frame, rotation in
                let candidate = placement(index, frame: frame, rotation: rotation)
                let outline = Self.outline(of: candidate)
                guard !covered.contains(where: outline.intersects) else { return nil }
                let faces = faceBoxes(photos[index].protected, in: candidate)
                guard !faces.contains(where: { face in laterCells.contains(where: face.intersects) }) else { return nil }
                guard !showing.contains(where: { $0.buried(by: candidate, outline: outline) }) else { return nil }
                return candidate
            } ?? {
                // Its own cell, tilted inside it and grown to the floor; smaller only where a print at
                // the floor, in a band thinner than it, would cover a face or an animal or bury a photo,
                // and then shrunk only as far as it must be.
                let inCell = cell.shrunk(toHoldTilt: tilt, slack: gap / 4, border: printBorder)
                let frames = [inCell.grown(toShortSide: floor, border: printBorder)]
                    + (0..<fallbackShrinks).map { inCell.scaled(by: pow(fallbackShrink, CGFloat($0)), border: printBorder) }
                let tries = frames.map { placement(index, frame: $0, rotation: tilt) }
                return tries.first { candidate in
                    let outline = Self.outline(of: candidate)
                    return !covered.contains(where: outline.intersects)
                        && !showing.contains { $0.buried(by: candidate, outline: outline) }
                } ?? tries.last!
            }()
            covered += faceBoxes(photos[index].protected, in: placements[index])
            for below in showing.indices { showing[below].cover(placements[index]) }
            showing.append(Showing(placements[index], under: ring.titleCard))
            prints.append(placements[index])
        }

        for (z, index) in (featured + small).enumerated() { placements[index].zIndex = z }
        return CollageLayout(photos: placements, titleCard: ring.titleCard)
    }

    /// The tilt of the print at this position around the ring, clockwise from the title card: 3-8
    /// degrees by a seeded amount spread evenly over that range, leaning the other way from its
    /// neighbours so the page doesn't lean.
    private static func printTilt(at position: Int, random: inout SeededRandom) -> CGFloat {
        let degree = CGFloat.pi / 180
        let minTilt = 3 * degree, maxTilt = 8 * degree
        return (minTilt + (maxTilt - minTilt) * random.unit()) * (position.isMultiple(of: 2) ? 1 : -1)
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

    /// The canvas boxes around a placement's faces (unit coordinates of the upright photo), turned
    /// with it. Each box is the whole face, even where the crop leaves part of it out, so a face
    /// crossing the crop's edge never counts as clear.
    static func faceBoxes(_ faces: [CGRect], in placement: PhotoPlacement) -> [CGRect] {
        let crop = placement.crop, image = placement.imageFrame, frame = placement.frame
        return faces.map { face in
            boundingBox(corners(of: face).map { point in
                CGPoint(x: image.minX + (point.x - crop.minX) / crop.width * image.width,
                        y: image.minY + (point.y - crop.minY) / crop.height * image.height)
            }, turnedBy: placement.rotation, about: CGPoint(x: frame.midX, y: frame.midY))
        }
    }

    /// The axis-aligned box around a placement's turned frame.
    static func outline(of placement: PhotoPlacement) -> CGRect {
        // The four corners turned one by one, as `boundingBox` turns them, without building arrays:
        // the layout asks this for every spot it tries.
        let frame = placement.frame
        let (cx, cy) = (frame.midX, frame.midY)
        let (cosine, sine) = (cos(placement.rotation), sin(placement.rotation))
        var (lowX, highX, lowY, highY) = (CGFloat.infinity, -CGFloat.infinity, CGFloat.infinity, -CGFloat.infinity)
        for (px, py) in [(frame.minX, frame.minY), (frame.maxX, frame.minY), (frame.minX, frame.maxY), (frame.maxX, frame.maxY)] {
            let x = cx + (px - cx) * cosine - (py - cy) * sine
            let y = cy + (px - cx) * sine + (py - cy) * cosine
            (lowX, highX, lowY, highY) = (min(lowX, x), max(highX, x), min(lowY, y), max(highY, y))
        }
        return CGRect(x: lowX, y: lowY, width: highX - lowX, height: highY - lowY)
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
    /// centre when there is no subject, then moved as little as needed to hold every face whole. When
    /// the faces don't fit the frame's shape, the crop is centred on them.
    public static func fillCrop(aspectRatio: CGFloat, frame: CGSize, subject: CGRect? = nil,
                                faces: [CGRect] = []) -> CGRect {
        let frameRatio = frame.width / frame.height
        let centre = subject.map { CGPoint(x: $0.midX, y: $0.midY) } ?? CGPoint(x: 0.5, y: 0.5)
        let keep = faceUnion(faces)
        func start(_ length: CGFloat, around middle: CGFloat, keeping low: CGFloat, _ high: CGFloat) -> CGFloat {
            var start = middle - length / 2
            if !keep.isNull {
                start = high - low <= length ? min(max(start, high - length), low) : (low + high - length) / 2
            }
            return min(max(start, 0), 1 - length)
        }
        if aspectRatio > frameRatio {
            let width = frameRatio / aspectRatio
            return CGRect(x: start(width, around: centre.x, keeping: keep.minX, keep.maxX), y: 0, width: width, height: 1)
        }
        let height = aspectRatio / frameRatio
        return CGRect(x: 0, y: start(height, around: centre.y, keeping: keep.minY, keep.maxY), width: 1, height: height)
    }

    /// The shapes a print's frame may take (width over height, inside the border): close to its photo's,
    /// and holding every face whole.
    private static func printShapes(_ photo: LayoutPhoto) -> ClosedRange<CGFloat> {
        let safe = faceSafeRatios(photo)
        return max(safe.lowerBound, photo.aspectRatio / largestStretch)...min(safe.upperBound, photo.aspectRatio * largestStretch)
    }

    /// The frame shapes (width over height, inside the border) whose fill-crop holds every face of the
    /// photo whole: the photo's own shape always does.
    static func faceSafeRatios(_ photo: LayoutPhoto) -> ClosedRange<CGFloat> {
        let keep = faceUnion(photo.protected).intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        guard !keep.isNull, keep.width > 0, keep.height > 0 else { return 0...CGFloat.infinity }
        return photo.aspectRatio * keep.width...photo.aspectRatio / keep.height
    }

    private static func faceUnion(_ faces: [CGRect]) -> CGRect { faces.reduce(CGRect.null) { $0.union($1) } }
}

/// What shows of one placed photo: a lattice of points over its turned frame, each marked once a
/// photo drawn above it, or the title card, covers it. The share of points left uncovered stands
/// for the share of the photo's area left visible.
private struct Showing {
    /// Points across each side of the frame: fine enough that the share is within about a percent.
    private static let lattice = 40
    private let placement: PhotoPlacement
    private let outline: CGRect
    /// Row by row: point `i * lattice + j` is the centre of the lattice cell `i` across and `j` up.
    private let points: [CGPoint]
    private var hidden: [Bool]
    private var hiddenCount = 0

    init(_ placement: PhotoPlacement, under card: CGRect) {
        let frame = placement.frame, n = Self.lattice
        let (c, s) = (cos(placement.rotation), sin(placement.rotation))
        self.placement = placement
        outline = Collage.outline(of: placement)
        // Plain loops, as in `newlyHidden`: this runs for every photo placed.
        var points: [CGPoint] = []
        points.reserveCapacity(n * n)
        var i = 0
        while i < n {
            let x = (CGFloat(i) + 0.5) / CGFloat(n) * frame.width - frame.width / 2
            var j = 0
            while j < n {
                let y = (CGFloat(j) + 0.5) / CGFloat(n) * frame.height - frame.height / 2
                points.append(CGPoint(x: frame.midX + x * c - y * s, y: frame.midY + x * s + y * c))
                j += 1
            }
            i += 1
        }
        self.points = points
        hidden = Array(repeating: false, count: n * n)
        if outline.intersects(card) {
            var k = 0
            while k < n * n {
                if card.contains(points[k]) { hide(k) }
                k += 1
            }
        }
    }

    /// Marks the points this placement, drawn above, covers.
    mutating func cover(_ above: PhotoPlacement) {
        for k in newlyHidden(by: above, outline: Collage.outline(of: above)) { hide(k) }
    }

    /// Whether `above`, whose turned frame lies in `outline`, drawn above, would hide more of the
    /// photo and leave less than `Tuning.visibleShare` of it showing.
    func buried(by above: PhotoPlacement, outline other: CGRect) -> Bool {
        let most = (1 - Collage.Tuning.visibleShare) * CGFloat(points.count)
        let more = newlyHidden(by: above, outline: other).count
        return more > 0 && CGFloat(hiddenCount + more) > most
    }

    private mutating func hide(_ k: Int) {
        hidden[k] = true
        hiddenCount += 1
    }

    /// The points not yet hidden that lie inside `above`'s turned frame. Only the lattice cells under
    /// the box round that frame, seen from this photo's own turned axes, are tried.
    private func newlyHidden(by above: PhotoPlacement, outline other: CGRect) -> [Int] {
        guard outline.intersects(other) else { return [] }
        let n = Self.lattice
        let (frame, angle) = (placement.frame, placement.rotation)
        let (c, s) = (cos(angle), sin(angle))
        // Its corners on this photo's lattice, in cells from the frame's bottom-left corner. The loops
        // below avoid generic sequences: they run for every spot tried, and unoptimised builds (the
        // tests) are slow through them.
        var (lowX, highX, lowY, highY) = (CGFloat.infinity, -CGFloat.infinity, CGFloat.infinity, -CGFloat.infinity)
        for p in Self.corners(of: above) {
            let (dx, dy) = (p.x - frame.midX, p.y - frame.midY)
            let x = (dx * c + dy * s + frame.width / 2) / frame.width * CGFloat(n)
            let y = (-dx * s + dy * c + frame.height / 2) / frame.height * CGFloat(n)
            (lowX, highX, lowY, highY) = (min(lowX, x), max(highX, x), min(lowY, y), max(highY, y))
        }
        let firstI = max(0, Int((lowX - 0.5).rounded(.up))), lastI = min(n - 1, Int((highX - 0.5).rounded(.down)))
        let firstJ = max(0, Int((lowY - 0.5).rounded(.up))), lastJ = min(n - 1, Int((highY - 0.5).rounded(.down)))
        guard firstI <= lastI, firstJ <= lastJ else { return [] }
        let aboveFrame = above.frame
        let (ac, as_) = (cos(above.rotation), sin(above.rotation))
        let (halfWidth, halfHeight) = (aboveFrame.width / 2, aboveFrame.height / 2)
        var found: [Int] = []
        var i = firstI
        while i <= lastI {
            var j = firstJ
            while j <= lastJ {
                let k = i * n + j
                if !hidden[k] {
                    let dx = points[k].x - aboveFrame.midX, dy = points[k].y - aboveFrame.midY
                    if abs(dx * ac + dy * as_) <= halfWidth && abs(-dx * as_ + dy * ac) <= halfHeight { found.append(k) }
                }
                j += 1
            }
            i += 1
        }
        return found
    }

    /// A placement's four corners on the canvas, turned with it.
    private static func corners(of placement: PhotoPlacement) -> [CGPoint] {
        let frame = placement.frame
        let (c, s) = (cos(placement.rotation), sin(placement.rotation))
        let (x, y) = (frame.width / 2, frame.height / 2)
        return [CGPoint(x: frame.midX - x * c + y * s, y: frame.midY - x * s - y * c),
                CGPoint(x: frame.midX + x * c + y * s, y: frame.midY + x * s - y * c),
                CGPoint(x: frame.midX + x * c - y * s, y: frame.midY + x * s + y * c),
                CGPoint(x: frame.midX - x * c - y * s, y: frame.midY - x * s + y * c)]
    }
}

/// Arrangements of the featured photos in the cluster area, the preferred first. Each frame has its
/// photo's shape, stretched along one axis by at most `maxStretch` to fill the area, and less when that
/// would crop out a face. The photos tuck slightly over each other's corners: the second beside the
/// first, and the third at the first's other corner on the same side, beyond the second, or at another
/// side of the first. The
/// arrangement that fills the area best is tried at each of its corners, then with smaller tucks, and
/// last with the photos a gap apart, which is always usable.
private struct FeaturedCluster {
    /// How far a tuck reaches over the neighbouring photo, as a share of the shorter of the two along
    /// the line joining them: slight, so neither loses much.
    private static let tuckDepth: CGFloat = 0.06
    /// How much of the shorter side across that line a tuck covers: well short of the whole side, so
    /// the overlap sits at a corner instead of running along an edge, yet the photos still pack closely.
    private static let tuckSpan: CGFloat = 0.7
    private static let maxStretch = Collage.largestStretch

    /// Where one photo goes: beside another along an axis, after it (right, or up) or before it, and
    /// shifted toward the high (top, or right) or low corner of the side it tucks at.
    private struct Tuck {
        let photo: Int, to: Int
        let horizontal: Bool, after: Bool, high: Bool
    }

    private let photos: [LayoutPhoto]
    private let border: CGFloat
    /// Each photo at its own shape and the same area, before an arrangement is fitted to the space.
    private let sizes: [CGSize]
    /// Every shape on both axes, each at those of its four corners where only the photos meant to
    /// tuck overlap; that holds at any size, so it is found once, and ranked for each area.
    private let valid: [[[Tuck]]]
    /// How far the frames may stretch wider, and taller: stretching wider crops a photo's height, and
    /// taller its width, so every photo's faces cap both.
    private let wider: CGFloat, taller: CGFloat

    init(_ photos: [LayoutPhoto], border: CGFloat) {
        let sizes = photos.map { CGSize(width: $0.aspectRatio.squareRoot(), height: 1 / $0.aspectRatio.squareRoot()) }
        (self.photos, self.border, self.sizes) = (photos, border, sizes)
        valid = photos.count > 1 ? Self.validFamilies(photos.count, sizes: sizes) : []
        let safe = photos.map(Collage.faceSafeRatios)
        wider = zip(photos, safe).map { $1.upperBound / $0.aspectRatio }.min() ?? 1
        taller = zip(photos, safe).map { $0.aspectRatio / $1.lowerBound }.min() ?? 1
    }

    func arrangements(in area: CGRect, gap: CGFloat, seed: Int) -> [[CGRect]] {
        guard !photos.isEmpty else { return [[]] }
        func fitted(_ tucks: [Tuck], overlap: (CGFloat) -> CGFloat,
                    span: CGFloat = Self.tuckSpan) -> (frames: [CGRect], scale: CGFloat) {
            fit(Self.build(tucks, sizes: sizes, overlap: overlap, span: span), in: area)
        }
        let ranked = families(in: area)
        guard let best = ranked.first else { return [fitted([], overlap: { _ in 0 }).frames] }
        // Each shape's corners, best shape first; the seed picks the corner tried first. Smaller tucks
        // reach half as far and cover half as much of the side.
        let tucked = ranked.flatMap { family -> [[CGRect]] in
            let start = ((seed % family.count) + family.count) % family.count
            let corners = Array(family[start...] + family[..<start])
            return [1, 0.5].flatMap { size in
                corners.map { fitted($0, overlap: { size * Self.tuckDepth * $0 }, span: size * Self.tuckSpan).frames }
            }
        }
        // Apart: a gap in the best arrangement, set a little wide since the gap shrinks with it.
        let scale = fitted(best[0], overlap: { _ in 0 }).scale
        let apart = fitted(best[0], overlap: { _ in -1.2 * gap / scale }).frames
        return tucked + [apart]
    }

    /// The shapes (width over height) the cluster area may take for the featured photos to fill it:
    /// their best arrangement's shape, give or take the stretch allowed.
    func shapes(in area: CGRect) -> ClosedRange<CGFloat> {
        let tucks = families(in: area).first?[0] ?? []
        let group = Self.build(tucks, sizes: sizes, overlap: { Self.tuckDepth * $0 }).reduce(CGRect.null) { $0.union($1) }
        guard !group.isNull, group.height > 0 else { return 0...CGFloat.infinity }
        let shape = group.width / group.height
        return shape / Self.maxStretch...shape * Self.maxStretch
    }

    /// The area of the box round the featured frames in their preferred arrangement, filling the area.
    func filledArea(in area: CGRect) -> CGFloat {
        guard !photos.isEmpty, area.width > 2 * border, area.height > 2 * border else { return 0 }
        let tucks = families(in: area).first?[0] ?? []
        let box = fit(Self.build(tucks, sizes: sizes, overlap: { Self.tuckDepth * $0 }), in: area)
            .frames.reduce(CGRect.null) { $0.union($1) }
        return box.width * box.height
    }

    /// The valid shapes, the one filling the area best first.
    private func families(in area: CGRect) -> [[[Tuck]]] {
        let fills = valid.map { family in
            fit(Self.build(family[0], sizes: sizes, overlap: { Self.tuckDepth * $0 }), in: area)
                .frames.reduce(0) { $0 + $1.width * $1.height }
        }
        return valid.indices.sorted { fills[$0] > fills[$1] || (fills[$0] == fills[$1] && $0 < $1) }.map { valid[$0] }
    }

    /// Every shape on both axes, each at those of its four corners where only the photos meant to tuck
    /// overlap; shapes with no such corner are left out.
    private static func validFamilies(_ count: Int, sizes: [CGSize]) -> [[[Tuck]]] {
        let families: [[[Tuck]]] = [true, false].flatMap { horizontal in
            shapes(count).map { shape in
                [(true, true), (true, false), (false, true), (false, false)].map { after, high in
                    shape(horizontal, after, high)
                }
            }
        }
        func valid(_ tucks: [Tuck]) -> Bool {
            let rects = build(tucks, sizes: sizes, overlap: { tuckDepth * $0 })
            let meant = Set(tucks.map { [min($0.photo, $0.to), max($0.photo, $0.to)] })
            for i in rects.indices { for j in rects.indices where i < j && !meant.contains([i, j]) {
                if rects[i].intersects(rects[j]) { return false }
            } }
            return true
        }
        return families.map { $0.filter(valid) }.filter { !$0.isEmpty }
    }

    /// The shapes for this many photos, each given its axis, side and corner.
    private static func shapes(_ count: Int) -> [(Bool, Bool, Bool) -> [Tuck]] {
        if count == 2 {
            return [{ h, after, high in [Tuck(photo: 1, to: 0, horizontal: h, after: after, high: high)] }]
        }
        return [
            // Both others at the first's two corners on one side.
            { h, after, high in [Tuck(photo: 1, to: 0, horizontal: h, after: after, high: high),
                                 Tuck(photo: 2, to: 0, horizontal: h, after: after, high: !high)] },
            // A zigzag: the third beyond the second, at its other corner.
            { h, after, high in [Tuck(photo: 1, to: 0, horizontal: h, after: after, high: high),
                                 Tuck(photo: 2, to: 1, horizontal: h, after: after, high: !high)] },
            // An L: the second beside the first, the third above or below it.
            { h, after, high in [Tuck(photo: 1, to: 0, horizontal: h, after: after, high: high),
                                 Tuck(photo: 2, to: 0, horizontal: !h, after: !high, high: !after)] },
        ]
    }

    /// The photos' rectangles, the first at the origin and each other tucked beside its neighbour.
    /// `overlap` turns the shorter length along the axis into how far they overlap; negative sets them
    /// apart. `span` is the share of the shorter side across the axis that the two share.
    private static func build(_ tucks: [Tuck], sizes: [CGSize], overlap: (CGFloat) -> CGFloat,
                              span: CGFloat = tuckSpan) -> [CGRect] {
        var rects = sizes.map { CGRect(origin: .zero, size: $0) }
        for tuck in tucks {
            let base = rects[tuck.to], size = sizes[tuck.photo]
            let (baseStart, baseLength) = tuck.horizontal ? (base.minX, base.width) : (base.minY, base.height)
            let (acrossStart, acrossLength) = tuck.horizontal ? (base.minY, base.height) : (base.minX, base.width)
            let (length, across) = tuck.horizontal ? (size.width, size.height) : (size.height, size.width)
            let into = overlap(min(baseLength, length))
            let along = tuck.after ? baseStart + baseLength - into : baseStart - length + into
            let span = span * min(acrossLength, across)
            let side = tuck.high ? acrossStart + acrossLength - span : acrossStart - across + span
            rects[tuck.photo] = tuck.horizontal
                ? CGRect(x: along, y: side, width: length, height: across)
                : CGRect(x: side, y: along, width: across, height: length)
        }
        return rects
    }

    /// The rectangles scaled as one to fill the area (borders added round each), centred, then
    /// stretched along the axis with room left by up to `maxStretch`, as far as every photo's faces
    /// allow. Returns the frames and the uniform scale.
    private func fit(_ rects: [CGRect], in area: CGRect) -> (frames: [CGRect], scale: CGFloat) {
        let group = rects.reduce(CGRect.null) { $0.union($1) }
        let room = area.insetBy(dx: border, dy: border)
        let scale = min(room.width / group.width, room.height / group.height)
        let sx = scale * max(1, min(Self.maxStretch, room.width / (group.width * scale), wider))
        let sy = scale * max(1, min(Self.maxStretch, room.height / (group.height * scale), taller))
        let origin = CGPoint(x: room.midX - group.width * sx / 2, y: room.midY - group.height * sy / 2)
        let frames = rects.map { rect in
            CGRect(x: origin.x + (rect.minX - group.minX) * sx, y: origin.y + (rect.minY - group.minY) * sy,
                   width: rect.width * sx, height: rect.height * sy).insetBy(dx: -border, dy: -border)
        }
        return (frames, scale)
    }
}

/// Places one print from its ring cell: grown and pushed over the nearest featured photo's nearest edge
/// or corner by seeded amounts, alternately deep and shallow around the ring, then kept inside the canvas
/// and off the title card. The caller accepts or refuses each try (it must keep faces clear). The
/// search tries shallower reaches and spots slid along the cluster's edges and round its corners
/// before shrinking the print. Failing that it settles for a spot over a neighbouring print or the
/// cluster, tilted, then straightened as the last resort; nil when nothing is accepted.
private struct Scatter {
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

    init(canvas: CGRect, clearance: CGFloat, titleCard: CGRect, featured: [PhotoPlacement], overlap: CGFloat,
         largestArea: CGFloat, border: CGFloat, floor: CGFloat) {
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
    func place(_ cell: CGRect, deep: Bool, alongX: Bool, tilt: CGFloat, neighbours: [PhotoPlacement], random: inout SeededRandom,
               accept: (_ frame: CGRect, _ rotation: CGFloat) -> PhotoPlacement?) -> PhotoPlacement? {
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
        let along = Self.slideSteps.flatMap { k in alongX ? [CGVector(dx: -k, dy: 0), CGVector(dx: k, dy: 0)]
            : [CGVector(dx: 0, dy: -k), CGVector(dx: 0, dy: k)] }
        let across = along.map { CGVector(dx: $0.dy, dy: $0.dx) }
        let slides = [CGVector(dx: 0, dy: 0)] + along + across
        func slid(_ centre: CGPoint) -> [CGPoint] {
            slides.map { CGPoint(x: centre.x + $0.dx * cell.width, y: centre.y + $0.dy * cell.height) }
        }
        let reaching = Self.reachSteps.map { reachingOver(cell, target, depth: depth * $0, jitter: jitter,
                                                               further: deep ? alongX : nil) }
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
                let centres = targets.count == featured.count ? over
                    : over + slid(CGPoint(x: cell.midX, y: cell.midY)) + tucking(cell, size: size, under: anyPhoto)
                for centre in centres {
                    guard let frame = fit(size, around: centre, rotation: rotation),
                          reachesOver(frame, any: targets), coversLittle(frame),
                          let placement = accept(frame, rotation) else { continue }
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
            let edges: [(Bool, CGFloat)] = facingSide ? [(true, sx), (false, sy), (false, -sy)] : [(false, sy), (true, sx), (true, -sx)]
            return edges.flatMap { horizontal, direction -> [CGPoint] in
                if horizontal {
                    let x = frame.midX + direction * (frame.width + size.width * (1 - 2 * Self.tuckShare)) / 2
                    let ends = (frame.height + size.height) / 2 - Self.tuckShare * size.height
                    return [min(max(centre.y, frame.midY - ends), frame.midY + ends), frame.midY - ends, frame.midY + ends]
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
            hypot(Self.distance(cell.minX, cell.maxX, r.minX, r.maxX), Self.distance(cell.minY, cell.maxY, r.minY, r.maxY))
        }
        return outlines.min { gap($0) < gap($1) } ?? cell
    }

    /// The centre that moves the cell over the featured photo nearest it, `cluster`: on each axis, far
    /// enough that the cell reaches `depth` of its size into the photo's span. A cell beside an edge
    /// reaches over that edge; one beyond a corner, over the corner. A deep print reaches across its
    /// band by `depth` of its mean side, from wherever its cell lies, even over the photo already in a
    /// band thinner than it, so it still reaches deeper than its shallow neighbours, whatever their
    /// sizes; `further` says whether that band runs left to right, and is nil for a shallow print.
    private func reachingOver(_ cell: CGRect, _ cluster: CGRect, depth: CGFloat, jitter: CGVector,
                              further alongX: Bool?) -> CGPoint {
        func shift(_ low: CGFloat, _ high: CGFloat, _ start: CGFloat, _ end: CGFloat, _ size: CGFloat,
                   across: Bool) -> CGFloat {
            let mean = (cell.width + cell.height) / 2
            if low + high < start + end {
                return across ? max(0, start - high) + depth * mean : max(0, start + depth * size - high)
            }
            return across ? min(0, end - low) - depth * mean : min(0, end - depth * size - low)
        }
        return CGPoint(x: cell.midX + jitter.dx * cell.width
                           + shift(cell.minX, cell.maxX, cluster.minX, cluster.maxX, cell.width, across: alongX == false),
                       y: cell.midY + jitter.dy * cell.height
                           + shift(cell.minY, cell.maxY, cluster.minY, cluster.maxY, cell.height, across: alongX == true))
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

/// The canvas sides, clockwise from the top (Core Graphics coordinates: top is high y).
private enum Side: Int, CaseIterable {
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
private struct Ring {
    /// The area inside the ring, which the cells keep out of.
    let cluster: CGRect
    /// The part of the cluster area the featured photos fill: all of it, or less, centred, where all
    /// of it would take them past their target area.
    let room: CGRect
    let titleCard: CGRect
    let cells: [CGRect]
    /// For each cell, whether its band runs along the top or bottom rather than up a side.
    let inHorizontalBand: [Bool]
    /// Whether the first print reaches deep, and so every other one from it; otherwise from the second.
    let deepFirst: Bool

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

    /// `clusterShapes` gives, for a cluster area, the shapes (width over height) the featured photos
    /// fill; the bands deepen to bring the area to one of them. `featuredArea` gives the area of the box
    /// round the featured frames filling a cluster area: the bands thin, no further than a print cell at
    /// `printFloor` allows, until it reaches `clusterArea`, and the featured photos fill less of the
    /// cluster area where all of it would take them past that. Wraps that leave the featured photos
    /// less than `leastClusterArea` even at their thinnest are not used; when every wrap does, only
    /// the roomiest are.
    init(prints: Int, in bounds: CGRect, gap: CGFloat, corner: TitleCorner, seed: Int, random: inout SeededRandom,
         clusterArea target: CGFloat, leastClusterArea least: CGFloat, printFloor: CGFloat,
         clusterShapes: (CGRect) -> ClosedRange<CGFloat>, featuredArea: (CGRect) -> CGFloat) {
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
            -> (area: CGRect, depth: [Side: CGFloat], inset: [Side: CGFloat]) {
            // No band thins below a print cell at the floor, and the card's keeps room for the card.
            let floor = Dictionary(uniqueKeysWithValues: sides.map { side in
                (side, max(card(sides).floor[side] ?? 0, prints > 0 ? printFloor / Self.cellSizes.lowerBound : 0))
            })
            var depth = [Side: CGFloat]()
            for side in sides { depth[side] = max(thickness, floor[side] ?? 0) }
            var inset = [Side: CGFloat]()
            for side in Side.allCases where depth[side] == nil { inset[side] = (thickness + gap) * insetShare(side) }
            let area = Self.cluster(in: bounds, depth: depth, inset: inset, gap: gap)
            (depth, inset) = Self.fitting(area, to: clusterShapes(area), depth: depth, floor: floor, inset: inset,
                                          thickness: thickness)
            return (Self.cluster(in: bounds, depth: depth, inset: inset, gap: gap), depth, inset)
        }
        // Shares of the bounds, rounded, so a draft and the full-size collage, whose areas differ by
        // rounding error, rank and keep the wraps the same.
        func share(_ area: CGFloat) -> CGFloat { (100 * area / (bounds.width * bounds.height)).rounded() / 100 }
        let sides: Set<Side>
        (sides, deepFirst) = Self.sides(prints: prints, corner: corners, landscape: bounds.width >= bounds.height,
                                        seed: seed, least: share(least)) { option in
            // The most room this wrap leaves the featured photos: at its thinnest, the cluster against
            // the unwrapped sides.
            let natural = card(option).natural
            return share(featuredArea(layout(option, thickness: thinnest(natural), insetShare: { _ in 0 }).area))
        }
        let (natural, cardSide, cardSize, _) = card(sides)
        let nudge = CGVector(dx: random.unit(), dy: random.unit())
        let insets = Dictionary(uniqueKeysWithValues: Side.allCases.map { ($0, random.unit()) })
        func seeded(_ side: Side) -> CGFloat {
            Self.unwrappedInset.lowerBound + (Self.unwrappedInset.upperBound - Self.unwrappedInset.lowerBound) * insets[side]!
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
        let bands = Self.bands(depth, in: bounds, gap: gap)
        titleCard = Self.titleCard(cardSize, in: bands[cardSide]!, side: cardSide, corner: corners, gap: gap, nudge: nudge)
        cluster = area
        func shrunk(_ k: CGFloat) -> CGRect {
            area.insetBy(dx: area.width * (1 - k) / 2, dy: area.height * (1 - k) / 2)
        }
        room = shrunk(Self.largest(in: 0...1) { featuredArea(shrunk($0)) <= target })
        (cells, inHorizontalBand) = Self.cells(prints, in: bands, corner: corners, card: titleCard, cardSide: cardSide,
                           thickness: thickness, natural: natural, deepFirst: deepFirst, gap: gap, random: &random)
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
    private static func fitting(_ area: CGRect, to shapes: ClosedRange<CGFloat>, depth: [Side: CGFloat],
                                floor: [Side: CGFloat], inset: [Side: CGFloat], thickness: CGFloat)
        -> (depth: [Side: CGFloat], inset: [Side: CGFloat]) {
        guard area.width > 0, area.height > 0 else { return (depth, inset) }
        let shape = area.width / area.height
        guard !shapes.contains(shape) else { return (depth, inset) }
        let tooTall = shape < shapes.lowerBound
        let target = tooTall ? shapes.lowerBound : shapes.upperBound
        // The bands across the short dimension, and those across the long one.
        let (pinching, spare): ([Side], [Side]) = tooTall ? ([.left, .right], [.top, .bottom]) : ([.top, .bottom], [.left, .right])
        var (depth, inset) = (depth, inset)
        var (short, long) = tooTall ? (area.width, area.height) : (area.height, area.width)
        let scale = tooTall ? target : 1 / target
        let thin = pinching.filter { depth[$0] != nil }
        let need = long * scale - short
        for side in thin {
            let cut = max(0, min(need / CGFloat(thin.count), depth[side]! - max(floor[side] ?? 0, thinnestBand * thickness)))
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
    /// which prints reach deep, so seeds a round apart differ too: `deepFirst` says the first print
    /// reaches deep. No prints get a single band, for the card.
    private static func sides(prints: Int, corner: (horizontal: Side, vertical: Side, outgoing: Side),
                              landscape: Bool, seed: Int, least: CGFloat,
                              room: (Set<Side>) -> CGFloat) -> (sides: Set<Side>, deepFirst: Bool) {
        let (h, v) = (corner.horizontal, corner.vertical)
        if prints == 0 { return ([landscape ? v : h], true) }
        let two: [Set<Side>] = [[h, v], [h, v.opposite], [v, h.opposite]]
        let three: [Set<Side>] = [[h, v, v.opposite], [h, v, h.opposite], [h, h.opposite, v.opposite],
                                  [v, v.opposite, h.opposite]]
        let listed: [Set<Side>] = prints >= threeSidesFrom ? three
            : prints >= 4 ? [two[0], three[0], two[1], three[1], two[2], three[2], three[3]]
            : two
        let ranked = listed.enumerated().map { ($0, room($1), $1) }.sorted { ($0.1, -$0.0) > ($1.1, -$1.0) }
        let enough = min(least, ranked[0].1)
        let options = ranked.filter { $0.1 >= enough }.map(\.2)
        let pick = ((seed - 1) % options.count + options.count) % options.count
        let round = (seed - 1 - pick) / options.count
        return (options[pick], round.isMultiple(of: 2))
    }

    /// The ring's thickness, as a share of the canvas's short edge: at least enough for a readable print
    /// in a crowded ring, and at most enough to leave the featured photos most of the page.
    private static let thinnestRing: CGFloat = 0.14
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
    private static func titleCard(_ card: CGSize, in band: CGRect, side: Side,
                                  corner: (horizontal: Side, vertical: Side, outgoing: Side),
                                  gap: CGFloat, nudge: CGVector) -> CGRect {
        let along = nudge.dx * gap * 0.5
        let slack = side.isHorizontal ? min(band.height - card.height, gap) : min(band.width - card.width, gap)
        let (alongX, alongY) = side.isHorizontal ? (along, slack * nudge.dy) : (slack * nudge.dy, along)
        func hug(_ low: CGFloat, _ high: CGFloat, _ size: CGFloat, atLow: Bool, by inset: CGFloat) -> CGFloat {
            atLow ? low + inset : high - size - inset
        }
        return CGRect(x: hug(band.minX, band.maxX, card.width, atLow: corner.vertical.isLow, by: alongX),
                      y: hug(band.minY, band.maxY, card.height, atLow: corner.horizontal.isLow, by: alongY),
                      width: card.width, height: card.height)
    }

    /// The cluster takes the rest: a gap in from each band, and `inset` in from each unwrapped side.
    private static func cluster(in bounds: CGRect, depth: [Side: CGFloat], inset: [Side: CGFloat],
                                gap: CGFloat) -> CGRect {
        var area = bounds
        for side in Side.allCases {
            let inset = depth[side].map { $0 + gap } ?? inset[side]!
            switch side {
            case .top: area.size.height -= inset
            case .bottom: area.origin.y += inset; area.size.height -= inset
            case .left: area.origin.x += inset; area.size.width -= inset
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
    private static func cells(_ prints: Int, in bands: [Side: CGRect],
                              corner: (horizontal: Side, vertical: Side, outgoing: Side),
                              card: CGRect, cardSide: Side, thickness: CGFloat, natural: CGFloat, deepFirst: Bool,
                              gap: CGFloat,
                              random: inout SeededRandom) -> (cells: [CGRect], horizontal: [Bool]) {
        let order = (0..<4).map { Side(rawValue: (corner.outgoing.rawValue + $0) % 4)! }.filter { bands[$0] != nil }
        let free = order.map { side -> (low: CGFloat, high: CGFloat) in
            let band = bands[side]!
            var (low, high) = side.isHorizontal ? (band.minX, band.maxX) : (band.minY, band.maxY)
            if side == cardSide {
                // The card sits at the band's low end (left, or bottom) or its high end.
                let cardAtLow = (side.isHorizontal ? corner.vertical : corner.horizontal).isLow
                if cardAtLow { low = (side.isHorizontal ? card.maxX : card.maxY) + gap }
                else { high = (side.isHorizontal ? card.minX : card.minY) - gap }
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
                cells.append(side.isHorizontal
                    ? CGRect(x: middle - length / 2, y: (side == .top) == inner ? band.minY : band.maxY - depth,
                             width: length, height: depth)
                    : CGRect(x: (side == .right) == inner ? band.minX : band.maxX - depth, y: middle - length / 2,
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

extension Array where Element == [CGPoint] {
    /// The points in order of their place in each list: every list's first, then every list's second.
    fileprivate func transposed() -> [CGPoint] {
        (0..<(map(\.count).max() ?? 0)).flatMap { i in compactMap { i < $0.count ? $0[i] : nil } }
    }
}

extension CGRect {
    /// This frame, shrunk about its centre only as far as needed so that turned by `angle` it lies
    /// inside the original grown by `slack` on every side. The photo inside the border shrinks and the
    /// border keeps its width, so the photo keeps its shape.
    fileprivate func shrunk(toHoldTilt angle: CGFloat, slack: CGFloat, border: CGFloat) -> CGRect {
        let (c, s) = (abs(cos(angle)), abs(sin(angle)))
        let image = insetBy(dx: border, dy: border)
        let k = Swift.min(1, (width + 2 * slack - 2 * border * (c + s)) / (image.width * c + image.height * s),
                          (height + 2 * slack - 2 * border * (c + s)) / (image.width * s + image.height * c))
        return image.insetBy(dx: image.width * (1 - k) / 2, dy: image.height * (1 - k) / 2)
            .insetBy(dx: -border, dy: -border)
    }

    /// This frame, grown about its centre only as far as needed for its shorter side to be at least
    /// `side`. The photo inside the border grows and the border keeps its width, so the photo keeps
    /// its shape.
    fileprivate func grown(toShortSide side: CGFloat, border: CGFloat) -> CGRect {
        let short = Swift.min(width, height)
        guard short < side, short > 2 * border else { return self }
        let k = (side - 2 * border) / (short - 2 * border)
        let image = insetBy(dx: border, dy: border)
        return image.insetBy(dx: -image.width * (k - 1) / 2, dy: -image.height * (k - 1) / 2)
            .insetBy(dx: -border, dy: -border)
    }

    /// This frame scaled about its centre by `k`. The photo inside the border scales and the border
    /// keeps its width, so the photo keeps its shape.
    fileprivate func scaled(by k: CGFloat, border: CGFloat) -> CGRect {
        let image = insetBy(dx: border, dy: border)
        return image.insetBy(dx: image.width * (1 - k) / 2, dy: image.height * (1 - k) / 2)
            .insetBy(dx: -border, dy: -border)
    }

    /// This rectangle, shrunk about its centre to at most `area`.
    fileprivate func shrunk(toArea area: CGFloat) -> CGRect {
        let current = width * height
        guard current > area, current > 0 else { return self }
        let k = (area / current).squareRoot()
        return insetBy(dx: width * (1 - k) / 2, dy: height * (1 - k) / 2)
    }

    /// This frame reshaped about its centre, keeping the area inside its border, so that area's
    /// shape (width over height) lies in `ratios`; then shrunk and moved as needed to lie within `limit`.
    fileprivate func reshaped(toImageRatioIn ratios: ClosedRange<CGFloat>, border: CGFloat,
                              within limit: CGRect) -> CGRect {
        let image = insetBy(dx: border, dy: border)
        let ratio = image.width / image.height
        let target = Swift.min(Swift.max(ratio, ratios.lowerBound), ratios.upperBound)
        guard target != ratio else { return self }
        let area = image.width * image.height
        var size = CGSize(width: (area * target).squareRoot(), height: (area / target).squareRoot())
        let k = Swift.min(1, (limit.width - 2 * border) / size.width, (limit.height - 2 * border) / size.height)
        size = CGSize(width: size.width * k + 2 * border, height: size.height * k + 2 * border)
        let x = Swift.min(Swift.max(midX - size.width / 2, limit.minX), limit.maxX - size.width)
        let y = Swift.min(Swift.max(midY - size.height / 2, limit.minY), limit.maxY - size.height)
        return CGRect(x: x, y: y, width: size.width, height: size.height)
    }
}

extension CGRect {
    /// This rectangle moved the short way out of `area`, so a reshaped cell keeps to its band and its
    /// print's reach into the cluster stays its own; then kept within `limit`.
    fileprivate func moved(outOf area: CGRect, within limit: CGRect) -> CGRect {
        guard intersects(area) else { return self }
        let dx = midX < area.midX ? area.minX - maxX : area.maxX - minX
        let dy = midY < area.midY ? area.minY - maxY : area.maxY - minY
        let moved = abs(dx) < abs(dy) ? offsetBy(dx: dx, dy: 0) : offsetBy(dx: 0, dy: dy)
        return moved.offsetBy(dx: Swift.max(limit.minX - moved.minX, Swift.min(0, limit.maxX - moved.maxX)),
                              dy: Swift.max(limit.minY - moved.minY, Swift.min(0, limit.maxY - moved.maxY)))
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
