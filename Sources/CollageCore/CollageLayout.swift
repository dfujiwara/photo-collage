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

    public init(
        aspectRatio: CGFloat, featured: Bool, faces: [CGRect] = [], animals: [CGRect] = [],
        subject: CGRect? = nil
    ) {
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
    /// where the cluster sits, which corners the featured photos tuck at, which prints reach deep) and
    /// its candidates (`layoutCandidates`); the layout is the best-scoring candidate (`score`, which
    /// counts a print left alone or a strip of prints against it), the first of those scoring equally. The same photos and seed always give the same placements.
    public static func layout(
        _ photos: [LayoutPhoto], canvas: CGSize, titleCorner: TitleCorner,
        seed: Int = defaultSeed
    ) -> CollageLayout {
        var best: (layout: CollageLayout, value: Double)?
        for candidate in layoutCandidates(photos, canvas: canvas, titleCorner: titleCorner, seed: seed) {
            let value = score(candidate, canvas: canvas).value
            if best.map({ value > $0.value }) ?? true { best = (candidate, value) }
        }
        return best!.layout
    }

    /// The `Tuning.candidates` layouts a seed chooses among. They share the seed's structure and differ
    /// in everything its sub-seeds draw: how the featured photos tilt, where the title card is nudged,
    /// how the ring is spaced, and each print's tilt, reach, size and offset. The first candidate's
    /// sub-seed is the seed itself.
    public static func layoutCandidates(
        _ photos: [LayoutPhoto], canvas: CGSize, titleCorner: TitleCorner,
        seed: Int = defaultSeed
    ) -> [CollageLayout] {
        let featured = featuredIndices(photos)
        let small = photos.indices.filter { !featured.contains($0) }
        // The margin and gaps scale with the canvas: 28 units on a 1600-unit short edge.
        let unit = min(canvas.width, canvas.height) / 1600
        let gap = unit * 28
        let bounds = CGRect(origin: .zero, size: canvas).insetBy(dx: gap, dy: gap)
        // The structure, the same for every candidate, is worked out once.
        let featuredCluster = FeaturedCluster(featured.map { photos[$0] }, border: unit * 12)
        let canvasArea = canvas.width * canvas.height
        let share = Tuning.clusterShare(photoCount: photos.count)
        let structure = Ring.structure(
            prints: small.count, in: bounds, gap: gap, corner: titleCorner, seed: seed,
            cluster: Ring.Cluster(
                area: share.lowerBound * canvasArea...share.upperBound * canvasArea,
                printFloor: Tuning.printFloor * min(canvas.width, canvas.height),
                shapes: { featuredCluster.shapes(in: $0) },
                filledArea: { featuredCluster.filledArea(in: $0) }))
        var subSeeds = SeededRandom(seed: seed)
        return (0..<Tuning.candidates).map { k in
            let stream = k == 0 ? seed : Int(truncatingIfNeeded: subSeeds.next())
            return arrange(
                photos, canvas: canvas, featured: featured, cluster: featuredCluster, structure: structure,
                stream: stream)
        }
    }

    /// One candidate: the seed's structure, every seeded amount drawn from `stream`.
    private static func arrange(
        _ photos: [LayoutPhoto], canvas: CGSize, featured: [Int], cluster featuredCluster: FeaturedCluster,
        structure: Ring.Structure, stream: Int
    ) -> CollageLayout {
        let small = photos.indices.filter { !featured.contains($0) }
        let unit = min(canvas.width, canvas.height) / 1600
        let gap = unit * 28
        let bounds = CGRect(origin: .zero, size: canvas).insetBy(dx: gap, dy: gap)
        var random = SeededRandom(seed: stream)
        let (printBorder, featuredBorder) = (unit * 22, unit * 12)
        let floor = Tuning.printFloor * min(canvas.width, canvas.height)
        let ring = Ring(structure, random: &random)

        func placement(_ index: Int, frame: CGRect, rotation: CGFloat) -> PhotoPlacement {
            let edge = featured.contains(index) ? featuredBorder : printBorder
            let photo = photos[index]
            return PhotoPlacement(
                frame: frame, rotation: rotation,
                crop: fillCrop(
                    aspectRatio: photo.aspectRatio,
                    frame: frame.insetBy(dx: edge, dy: edge).size,
                    subject: photo.subject, protected: photo.protected),
                zIndex: 0, border: edge)
        }

        // The featured cluster: the first arrangement in which no featured photo covers a face of
        // one drawn before it. Each photo tilts within half a gap of its frame, so it stays on the
        // canvas and off the title card.
        let tilts = featured.map { _ in featuredTilt(random: &random) }
        var placements = photos.indices.map { placement($0, frame: .zero, rotation: 0) }
        let arrangements = featuredCluster.arrangements(
            in: ring.room, gap: gap, firstCorner: ring.tuckCorner, open: ring.open)
        for centred in arrangements {
            // The arrangement moved from the middle of its room to the seed's spot in the cluster area.
            let box = centred.reduce(CGRect.null) { $0.union($1) }
            let free = CGRect(
                x: ring.cluster.minX, y: ring.cluster.minY,
                width: max(0, ring.cluster.width - box.width), height: max(0, ring.cluster.height - box.height))
            let shift =
                box.isNull
                ? .zero
                : CGVector(
                    dx: free.minX + free.width * ring.spot.dx - box.minX,
                    dy: free.minY + free.height * ring.spot.dy - box.minY)
            let arrangement = centred.map { $0.offsetBy(dx: shift.dx, dy: shift.dy) }
            let cluster = zip(featured, zip(arrangement, tilts)).map { index, frameAndTilt in
                placement(
                    index,
                    frame: frameAndTilt.0.shrunk(
                        toHoldTilt: frameAndTilt.1, slack: gap / 2,
                        border: featuredBorder),
                    rotation: frameAndTilt.1)
            }
            let clear = cluster.indices.allSatisfy { later in
                let outline = Self.outline(of: cluster[later])
                return (0..<later).allSatisfy { earlier in
                    !protectedBoxes(photos[featured[earlier]].protected, in: cluster[earlier]).contains(
                        where: outline.intersects)
                }
            }
            for (index, featuredPlacement) in zip(featured, cluster) { placements[index] = featuredPlacement }
            if clear { break }
        }
        let anchors = featured.map { placements[$0] }
        let smallestFeatured = anchors.map { $0.frame.width * $0.frame.height }.min() ?? 0
        // Each print's own cell, kept under the featured frames' size, shaped close to its photo so
        // its crop holds the photo's faces whole, and no smaller than the floor.
        let cells = zip(small, ring.cells).map { index, cell in
            cell.shrunk(toArea: cellShare * smallestFeatured)
                .reshaped(toImageRatioIn: printShapes(photos[index]), border: printBorder, within: bounds)
                .grown(toShortSide: floor, border: printBorder)
                .moved(outOf: ring.cluster, within: bounds)
        }

        // Protected boxes already on the canvas, which no print placed after them may cover.
        var covered = featured.flatMap { protectedBoxes(photos[$0].protected, in: placements[$0]) }
        // What shows of each photo already on the canvas, which no print placed after it may bury.
        let card = TurnedFrame(ring.titleCard, rotation: 0)
        func underCard(_ placement: PhotoPlacement) -> Showing {
            var shown = Showing(placement)
            shown.cover(card)
            return shown
        }
        var showing = featured.map { underCard(placements[$0]) }
        for (later, index) in featured.enumerated() {
            for earlier in 0..<later { showing[earlier].cover(TurnedFrame(placements[index])) }
        }
        let scatter = Scatter(
            canvas: CGRect(origin: .zero, size: canvas), clearance: gap / 2, titleCard: ring.titleCard,
            featured: anchors, overlap: overlap(forPrints: small.count),
            largestArea: largestPrintShare * smallestFeatured, border: printBorder, floor: floor)
        var prints: [PhotoPlacement] = []
        for (position, (index, cell)) in zip(small, cells).enumerated() {
            let tilt = printTilt(at: position, random: &random)
            // A later print may fall back to its own cell, tilted a quarter gap past it, so no face
            // may be placed there.
            let laterCells = cells[(position + 1)...].map { $0.insetBy(dx: -gap / 4, dy: -gap / 4) }
            // Whether a frame keeps every protected box already down uncovered and buries no photo.
            func clear(_ frame: CGRect, rotation: CGFloat) -> Bool {
                let turned = TurnedFrame(frame, rotation: rotation)
                let outline = turned.outline
                return !covered.contains(where: outline.intersects) && !showing.contains { $0.buried(by: turned) }
            }
            placements[index] =
                scatter.place(
                    cell, deep: position.isMultiple(of: 2) == ring.deepFirst,
                    alongX: ring.inHorizontalBand[position],
                    tilt: tilt, neighbours: prints,
                    random: &random
                ) { frame, rotation in
                    // The checks that need only the frame first: they refuse most spots.
                    guard clear(frame, rotation: rotation) else { return nil }
                    let candidate = placement(index, frame: frame, rotation: rotation)
                    let boxes = protectedBoxes(photos[index].protected, in: candidate)
                    return boxes.contains(where: { box in laterCells.contains(where: box.intersects) })
                        ? nil : candidate
                }
                ?? {
                    // Its own cell, tilted inside it and grown to the floor; smaller only where a print at
                    // the floor, in a band thinner than it, would cover a face or an animal or bury a photo,
                    // and then shrunk only as far as it must be.
                    let inCell = cell.shrunk(toHoldTilt: tilt, slack: gap / 4, border: printBorder)
                    let frames =
                        [inCell.grown(toShortSide: floor, border: printBorder)]
                        + (0..<fallbackShrinks).map {
                            inCell.scaled(by: pow(fallbackShrink, CGFloat($0)), border: printBorder)
                        }
                    let tries = frames.map { placement(index, frame: $0, rotation: tilt) }
                    return tries.first { clear($0.frame, rotation: $0.rotation) } ?? tries.last!
                }()
            covered += protectedBoxes(photos[index].protected, in: placements[index])
            let turned = TurnedFrame(placements[index])
            for below in showing.indices { showing[below].cover(turned) }
            showing.append(underCard(placements[index]))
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
        let minTilt = 3 * degree
        let maxTilt = 8 * degree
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

    /// The canvas boxes around a placement's protected boxes, faces and animals (unit coordinates of
    /// the upright photo), turned with it. Each is the whole box, even where the crop leaves part of it
    /// out, so a face crossing the crop's edge never counts as clear.
    static func protectedBoxes(_ boxes: [CGRect], in placement: PhotoPlacement) -> [CGRect] {
        let crop = placement.crop
        let image = placement.imageFrame
        let turned = TurnedFrame(placement)
        return boxes.map { face in
            turned.outline(
                of: [
                    CGPoint(x: face.minX, y: face.minY), CGPoint(x: face.maxX, y: face.maxY),
                    CGPoint(x: face.minX, y: face.maxY), CGPoint(x: face.maxX, y: face.minY),
                ].map { point in
                    CGPoint(
                        x: image.minX + (point.x - crop.minX) / crop.width * image.width,
                        y: image.minY + (point.y - crop.minY) / crop.height * image.height)
                })
        }
    }

    /// The axis-aligned box around a placement's turned frame.
    static func outline(of placement: PhotoPlacement) -> CGRect { TurnedFrame(placement).outline }

    /// How much each print grows past its cell, as a fraction of the cell: the more prints share the
    /// ring, the smaller their cells and the more they overlap each other.
    private static func overlap(forPrints count: Int) -> CGFloat {
        let crowding = CGFloat(min(max(count - 4, 0), 13)) / 13
        return 0.14 + 0.12 * crowding
    }

    /// The part of a photo, in unit coordinates, that fills a frame of the given size without
    /// letterboxing: centred on the subject box as far as the photo's edges allow, or on the photo's
    /// centre when there is no subject, then moved as little as needed to hold every protected box (a
    /// face or an animal) whole. When they don't fit the frame's shape, the crop is centred on them.
    public static func fillCrop(
        aspectRatio: CGFloat, frame: CGSize, subject: CGRect? = nil,
        protected: [CGRect] = []
    ) -> CGRect {
        let frameRatio = frame.width / frame.height
        let centre = subject.map { CGPoint(x: $0.midX, y: $0.midY) } ?? CGPoint(x: 0.5, y: 0.5)
        let keep = union(protected)
        func start(_ length: CGFloat, around middle: CGFloat, keeping low: CGFloat, _ high: CGFloat) -> CGFloat {
            var start = middle - length / 2
            if !keep.isNull {
                start = high - low <= length ? min(max(start, high - length), low) : (low + high - length) / 2
            }
            return min(max(start, 0), 1 - length)
        }
        if aspectRatio > frameRatio {
            let width = frameRatio / aspectRatio
            return CGRect(
                x: start(width, around: centre.x, keeping: keep.minX, keep.maxX), y: 0, width: width, height: 1)
        }
        let height = aspectRatio / frameRatio
        return CGRect(x: 0, y: start(height, around: centre.y, keeping: keep.minY, keep.maxY), width: 1, height: height)
    }

    /// The shapes a print's frame may take (width over height, inside the border): close to its photo's,
    /// and holding every face whole.
    private static func printShapes(_ photo: LayoutPhoto) -> ClosedRange<CGFloat> {
        let safe = protectedSafeRatios(photo)
        return max(
            safe.lowerBound, photo.aspectRatio / largestStretch)...min(
                safe.upperBound, photo.aspectRatio * largestStretch)
    }

    /// The frame shapes (width over height, inside the border) whose fill-crop holds every protected
    /// box of the photo whole: the photo's own shape always does.
    static func protectedSafeRatios(_ photo: LayoutPhoto) -> ClosedRange<CGFloat> {
        let keep = union(photo.protected).intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        guard !keep.isNull, keep.width > 0, keep.height > 0 else { return 0...CGFloat.infinity }
        return photo.aspectRatio * keep.width...photo.aspectRatio / keep.height
    }

    private static func union(_ boxes: [CGRect]) -> CGRect { boxes.reduce(CGRect.null) { $0.union($1) } }
}
