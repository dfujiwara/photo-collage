import CollageCore
import CoreGraphics
import Testing

private let canvases: [CGSize] = [
    CGSize(width: 3600, height: 2400), CGSize(width: 2400, height: 3600),
    CGSize(width: 2400, height: 2400),
]

/// `count` photos of mixed shapes, the first `featured` of them featured.
private func photos(_ count: Int, featured: Int = 1) -> [LayoutPhoto] {
    let shapes: [CGFloat] = [1.5, 0.75, 1, 4.0 / 3, 0.5625]
    return (0..<count).map { LayoutPhoto(aspectRatio: shapes[$0 % shapes.count], featured: $0 < featured) }
}

private func area(_ r: CGRect) -> CGFloat { r.width * r.height }

private func close(_ a: CGRect, _ b: CGRect) -> Bool {
    abs(a.minX - b.minX) < 1e-9 && abs(a.minY - b.minY) < 1e-9 && abs(a.width - b.width) < 1e-9
        && abs(a.height - b.height) < 1e-9
}

/// The axis-aligned box around a frame turned about its centre: the four turned corners' extent.
private func outline(_ placement: PhotoPlacement) -> CGRect {
    let f = placement.frame
    let (c, s) = (cos(placement.rotation), sin(placement.rotation))
    let corners = [(f.minX, f.minY), (f.maxX, f.minY), (f.minX, f.maxY), (f.maxX, f.maxY)].map { x, y in
        CGPoint(x: f.midX + (x - f.midX) * c - (y - f.midY) * s, y: f.midY + (x - f.midX) * s + (y - f.midY) * c)
    }
    let xs = corners.map(\.x)
    let ys = corners.map(\.y)
    return CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
}

private let seeds = [1, 2, 3, 42, 9_001]

/// A title corner and seed for one test case, picked from the case's own numbers so that the cases
/// between them use every corner and seed without trying every combination.
private func samples(_ key: Int...) -> [(corner: TitleCorner, seed: Int)] {
    let k = key.reduce(7) { $0 &* 31 &+ $1 }
    let corners = TitleCorner.allCases
    return [(corners[k % corners.count], seeds[(k / 4) % seeds.count])]
}

/// One featured count (1-3) for a test case, from its photo count and canvas and a key of the test's
/// own, so that the cases between them try every featured count on every canvas without trying every
/// combination.
private func featuredCount(_ count: Int, _ canvas: CGSize, _ key: Int = 0) -> Int {
    1 + (count + Int(canvas.width) / 600 + Int(canvas.height) / 1200 + key) % min(3, count)
}

/// The canvas side nearest a frame's centre, clockwise from the top: 0 top, 1 right, 2 bottom, 3 left.
/// Distances are shares of the canvas across that side, so a print near a corner of a tall page counts
/// toward the band it sits in.
private func nearestSide(_ frame: CGRect, on canvas: CGSize) -> Int {
    let distances = [
        (canvas.height - frame.midY) / canvas.height, (canvas.width - frame.midX) / canvas.width,
        frame.midY / canvas.height, frame.midX / canvas.width,
    ]
    return distances.indices.min { distances[$0] < distances[$1] }!
}

/// The union of a photo's face boxes, which its crop must hold whole.
private func faceUnion(_ faces: [CGRect]) -> CGRect { faces.reduce(CGRect.null) { $0.union($1) } }

extension TitleCorner {
    fileprivate var isTopCorner: Bool { self == .topLeft || self == .topRight }
    fileprivate var isLeftCorner: Bool { self == .topLeft || self == .bottomLeft }
}

/// `count` photos with faces spread over them: at the centre, an edge or a corner, depending on the
/// photo. The first `featured` are featured.
private func photosWithFaces(_ count: Int, featured: Int) -> [LayoutPhoto] {
    let spots: [[CGRect]] = [
        [CGRect(x: 0.4, y: 0.4, width: 0.2, height: 0.25)],
        [CGRect(x: 0.02, y: 0.7, width: 0.15, height: 0.2), CGRect(x: 0.8, y: 0.05, width: 0.15, height: 0.2)],
        [CGRect(x: 0.75, y: 0.75, width: 0.2, height: 0.2)],
        [],
        [CGRect(x: 0.1, y: 0.1, width: 0.3, height: 0.3), CGRect(x: 0.55, y: 0.6, width: 0.3, height: 0.3)],
        [CGRect(x: 0.45, y: 0.85, width: 0.1, height: 0.12)],
    ]
    return photos(count, featured: featured).enumerated().map { index, photo in
        var photo = photo
        photo.faces = spots[index % spots.count]
        return photo
    }
}

/// `count` photos with faces spread over them as `photosWithFaces` has, and a cat or dog on each too,
/// at another photo's face spots, so animals and faces share some photos and not others.
private func photosWithAnimals(_ count: Int, featured: Int) -> [LayoutPhoto] {
    let faces = photosWithFaces(count + 2, featured: featured).map(\.faces)
    return photosWithFaces(count, featured: featured).enumerated().map { index, photo in
        var photo = photo
        photo.animals = faces[index + 2]
        return photo
    }
}

/// The same photos with every animal box given as a face box instead.
private func animalsAsFaces(_ photos: [LayoutPhoto]) -> [LayoutPhoto] {
    photos.map { photo in
        var photo = photo
        photo.faces += photo.animals
        photo.animals = []
        return photo
    }
}

/// Where a point of the upright photo (unit coordinates) shows on the canvas, or nil when the crop
/// leaves it out.
private func shown(_ point: CGPoint, in placement: PhotoPlacement) -> CGPoint? {
    let crop = placement.crop
    let image = placement.imageFrame
    let frame = placement.frame
    guard crop.contains(point) else { return nil }
    let x = image.minX + (point.x - crop.minX) / crop.width * image.width - frame.midX
    let y = image.minY + (point.y - crop.minY) / crop.height * image.height - frame.midY
    let (c, s) = (cos(placement.rotation), sin(placement.rotation))
    return CGPoint(x: frame.midX + x * c - y * s, y: frame.midY + x * s + y * c)
}

/// Whether a canvas point lies inside a placement's rotated frame.
private func inside(_ point: CGPoint, _ placement: PhotoPlacement) -> Bool {
    let (c, s) = (cos(placement.rotation), sin(placement.rotation))
    let (dx, dy) = (point.x - placement.frame.midX, point.y - placement.frame.midY)
    return abs(dx * c + dy * s) <= placement.frame.width / 2 && abs(-dx * s + dy * c) <= placement.frame.height / 2
}

/// `count` photos as `photos` gives them, but with the featured ones turned to the canvas's
/// orientation (a square counts as upright), so the canvas has room for the cluster's target share.
private func photosFacing(_ canvas: CGSize, _ count: Int, featured: Int) -> [LayoutPhoto] {
    photos(count, featured: featured).map { photo in
        var photo = photo
        if photo.featured, (photo.aspectRatio > 1) != (canvas.width > canvas.height), photo.aspectRatio != 1 {
            photo.aspectRatio = 1 / photo.aspectRatio
        }
        return photo
    }
}

/// The share of a placement's frame left showing by the photos drawn above it and the title card:
/// the share of a fine lattice of points over its turned frame that nothing above covers.
private func visibleShare(_ placement: PhotoPlacement, in layout: CollageLayout) -> CGFloat {
    visibleShare(placement, under: layout.photos.filter { $0.zIndex > placement.zIndex }, card: layout.titleCard)
}

/// The share of a placement's frame left showing by these photos and the title card above it.
private func visibleShare(_ placement: PhotoPlacement, under photos: [PhotoPlacement], card: CGRect) -> CGFloat {
    // Only photos whose turned frames' boxes meet this one's can cover any of it.
    let box = outline(placement)
    let above = photos.filter { outline($0).intersects(box) }
    let f = placement.frame
    let n = 40
    let (c, s) = (cos(placement.rotation), sin(placement.rotation))
    var shown = 0
    for i in 0..<n {
        for j in 0..<n {
            let x = (CGFloat(i) + 0.5) / CGFloat(n) * f.width - f.width / 2
            let y = (CGFloat(j) + 0.5) / CGFloat(n) * f.height - f.height / 2
            let point = CGPoint(x: f.midX + x * c - y * s, y: f.midY + x * s + y * c)
            if !card.contains(point) && !above.contains(where: { inside(point, $0) }) { shown += 1 }
        }
    }
    return CGFloat(shown) / CGFloat(n * n)
}

/// The side of the largest square of bare paper on the canvas, which no photo nor the title card
/// covers, measured on a lattice of points `step` apart: an independent oracle, not the score's measure.
private func largestBareSquare(in layout: CollageLayout, canvas: CGSize, step: CGFloat) -> CGFloat {
    let (columns, rows) = (Int(canvas.width / step), Int(canvas.height / step))
    var (largest, below) = (0, Array(repeating: 0, count: columns))
    for j in 0..<rows {
        var row = Array(repeating: 0, count: columns)
        for i in 0..<columns {
            let point = CGPoint(x: (CGFloat(i) + 0.5) * step, y: (CGFloat(j) + 0.5) * step)
            guard !layout.titleCard.contains(point), !layout.photos.contains(where: { inside(point, $0) }) else {
                continue
            }
            row[i] = 1 + (i > 0 ? min(row[i - 1], below[i], below[i - 1]) : 0)
            largest = max(largest, row[i])
        }
        below = row
    }
    return CGFloat(largest) * step
}

/// The box round a face (unit coordinates of the upright photo) as drawn on the canvas, turned with
/// its placement: the whole face, even where the crop leaves part of it out.
private func faceBox(_ face: CGRect, in placement: PhotoPlacement) -> CGRect {
    let crop = placement.crop
    let image = placement.imageFrame
    let frame = placement.frame
    let (c, s) = (cos(placement.rotation), sin(placement.rotation))
    let corners = [(face.minX, face.minY), (face.maxX, face.minY), (face.minX, face.maxY), (face.maxX, face.maxY)].map {
        x, y in
        let px = image.minX + (x - crop.minX) / crop.width * image.width - frame.midX
        let py = image.minY + (y - crop.minY) / crop.height * image.height - frame.midY
        return CGPoint(x: frame.midX + px * c - py * s, y: frame.midY + px * s + py * c)
    }
    let xs = corners.map(\.x)
    let ys = corners.map(\.y)
    return CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
}

/// A print grown about its centre until its shorter side is `side`, its photo growing inside the
/// border, which keeps its width.
private func grown(_ print: PhotoPlacement, toShortSide side: CGFloat) -> PhotoPlacement {
    let short = min(print.frame.width, print.frame.height)
    let b = print.border
    let k = (side - 2 * b) / (short - 2 * b)
    let image = print.imageFrame
    let size = CGSize(width: image.width * k + 2 * b, height: image.height * k + 2 * b)
    var grown = print
    grown.frame = CGRect(
        x: print.frame.midX - size.width / 2, y: print.frame.midY - size.height / 2,
        width: size.width, height: size.height)
    return grown
}

/// The area of the box round the featured frames over the canvas's.
private func clusterShare(_ layout: CollageLayout, featured: Int, canvas: CGSize) -> CGFloat {
    area(layout.photos.prefix(featured).reduce(CGRect.null) { $0.union($1.frame) })
        / area(CGRect(origin: .zero, size: canvas))
}

@Suite struct CollageLayoutTests {
    @Test(arguments: [
        (PrintSize.size6x4, CollageCanvas.landscape, 1800, 1200),
        (.size12x8, .landscape, 3600, 2400),
        (.size18x12, .landscape, 5400, 3600),
        (.size12x8, .portrait, 2400, 3600),
        (.size12x8, .square, 2400, 2400),
    ])
    func printSizesRenderAt300DPI(size: PrintSize, canvas: CollageCanvas, width: Int, height: Int) {
        let pixels = CollageSettings(canvas: canvas, printSize: size).pixelSize
        #expect(pixels.width == width)
        #expect(pixels.height == height)
    }

    @Test(arguments: canvases, 1...20)
    func everyCountFromOneToTwentyFitsInsideTheCanvas(canvas: CGSize, count: Int) {
        for featured in [featuredCount(count, canvas, 3)] {
            for (corner, _) in samples(count, featured, Int(canvas.height)) {
                let layout = Collage.layout(photos(count, featured: featured), canvas: canvas, titleCorner: corner)
                let bounds = CGRect(origin: .zero, size: canvas)
                #expect(layout.photos.count == count)
                #expect(
                    layout.photos.allSatisfy { bounds.contains($0.frame) && $0.frame.width > 0 && $0.frame.height > 0 },
                    "count \(count), featured \(featured), \(corner)")
                #expect(bounds.contains(layout.titleCard) && !layout.titleCard.isEmpty)
            }
        }
    }

    @Test(arguments: [CGSize(width: 1800, height: 1200), CGSize(width: 1200, height: 1800)], [(20, 1), (23, 3)])
    func twentyPrintsFitTheSmallestCanvasWithNoCellCollapsed(canvas: CGSize, photosAndFeatured: (Int, Int)) {
        // The 6x4 print, crowded past the 20-photo cap so the ring holds 19 and then 20 prints.
        let (count, featured) = photosAndFeatured
        let bounds = CGRect(origin: .zero, size: canvas)
        for (corner, seed) in samples(count, Int(canvas.width)) + samples(count, 1) {
            let layout = Collage.layout(
                photosWithFaces(count, featured: featured), canvas: canvas, titleCorner: corner,
                seed: seed)
            let shortEdge = min(canvas.width, canvas.height)
            for (index, placement) in layout.photos.enumerated() {
                // Every print keeps a usable size: its short side at least 4% of the canvas's short edge.
                #expect(
                    min(placement.frame.width, placement.frame.height) > 0.04 * shortEdge,
                    "photo \(index) of \(count), seed \(seed), \(corner): \(placement.frame)")
                #expect(bounds.contains(outline(placement)), "photo \(index) of \(count), seed \(seed), \(corner)")
            }
        }
    }

    @Test(arguments: canvases + [CGSize(width: 1800, height: 1200)], 1...20)
    func theFeaturedClusterTakesItsTargetShareOfTheCanvas(canvas: CGSize, count: Int) {
        let band = Collage.Tuning.clusterShare(photoCount: count)
        for featured in [featuredCount(count, canvas, 13)] {
            for (corner, seed) in samples(count, featured, Int(canvas.width)) + samples(count, featured, 5) {
                let layout = Collage.layout(
                    photosFacing(canvas, count, featured: featured), canvas: canvas,
                    titleCorner: corner, seed: seed)
                let share = clusterShare(layout, featured: count <= 3 ? count : featured, canvas: canvas)
                #expect(
                    share >= band.lowerBound - 0.02 && share <= band.upperBound + 0.02,
                    "share \(share) outside \(band) on \(canvas), count \(count), featured \(featured), seed \(seed), \(corner)"
                )
            }
        }
    }

    @Test(arguments: canvases + [CGSize(width: 1800, height: 1200)], 1...3)
    func withNoPrintsTheClusterTakesItsShareWhateverThePhotosShape(canvas: CGSize, count: Int) {
        // With 1-3 photos there is no ring, only the card, which sits where it leaves the photos most
        // room: a landscape photo on a square page still takes its share.
        let band = Collage.Tuning.clusterShare(photoCount: count)
        for (corner, seed) in samples(count, Int(canvas.width), 3) {
            let layout = Collage.layout(photos(count, featured: count), canvas: canvas, titleCorner: corner, seed: seed)
            let share = clusterShare(layout, featured: count, canvas: canvas)
            #expect(
                share >= band.lowerBound - 0.02 && share <= band.upperBound + 0.02,
                "share \(share) outside \(band), count \(count), seed \(seed), \(corner)")
        }
    }

    @Test(arguments: canvases + [CGSize(width: 1800, height: 1200)], 4...20)
    func featuredPhotosAgainstThePagesOrientationStillTakeMostOfTheirShare(canvas: CGSize, count: Int) {
        // A wide photo on a tall page (or a tall one on a wide page) is as large as the page's width
        // (or height) lets it be, stretched by a fifth at most, inside a ring of three sides: it can
        // fall short of the share band, but it still takes over 60% of its target.
        let band = Collage.Tuning.clusterShare(photoCount: count)
        let featured = featuredCount(count, canvas, 15)
        for (corner, seed) in samples(count, featured, Int(canvas.height), 4) {
            let layout = Collage.layout(
                photos(count, featured: featured), canvas: canvas, titleCorner: corner, seed: seed)
            let share = clusterShare(layout, featured: featured, canvas: canvas)
            #expect(
                share >= 0.6 * band.upperBound && share <= band.upperBound + 0.02,
                "share \(share) against \(band), count \(count), featured \(featured), seed \(seed), \(corner)")
        }
    }

    @Test(arguments: canvases, [4, 8, 12, 20])
    func oneFeaturedPhotoIsLargerThanEachOfThree(canvas: CGSize, count: Int) {
        for (corner, seed) in samples(count, Int(canvas.width)) + samples(count, Int(canvas.height)) {
            let one = Collage.layout(
                photosFacing(canvas, count, featured: 1), canvas: canvas, titleCorner: corner,
                seed: seed)
            let three = Collage.layout(
                photosFacing(canvas, count, featured: 3), canvas: canvas, titleCorner: corner,
                seed: seed)
            let largestOfThree = three.photos.prefix(3).map { area($0.frame) }.max()!
            #expect(area(one.photos[0].frame) > largestOfThree, "count \(count), seed \(seed), \(corner)")
        }
    }

    @Test(arguments: canvases + [CGSize(width: 1800, height: 1200), CGSize(width: 1200, height: 1800)], 4...20)
    func noPrintShrinksBelowTheSizeFloorUnlessAFaceOrAPhotoBelowNeedsIt(canvas: CGSize, count: Int) {
        let floor = Collage.Tuning.printFloor * min(canvas.width, canvas.height)
        let featured = featuredCount(count, canvas)
        // Faces at the photos' centres, edges and corners, so prints shrink to find clear spots; and
        // featured photos that are all face, so prints crowd into their own cells.
        var allFace = photosWithFaces(count, featured: featured)
        for index in 0..<featured { allFace[index].faces = [CGRect(x: 0, y: 0, width: 1, height: 1)] }
        for (kind, input) in [("faces", photosWithFaces(count, featured: featured)), ("all-face featured", allFace)] {
            for (corner, seed) in samples(count, featured, Int(canvas.height), kind.count) {
                let layout = Collage.layout(input, canvas: canvas, titleCorner: corner, seed: seed)
                for (index, print) in layout.photos.enumerated().dropFirst(featured)
                where min(print.frame.width, print.frame.height) < floor - 1e-6 {
                    // The one exception: a print left in its own cell, which at the floor would cover a
                    // face or an animal of a photo below it, or leave one under 60% showing.
                    let atFloor = grown(print, toShortSide: floor)
                    let below = zip(input, layout.photos).filter { $0.1.zIndex < print.zIndex }
                    let coversAFace = below.contains { photo, placement in
                        (photo.faces + photo.animals).contains {
                            faceBox($0, in: placement).intersects(outline(atFloor))
                        }
                    }
                    let buries = below.contains { _, placement in
                        let others = layout.photos.filter { $0.zIndex > placement.zIndex && $0.zIndex < print.zIndex }
                        let share = visibleShare(placement, under: others + [atFloor], card: layout.titleCard)
                        return share < Collage.Tuning.visibleShare + 0.01
                    }
                    #expect(
                        coversAFace || buries,
                        "print \(index) of \(count) is \(print.frame.size) under the floor \(floor) for nothing, \(kind), featured \(featured), seed \(seed), \(corner)"
                    )
                }
            }
        }
    }

    @Test(arguments: canvases, 4...20)
    func featuredFramesAreLargerThanEveryOtherFrame(canvas: CGSize, count: Int) {
        for featured in [featuredCount(count, canvas, 4)] {
            for (corner, seed) in samples(count, featured, Int(canvas.width)) {
                let layout = Collage.layout(
                    photos(count, featured: featured), canvas: canvas, titleCorner: corner,
                    seed: seed)
                let smallest = layout.photos.prefix(featured).map { area($0.frame) }.min()!
                let largest = layout.photos.dropFirst(featured).map { area($0.frame) }.max()!
                #expect(smallest > largest, "count \(count), featured \(featured), seed \(seed), \(corner)")
            }
        }
    }

    @Test(arguments: canvases, TitleCorner.allCases)
    func theTitleCardSitsInTheChosenCorner(canvas: CGSize, corner: TitleCorner) {
        for count in [0, 2, 5, 8, 20] {
            for (_, seed) in samples(count, Int(canvas.width)) + samples(count, Int(canvas.height)) {
                let card = Collage.layout(
                    photos(count, featured: min(count, 2)), canvas: canvas, titleCorner: corner,
                    seed: seed
                ).titleCard
                // Core Graphics coordinates: y grows upward, so "top" is the high-y half.
                let top = card.midY > canvas.height / 2
                let left = card.midX < canvas.width / 2
                // Tucked into the corner: its corner within 5% of the short edge of the canvas corner.
                let near = 0.05 * min(canvas.width, canvas.height)
                let x = corner.isLeftCorner ? card.minX : canvas.width - card.maxX
                let y = corner.isTopCorner ? canvas.height - card.maxY : card.minY
                #expect(
                    top == corner.isTopCorner && left == corner.isLeftCorner && x < near && y < near,
                    "\(count) photos, seed \(seed)")
            }
        }
    }

    @Test func withNothingFeaturedTheFirstPhotoIsFeatured() {
        let canvas = CGSize(width: 3600, height: 2400)
        let unflagged = photos(6, featured: 0)
        #expect(
            Collage.layout(unflagged, canvas: canvas, titleCorner: .topLeft)
                == Collage.layout(photos(6, featured: 1), canvas: canvas, titleCorner: .topLeft))
    }

    @Test func geometryScalesWithTheCanvasSoADraftMatchesTheFinal() {
        let full = Collage.layout(
            photosWithFaces(12, featured: 3), canvas: CGSize(width: 3600, height: 2400),
            titleCorner: .bottomRight)
        let draft = Collage.layout(
            photosWithFaces(12, featured: 3), canvas: CGSize(width: 1024, height: 2400.0 * 1024 / 3600),
            titleCorner: .bottomRight)
        let k = 1024.0 / 3600
        func close(_ a: CGRect, _ b: CGRect, scale k: CGFloat = k) -> Bool {
            abs(a.minX - b.minX * k) < 0.01 && abs(a.minY - b.minY * k) < 0.01
                && abs(a.width - b.width * k) < 0.01 && abs(a.height - b.height * k) < 0.01
        }
        #expect(
            zip(draft.photos, full.photos).allSatisfy {
                close($0.frame, $1.frame) && close($0.crop, $1.crop, scale: 1) && $0.zIndex == $1.zIndex
                    && abs($0.rotation - $1.rotation) < 1e-9 && abs($0.border - $1.border * k) < 0.01
            })
        #expect(close(draft.titleCard, full.titleCard))
    }

    @Test func aWidePhotoInASquareFrameIsCroppedToItsCentre() {
        // A 2:1 photo filling a 1:1 frame shows the middle half of its width.
        #expect(
            Collage.fillCrop(aspectRatio: 2, frame: CGSize(width: 500, height: 500))
                == CGRect(x: 0.25, y: 0, width: 0.5, height: 1))
        // A 1:2 photo filling a 2:1 frame shows the middle quarter of its height.
        #expect(
            Collage.fillCrop(aspectRatio: 0.5, frame: CGSize(width: 400, height: 200))
                == CGRect(x: 0, y: 0.375, width: 1, height: 0.25))
    }

    @Test func aCropIsCentredOnTheSubjectBoxAsFarAsThePhotoAllows() {
        let square = CGSize(width: 500, height: 500)
        // A 2:1 photo in a 1:1 frame shows half its width: centred on a subject whose middle is at x 0.35.
        #expect(
            close(
                Collage.fillCrop(
                    aspectRatio: 2, frame: square,
                    subject: CGRect(x: 0.3, y: 0.4, width: 0.1, height: 0.2)),
                CGRect(x: 0.1, y: 0, width: 0.5, height: 1)))
        // A subject near the right edge: the crop stops at the photo's edge.
        #expect(
            close(
                Collage.fillCrop(
                    aspectRatio: 2, frame: square,
                    subject: CGRect(x: 0.85, y: 0.1, width: 0.1, height: 0.1)),
                CGRect(x: 0.5, y: 0, width: 0.5, height: 1)))
        // A 1:2 photo in a 2:1 frame shows a quarter of its height, centred on a subject at y 0.8.
        #expect(
            close(
                Collage.fillCrop(
                    aspectRatio: 0.5, frame: CGSize(width: 400, height: 200),
                    subject: CGRect(x: 0.2, y: 0.7, width: 0.4, height: 0.2)),
                CGRect(x: 0, y: 0.675, width: 1, height: 0.25)))
        // No subject: the centre.
        #expect(
            Collage.fillCrop(aspectRatio: 2, frame: square, subject: nil)
                == CGRect(x: 0.25, y: 0, width: 0.5, height: 1))
    }

    @Test func aCropAimedAtTheSubjectStillHoldsEveryFaceWhole() {
        // A 2:1 photo in a 1:1 frame shows half its width. The subject's middle is at x 0.35, which would
        // show 0.1-0.6, but a face spans 0.55-0.7: the crop slides right just far enough to hold it.
        let crop = Collage.fillCrop(
            aspectRatio: 2, frame: CGSize(width: 500, height: 500),
            subject: CGRect(x: 0.3, y: 0.4, width: 0.1, height: 0.2),
            protected: [CGRect(x: 0.55, y: 0.4, width: 0.15, height: 0.2)])
        #expect(close(crop, CGRect(x: 0.2, y: 0, width: 0.5, height: 1)))
    }

    @Test func layoutAimsEachCropAtItsPhotosSubject() {
        let canvas = CGSize(width: 3600, height: 2400)
        var input = photos(6, featured: 2)
        input[2].aspectRatio = 3
        input[2].subject = CGRect(x: 0.05, y: 0.4, width: 0.1, height: 0.2)
        let crop = Collage.layout(input, canvas: canvas, titleCorner: .topLeft).photos[2].crop
        // The subject is at the far left, so the crop starts at the photo's left edge.
        #expect(crop.minX == 0 && crop.width < 1)
    }

    @Test(arguments: canvases)
    func everyCropFillsItsFrameWithTheFramesShape(canvas: CGSize) {
        let input = photosWithFaces(9, featured: 2)
        let layout = Collage.layout(input, canvas: canvas, titleCorner: .topRight)
        let unit = CGRect(x: 0, y: 0, width: 1, height: 1)
        for (photo, placement) in zip(input, layout.photos) {
            let crop = placement.crop
            #expect(unit.insetBy(dx: -1e-9, dy: -1e-9).contains(crop))
            #expect(abs(crop.width - 1) < 1e-9 || abs(crop.height - 1) < 1e-9)
            // The shown part of the photo has the frame's aspect ratio.
            let shown = crop.width * photo.aspectRatio / crop.height
            let image = placement.imageFrame
            #expect(abs(shown - image.width / image.height) < 1e-6)
        }
    }

    @Test(arguments: canvases, [true, false])
    func twoFarApartFacesBothStayInsideTheCrop(canvas: CGSize, featuredPhoto: Bool) {
        // A wide photo with a face near each end, featured or a print among eight.
        var input = photos(8, featured: 2)
        let index = featuredPhoto ? 0 : 4
        input[index].aspectRatio = 2.2
        input[index].faces = [
            CGRect(x: 0.03, y: 0.4, width: 0.12, height: 0.2), CGRect(x: 0.84, y: 0.45, width: 0.12, height: 0.2),
        ]
        input[index].subject = faceUnion(input[index].faces)
        for (corner, seed) in samples(index, Int(canvas.width)) {
            let crop = Collage.layout(input, canvas: canvas, titleCorner: corner, seed: seed).photos[index].crop
                .insetBy(dx: -1e-9, dy: -1e-9)
            #expect(input[index].faces.allSatisfy(crop.contains), "crop \(crop), seed \(seed), \(corner)")
        }
    }

    @Test(arguments: [CGFloat(2), 1.5, 0.75, 0.5625], 1...3)
    func featuredFramesKeepCloseToTheirPhotosShape(aspect: CGFloat, featured: Int) {
        // A wide or tall featured photo on every canvas, a portrait one included, keeps a frame within
        // a quarter of its own shape.
        for canvas in canvases {
            var input = photos(10, featured: featured)
            input[0].aspectRatio = aspect
            for (corner, seed) in samples(featured, Int(aspect * 100), Int(canvas.width)) {
                let layout = Collage.layout(input, canvas: canvas, titleCorner: corner, seed: seed)
                for (photo, placement) in zip(input, layout.photos).prefix(featured) {
                    let image = placement.imageFrame
                    let ratio = image.width / image.height / photo.aspectRatio
                    #expect(
                        ratio > 0.75 && ratio < 1.25,
                        "\(photo.aspectRatio) photo in a \(image.width / image.height) frame on \(canvas), seed \(seed)"
                    )
                }
            }
        }
    }

    @Test(arguments: canvases)
    func theSameSeedGivesTheSamePlacementsAndAnotherSeedDifferentOnes(canvas: CGSize) {
        let input = photos(10, featured: 2)
        let first = Collage.layout(input, canvas: canvas, titleCorner: .topLeft, seed: 7)
        #expect(Collage.layout(input, canvas: canvas, titleCorner: .topLeft, seed: 7) == first)
        for other in [1, 2, 8, 1_000_000] {
            #expect(
                Collage.layout(input, canvas: canvas, titleCorner: .topLeft, seed: other).photos != first.photos,
                "seed \(other)")
        }
    }

    @Test(arguments: canvases, 1...20)
    func tiltedPrintsStayOnTheCanvasAndOffTheTitleCard(canvas: CGSize, count: Int) {
        let bounds = CGRect(origin: .zero, size: canvas)
        for (corner, seed) in samples(count, Int(canvas.width)) + samples(count, Int(canvas.height)) {
            let layout = Collage.layout(
                photos(count, featured: min(count, 2)), canvas: canvas,
                titleCorner: corner, seed: seed)
            for (index, placement) in layout.photos.enumerated() {
                let drawn = outline(placement)
                #expect(bounds.contains(drawn), "photo \(index) of \(count), seed \(seed), \(corner)")
                #expect(!drawn.intersects(layout.titleCard), "photo \(index) of \(count), seed \(seed), \(corner)")
            }
        }
    }

    @Test(arguments: canvases, 4...20)
    func printsStillOverlapFeaturedPhotosFullOfFacesAndKeepTheirTilt(canvas: CGSize, count: Int) {
        for featured in [featuredCount(count, canvas, 5)] {
            for (corner, seed) in samples(count, featured, Int(canvas.height)) {
                // Featured photos packed with faces, leaving only a band around the edges free. Every
                // crop holds its faces whole, so the free band shows round them.
                var input = photos(count, featured: featured)
                for index in 0..<featured { input[index].faces = [CGRect(x: 0.15, y: 0.15, width: 0.7, height: 0.7)] }
                let layout = Collage.layout(input, canvas: canvas, titleCorner: corner, seed: seed)
                let featuredFrames = layout.photos.prefix(featured).map(\.frame)
                let prints = layout.photos.dropFirst(featured)
                #expect(
                    prints.allSatisfy { $0.rotation != 0 },
                    "an untilted print among \(count), featured \(featured), seed \(seed), \(corner)")
                // Most prints still reach over a featured photo: at least 2% of the print.
                let reaching = prints.filter { print in
                    featuredFrames.contains { area(print.frame.intersection($0)) > 0.02 * area(print.frame) }
                }.count
                #expect(
                    2 * reaching >= prints.count,
                    "\(reaching) of \(prints.count) reach over, featured \(featured), seed \(seed), \(corner)")
            }
        }
    }

    @Test(arguments: canvases + [CGSize(width: 1800, height: 1200)], 1...20)
    func everyPrintShowsAtLeastItsVisibleShare(canvas: CGSize, count: Int) {
        // Plain photos, photos with faces and animals spread over them, and featured photos that are all
        // face, so prints crowd onto each other: whatever lies above, every photo keeps 60% showing.
        let least = Collage.Tuning.visibleShare
        for featured in [featuredCount(count, canvas, 14)] {
            var allFace = photos(count, featured: featured)
            for index in 0..<featured { allFace[index].faces = [CGRect(x: 0, y: 0, width: 1, height: 1)] }
            // Animals come with faces too, at other spots of each photo.
            let inputs = [
                ("plain", photos(count, featured: featured)),
                ("faces and animals", photosWithAnimals(count, featured: featured)),
                ("all-face featured", allFace),
            ]
            for (kind, input) in inputs {
                for (corner, seed) in samples(count, featured, Int(canvas.width), kind.count) {
                    let layout = Collage.layout(input, canvas: canvas, titleCorner: corner, seed: seed)
                    // The layout measures what shows exactly as its score does, so the score's most
                    // hidden photo never falls short of the share, not even by a rounding error.
                    let scored = Collage.score(layout, canvas: canvas).leastVisible
                    #expect(
                        scored >= Double(least) - 1e-9,
                        "least visible \(scored) scored, \(count) photos, \(kind), featured \(featured), seed \(seed), \(corner)"
                    )
                    for (index, placement) in layout.photos.enumerated() {
                        let share = visibleShare(placement, in: layout)
                        #expect(
                            share >= least - 0.01,
                            "photo \(index) of \(count) shows \(share), \(kind), featured \(featured), seed \(seed), \(corner)"
                        )
                    }
                }
            }
        }
    }

    @Test(arguments: canvases, 4...20)
    func noPrintCoversMoreThanAQuarterOfAFeaturedPhoto(canvas: CGSize, count: Int) {
        for featured in [featuredCount(count, canvas, 6)] {
            for (corner, seed) in samples(count, featured, Int(canvas.width)) {
                let layout = Collage.layout(
                    photos(count, featured: featured), canvas: canvas, titleCorner: corner,
                    seed: seed)
                for anchor in layout.photos.prefix(featured).map(\.frame) {
                    for (index, print) in layout.photos.enumerated().dropFirst(featured) {
                        let shared = print.frame.intersection(anchor)
                        #expect(
                            shared.isNull || area(shared) <= 0.25 * area(anchor),
                            "print \(index) of \(count), featured \(featured), seed \(seed), \(corner)")
                    }
                }
            }
        }
    }

    @Test(arguments: canvases)
    func printsShrinkAsThePhotoCountGrows(canvas: CGSize) {
        for (corner, seed) in samples(Int(canvas.width)) + samples(Int(canvas.height)) {
            let sizes = [6, 12, 20].map { count -> CGFloat in
                let prints = Collage.layout(photos(count, featured: 2), canvas: canvas, titleCorner: corner, seed: seed)
                    .photos.dropFirst(2)
                return prints.map { area($0.frame) }.reduce(0, +) / CGFloat(prints.count)
            }
            #expect(sizes[0] > sizes[1] && sizes[1] > sizes[2], "seed \(seed), \(corner): \(sizes)")
        }
    }

    /// Whether every print in `layout` past the first `featured` photos overlaps another frame by a real
    /// share, not a touch: at least 2% of the print.
    private func everyPrintOverlapsAnother(_ layout: CollageLayout, featured: Int) -> [Int] {
        let frames = layout.photos.map(\.frame)
        return (featured..<frames.count).filter { index in
            !frames.indices.contains {
                $0 != index && area(frames[index].intersection(frames[$0])) > 0.02 * area(frames[index])
            }
        }
    }

    @Test(arguments: canvases, 4...20)
    func everySmallPrintOverlapsAnotherPrintOrAFeaturedPhoto(canvas: CGSize, count: Int) {
        for featured in [featuredCount(count, canvas, 7)] {
            for (corner, seed) in samples(count, featured, Int(canvas.height)) {
                let layout = Collage.layout(
                    photos(count, featured: featured), canvas: canvas, titleCorner: corner,
                    seed: seed)
                let alone = everyPrintOverlapsAnother(layout, featured: featured)
                #expect(
                    alone.isEmpty,
                    "prints \(alone) of \(count) overlap nothing, featured \(featured), seed \(seed), \(corner)")
            }
        }
    }

    @Test(arguments: canvases, 6...20)
    func printsBarredFromTheFeaturedPhotosStillTiltAndOverlapEachOther(canvas: CGSize, count: Int) {
        // Featured photos that are all face, so no print can reach over one: each falls back to a
        // spot over a neighbouring print, still tilted. A print with no neighbour near enough, such as
        // the ring's first, may be straightened as the last resort to tuck over a featured border: one
        // print, or a third of them when there are more. A print whose every such spot would bury a
        // neighbour, so that less than 60% of it shows, stays alone in its own cell where every candidate
        // of its seed has such a print (ADR 0002, section 07): one print at most.
        for featured in [featuredCount(count, canvas, 8)] {
            for (corner, seed) in samples(count, featured, Int(canvas.width)) {
                var input = photos(count, featured: featured)
                for index in 0..<featured { input[index].faces = [CGRect(x: 0, y: 0, width: 1, height: 1)] }
                let layout = Collage.layout(input, canvas: canvas, titleCorner: corner, seed: seed)
                let context = "count \(count), featured \(featured), seed \(seed), \(corner)"
                let prints = layout.photos.dropFirst(featured)
                let straightened = prints.filter { $0.rotation == 0 }.count
                #expect(straightened <= max(1, prints.count / 3), "\(straightened) untilted prints, \(context)")
                let alone = everyPrintOverlapsAnother(layout, featured: featured)
                #expect(alone.count <= 1, "prints \(alone) overlap nothing, \(context)")
            }
        }
    }

    @Test(arguments: canvases, 4...20)
    func theRingWrapsThreeSidesFromSixPrintsAndNeverTwoOppositeSidesAlone(canvas: CGSize, count: Int) {
        for featured in [featuredCount(count, canvas, 9)] {
            for (corner, seed) in samples(count, featured, Int(canvas.height)) {
                let layout = Collage.layout(
                    photos(count, featured: featured), canvas: canvas,
                    titleCorner: corner, seed: seed)
                let prints = layout.photos.dropFirst(featured).map(\.frame)
                let sides = Set(prints.map { nearestSide($0, on: canvas) })
                let context = "count \(count), featured \(featured), seed \(seed): sides \(sides.sorted())"
                if prints.count >= 6 { #expect(sides.count >= 3, "\(context)") }
                // A ring that turns a corner has prints in the middle of the page's width (along the
                // top or bottom) and in the middle of its height (along a side); two opposite strips don't.
                if prints.count >= 4 {
                    #expect(
                        prints.contains { abs($0.midX - canvas.width / 2) < 0.25 * canvas.width }
                            && prints.contains { abs($0.midY - canvas.height / 2) < 0.25 * canvas.height }, "\(context)"
                    )
                }
            }
        }
    }

    @Test(arguments: canvases, 6...20)
    func consecutivePrintsInABandDoNotLineUp(canvas: CGSize, count: Int) {
        for featured in [featuredCount(count, canvas, 10)] {
            for (corner, seed) in samples(count, featured, Int(canvas.width)) {
                let layout = Collage.layout(
                    photos(count, featured: featured), canvas: canvas, titleCorner: corner,
                    seed: seed)
                // The prints in ring order, split into runs along one canvas side.
                let prints = layout.photos.dropFirst(featured).sorted { $0.zIndex < $1.zIndex }.map(\.frame)
                var runs: [[CGRect]] = []
                for (frame, side) in zip(prints, prints.map { nearestSide($0, on: canvas) }) {
                    if let last = runs.last?.last, nearestSide(last, on: canvas) == side {
                        runs[runs.count - 1].append(frame)
                    } else {
                        runs.append([frame])
                    }
                }
                let straight = runs.filter { run in
                    guard run.count >= 3 else { return false }
                    // Across the band: height for the top and bottom, width for the sides.
                    let horizontal = [0, 2].contains(nearestSide(run[0], on: canvas))
                    let across = run.map { horizontal ? $0.midY : $0.midX }
                    let thickness = run.map { horizontal ? $0.height : $0.width }.reduce(0, +) / CGFloat(run.count)
                    return across.max()! - across.min()! < 0.1 * thickness
                }
                // A deep print may give way to a shallower spot so its neighbours stay 60% visible, and
                // so line up with them, but the layout keeps a candidate that has no such run.
                #expect(
                    straight.isEmpty,
                    "straight runs of \(straight.map(\.count)), count \(count), featured \(featured), seed \(seed), \(corner)"
                )
            }
        }
    }

    @Test(arguments: canvases, 9...20)
    func everyDraftCoversThePageWithNoLargeBarePatch(canvas: CGSize, count: Int) {
        // Three featured photos shaped like phone photos, as most collages have: whichever way the
        // seed wraps the ring, the cluster and the ring together leave no part of the page bare that is
        // wider than a third of its short edge. That is more than the thickest band (a quarter of the
        // short edge) and its gaps, so a patch that size is a missing stretch of ring or cluster, not
        // paper between them, and a page with one leans away from it.
        let shortEdge = min(canvas.width, canvas.height)
        let input = (0..<count).map { LayoutPhoto(aspectRatio: $0 % 4 == 3 ? 4.0 / 3 : 0.75, featured: $0 < 3) }
        let corner = TitleCorner.allCases[(count + Int(canvas.height) / 1200) % 4]
        for seed in 1...3 {
            let layout = Collage.layout(input, canvas: canvas, titleCorner: corner, seed: seed)
            let bare = largestBareSquare(in: layout, canvas: canvas, step: shortEdge / 120)
            #expect(
                bare <= shortEdge / 3,
                "bare square \(bare / shortEdge) of the short edge, count \(count), seed \(seed), \(corner)")
        }
    }

    @Test(arguments: canvases, 4...20)
    func threeSeedsGiveStructurallyDifferentArrangements(canvas: CGSize, count: Int) {
        let shortEdge = min(canvas.width, canvas.height)
        func centre(_ r: CGRect) -> CGPoint { CGPoint(x: r.midX, y: r.midY) }
        func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }
        // One featured count and corner per case, so the cases between them try every one.
        let featured = featuredCount(count, canvas, 16)
        let corner = TitleCorner.allCases[(count + Int(canvas.width) / 1200) % 4]
        let layouts = [1, 2, 3].map {
            Collage.layout(photos(count, featured: featured), canvas: canvas, titleCorner: corner, seed: $0)
        }
        var apart = 0
        for (i, j) in [(0, 1), (1, 2), (0, 2)] {
            let (a, b) = (layouts[i].photos, layouts[j].photos)
            let context = "seeds \(i + 1) and \(j + 1), count \(count), featured \(featured), \(corner)"
            let featuredMoved = (0..<featured).map { distance(centre(a[$0].frame), centre(b[$0].frame)) }.max()!
            let printsMoved =
                (featured..<count).map { distance(centre(a[$0].frame), centre(b[$0].frame)) }
                .reduce(0, +) / CGFloat(count - featured)
            // Seeds that wrap the ring round other sides, or tuck the featured photos at another corner,
            // move them and put the prints somewhere else: on average a tenth of the short edge away.
            if featuredMoved > 0.01 * shortEdge && printsMoved > 0.1 * shortEdge { apart += 1 }
            // Seeds sharing their wrap and, where the featured photos fill the cluster area, its place
            // too (ADR 0002, section 07) still differ in which prints reach deep: a twentieth or so.
            #expect(printsMoved > 0.04 * shortEdge, "prints moved \(printsMoved), \(context)")
        }
        // At most one pair of the three seeds shares that much of its structure.
        #expect(
            apart >= 2,
            "only \(apart) of 3 pairs of seeds differ in ring and cluster, count \(count), featured \(featured), \(corner)"
        )
    }

    @Test(arguments: canvases, 4...20)
    func smallPrintsTiltThreeToEightDegreesAlternatingAroundTheRing(canvas: CGSize, count: Int) {
        let degree = CGFloat.pi / 180
        for featured in [featuredCount(count, canvas, 11)] {
            for (corner, seed) in samples(count, featured, Int(canvas.height)) {
                let layout = Collage.layout(
                    photosWithFaces(count, featured: featured), canvas: canvas,
                    titleCorner: corner, seed: seed)
                // The prints in drawing order, which runs around the ring from the title card.
                let tilts = layout.photos.dropFirst(featured).sorted { $0.zIndex < $1.zIndex }.map(\.rotation)
                let context =
                    "count \(count), featured \(featured), seed \(seed), \(corner): \(tilts.map { $0 / degree })"
                // A print straightened by the fallback lies flat; every other print tilts 3-8 degrees.
                #expect(
                    tilts.allSatisfy { $0 == 0 || (abs($0) >= 3 * degree - 1e-9 && abs($0) <= 8 * degree + 1e-9) },
                    "\(context)")
                #expect(zip(tilts, tilts.dropFirst()).allSatisfy { $0 == 0 || $1 == 0 || $0 * $1 < 0 }, "\(context)")
            }
        }
    }

    @Test(arguments: canvases.indices)
    func printTiltsSpreadEvenlyAcrossThreeToEightDegrees(canvasIndex: Int) {
        // Across a sampled run on each canvas, the tilted prints fall about equally into each third of
        // 3-8 degrees, rather than bunching at one end: each third holds between a fifth and two fifths.
        let degree = CGFloat.pi / 180
        let canvas = canvases[canvasIndex]
        var thirds = [0, 0, 0]
        // Seeds share the start of their random stream, so the run takes many seeds, not many counts.
        for count in [5, 9, 14, 20] {
            for seed in 1...12 {
                let featured = 1 + (seed + count) % 3
                let corner = TitleCorner.allCases[(seed + canvasIndex) % 4]
                let layout = Collage.layout(
                    photos(count, featured: featured), canvas: canvas,
                    titleCorner: corner, seed: seed)
                for tilt in layout.photos.dropFirst(featured).map(\.rotation) where tilt != 0 {
                    thirds[min(2, max(0, Int((abs(tilt) / degree - 3) / (5.0 / 3))))] += 1
                }
            }
        }
        let total = thirds.reduce(0, +)
        #expect(total > 260, "only \(total) tilted prints sampled")
        #expect(thirds.allSatisfy { 5 * $0 >= total && 5 * $0 <= 2 * total }, "tilts by third: \(thirds)")
    }

    @Test(arguments: canvases, 1...20)
    func featuredPhotosAreBarelyTiltedPrintsWithAThinnerBorder(canvas: CGSize, count: Int) {
        for featured in [featuredCount(count, canvas, 12)] {
            let seed = samples(count, featured, Int(canvas.width))[0].seed
            let layout = Collage.layout(
                photos(count, featured: featured), canvas: canvas, titleCorner: .bottomLeft,
                seed: seed)
            // With 1-3 photos every photo is featured.
            let all = count <= 3 ? count : featured
            let (anchors, prints) = (layout.photos.prefix(all), layout.photos.dropFirst(all))
            #expect(anchors.allSatisfy { abs($0.rotation) <= 1.5 * .pi / 180 + 1e-9 }, "count \(count), seed \(seed)")
            #expect(
                anchors.allSatisfy { anchor in anchor.border > 0 && prints.allSatisfy { anchor.border < $0.border } },
                "count \(count), seed \(seed)")
        }
    }

    @Test(arguments: canvases, 2...20)
    func twoOrThreeFeaturedPhotosTuckSlightlyAtTheirCornersAndStayTheLargest(canvas: CGSize, count: Int) {
        for featured in 2...min(3, count) {
            for (corner, seed) in samples(count, featured, Int(canvas.width)) {
                let layout = Collage.layout(
                    photos(count, featured: featured), canvas: canvas, titleCorner: corner,
                    seed: seed)
                let all = count <= 3 ? count : featured
                let anchors = layout.photos.prefix(all).map(\.frame)
                let context = "count \(count), featured \(featured), seed \(seed), \(corner)"
                for (i, frame) in anchors.enumerated() {
                    let others = anchors.indices.filter { $0 != i }
                    let shares = others.map {
                        let shared = frame.intersection(anchors[$0])
                        return shared.isNull ? 0 : area(shared) / min(area(frame), area(anchors[$0]))
                    }
                    // A real overlap, but slight.
                    #expect(shares.contains { $0 > 0.005 }, "featured \(i) overlaps no other, \(context)")
                    #expect(shares.allSatisfy { $0 < 0.12 }, "featured \(i) overlaps too much \(shares), \(context)")
                    // At a corner: the shared part runs along at most three quarters of either frame's
                    // sides, so no edge is overlapped from end to end.
                    for other in others {
                        let shared = frame.intersection(anchors[other])
                        guard !shared.isNull, !shared.isEmpty else { continue }
                        let short =
                            shared.width <= 0.75 * min(frame.width, anchors[other].width)
                            && shared.height <= 0.75 * min(frame.height, anchors[other].height)
                        #expect(short, "featured \(i) and \(other) overlap along an edge, \(context)")
                    }
                }
                let smallest = anchors.map(area).min()!
                #expect(layout.photos.dropFirst(all).allSatisfy { area($0.frame) < smallest }, "\(context)")
            }
        }
    }

    @Test(arguments: canvases, [2, 3])
    func featuredPhotosTuckAtAFaceFreeCornerWhenOtherCornersHoldFaces(canvas: CGSize, featured: Int) {
        // The first featured photo is all face but its top-left quarter, so only a tuck there is clear.
        var input = photos(8, featured: featured)
        input[0].faces = [CGRect(x: 0.5, y: 0, width: 0.5, height: 1), CGRect(x: 0, y: 0, width: 0.5, height: 0.5)]
        for (corner, seed) in samples(featured, Int(canvas.width)) + samples(featured, Int(canvas.height)) {
            let layout = Collage.layout(input, canvas: canvas, titleCorner: corner, seed: seed)
            let anchors = layout.photos.prefix(featured).map(\.frame)
            let overlapping = anchors.dropFirst().contains {
                area(anchors[0].intersection($0)) > 0.002 * area(anchors[0])
            }
            #expect(overlapping, "the first featured photo overlaps no other, seed \(seed), \(corner)")
        }
    }

    @Test(arguments: canvases, [2, 3, 4])
    func featuredPhotosDoNotOverlapWhereTheyWouldCoverAFace(canvas: CGSize, count: Int) {
        for featured in 2...min(3, count) {
            for (corner, seed) in samples(count, featured, Int(canvas.width)) + samples(count, featured, 1) {
                // Faces reaching every edge of every featured photo, so no corner is face-free.
                var input = photos(count, featured: featured)
                for index in 0..<min(3, count) where index < featured || count <= 3 {
                    input[index].faces = [CGRect(x: 0, y: 0, width: 1, height: 1)]
                }
                let layout = Collage.layout(input, canvas: canvas, titleCorner: corner, seed: seed)
                let anchors = layout.photos.prefix(count <= 3 ? count : featured)
                for (index, placement) in anchors.enumerated() {
                    let above = anchors.filter { $0.zIndex > placement.zIndex }
                    for i in 0...16 {
                        for j in 0...16 {
                            let point = CGPoint(x: CGFloat(i) / 16, y: CGFloat(j) / 16)
                            guard let spot = shown(point, in: placement) else { continue }
                            #expect(
                                !above.contains { inside(spot, $0) },
                                "featured \(index) covered, count \(count), seed \(seed), \(corner)")
                        }
                    }
                }
            }
        }
    }

    @Test(arguments: canvases, 1...3)
    func oneToThreePhotosAreAllFeaturedBesideTheTitleCard(canvas: CGSize, count: Int) {
        let layout = Collage.layout(photos(count, featured: 1), canvas: canvas, titleCorner: .topRight)
        #expect(layout.photos.allSatisfy { abs($0.rotation) <= 1.5 * .pi / 180 + 1e-9 && $0.border > 0 })
        #expect(!layout.photos.contains { outline($0).intersects(layout.titleCard) })
    }

    @Test(arguments: canvases)
    func noPhotosGiveAnEmptyLayoutWithItsTitleCardOnTheCanvas(canvas: CGSize) {
        let layout = Collage.layout([], canvas: canvas, titleCorner: .bottomLeft)
        #expect(layout.photos.isEmpty)
        #expect(CGRect(origin: .zero, size: canvas).contains(layout.titleCard) && !layout.titleCard.isEmpty)
    }

    /// The boxes of the photos that `boxes` picks, each checked whole in its crop and uncovered by the
    /// photos above it and the title card: a lattice of points over each box, edges included.
    private func expectWholeAndUncovered(
        _ boxes: (LayoutPhoto) -> [CGRect], of input: [LayoutPhoto],
        in layout: CollageLayout, _ context: String
    ) {
        for (index, (photo, placement)) in zip(input, layout.photos).enumerated() {
            let crop = placement.crop.insetBy(dx: -1e-9, dy: -1e-9)
            let above = layout.photos.filter { $0.zIndex > placement.zIndex }
            for box in boxes(photo) {
                #expect(crop.contains(box), "photo \(index) cut, crop \(placement.crop), \(context)")
                for i in 0...8 {
                    for j in 0...8 {
                        let point = CGPoint(
                            x: box.minX + box.width * CGFloat(i) / 8, y: box.minY + box.height * CGFloat(j) / 8)
                        guard let spot = shown(point, in: placement) else { continue }
                        #expect(
                            !layout.titleCard.contains(spot) && !above.contains { inside(spot, $0) },
                            "photo \(index) covered, \(context)")
                    }
                }
            }
        }
    }

    @Test(arguments: canvases, 1...20)
    func noCropCutsNorPhotoAboveNorTheTitleCardCoversAFace(canvas: CGSize, count: Int) {
        let featured = featuredCount(count, canvas, 1)
        for (corner, seed) in samples(count, featured, Int(canvas.height)) + samples(count, featured, Int(canvas.width))
        {
            let input = photosWithFaces(count, featured: featured)
            let layout = Collage.layout(input, canvas: canvas, titleCorner: corner, seed: seed)
            expectWholeAndUncovered(
                \.faces, of: input, in: layout, "face, count \(count), featured \(featured), seed \(seed), \(corner)")
        }
    }

    @Test(arguments: canvases, 1...20)
    func anAnimalIsKeptWholeAndUncoveredExactlyLikeAFace(canvas: CGSize, count: Int) {
        // The same boxes as animals or as faces give the same placements: the same crops, the same
        // spots refused, and the same prints straightened as the last resort.
        let featured = featuredCount(count, canvas, 2)
        for (corner, seed) in samples(count, featured, Int(canvas.width), 35)
            + samples(count, featured, Int(canvas.height), 36)
        {
            let input = photosWithAnimals(count, featured: featured)
            let layout = Collage.layout(input, canvas: canvas, titleCorner: corner, seed: seed)
            let context = "count \(count), featured \(featured), seed \(seed), \(corner)"
            expectWholeAndUncovered(\.animals, of: input, in: layout, "animal, \(context)")
            #expect(
                layout == Collage.layout(animalsAsFaces(input), canvas: canvas, titleCorner: corner, seed: seed),
                "\(context)")
        }
    }

    @Test(arguments: canvases)
    func aPrintStraightensWhenThatIsTheOnlyWayToKeepAnAnimalClear(canvas: CGSize) {
        // Featured photos that are all dog, as `printsBarredFromTheFeaturedPhotos...` makes them all
        // face: a print with no neighbour near enough is straightened to tuck over a featured border,
        // exactly the prints that are straightened when the same boxes are faces.
        var straightened = 0
        for count in stride(from: 6, through: 20, by: 2) {
            // One featured count per photo count, so the counts between them try every one.
            for featured in [1 + count % 3] {
                for (corner, seed) in samples(count, featured, Int(canvas.width), 38) {
                    var input = photos(count, featured: featured)
                    for index in 0..<featured { input[index].animals = [CGRect(x: 0, y: 0, width: 1, height: 1)] }
                    let layout = Collage.layout(input, canvas: canvas, titleCorner: corner, seed: seed)
                    let context = "count \(count), featured \(featured), seed \(seed), \(corner)"
                    let prints = layout.photos.dropFirst(featured)
                    let straight = prints.filter { $0.rotation == 0 }.count
                    #expect(
                        layout
                            == Collage.layout(animalsAsFaces(input), canvas: canvas, titleCorner: corner, seed: seed),
                        "\(context)")
                    straightened += straight
                }
            }
        }
        #expect(straightened > 0, "no print ever straightened, so this test shows nothing")
    }

    @Test(arguments: canvases, [1, 4, 9, 20])
    func eachSeedKeepsTheBestScoringOfItsCandidates(canvas: CGSize, count: Int) {
        for (corner, seed) in samples(count, Int(canvas.width), 40) {
            let input = photosWithAnimals(count, featured: min(count, 2))
            let candidates = Collage.layoutCandidates(input, canvas: canvas, titleCorner: corner, seed: seed)
            let context = "count \(count), seed \(seed), \(corner)"
            #expect(candidates.count == Collage.Tuning.candidates, "\(context)")
            let chosen = Collage.layout(input, canvas: canvas, titleCorner: corner, seed: seed)
            #expect(candidates.contains(chosen), "\(context)")
            let best = Collage.score(chosen, canvas: canvas).value
            #expect(candidates.allSatisfy { Collage.score($0, canvas: canvas).value <= best }, "\(context)")
            // The candidates are real alternatives, not one layout repeated.
            #expect(Set(candidates.map { "\($0)" }).count == candidates.count, "\(context)")
        }
    }
}
