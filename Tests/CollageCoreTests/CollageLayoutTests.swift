import CollageCore
import CoreGraphics
import Testing

private let canvases: [CGSize] = [CGSize(width: 3600, height: 2400), CGSize(width: 2400, height: 3600),
                                  CGSize(width: 2400, height: 2400)]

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
    let xs = corners.map(\.x), ys = corners.map(\.y)
    return CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
}

/// The mean share of each photo's frame that other frames overlap.
private func meanOverlap(_ layout: CollageLayout) -> CGFloat {
    let frames = layout.photos.map(\.frame)
    let shares = frames.indices.map { i in
        frames.indices.filter { $0 != i }.map { area(frames[i].intersection(frames[$0])) }.reduce(0, +) / area(frames[i])
    }
    return shares.reduce(0, +) / CGFloat(shares.count)
}

private let seeds = [1, 2, 3, 42, 9_001]

private extension TitleCorner {
    var isTopCorner: Bool { self == .topLeft || self == .topRight }
    var isLeftCorner: Bool { self == .topLeft || self == .bottomLeft }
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

/// Where a point of the upright photo (unit coordinates) shows on the canvas, or nil when the crop
/// leaves it out.
private func shown(_ point: CGPoint, in placement: PhotoPlacement) -> CGPoint? {
    let crop = placement.crop, image = placement.imageFrame, frame = placement.frame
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

// Serialized: these CPU-bound property tests would otherwise fill the shared thread pool for longer
// than the Watchdog tests' timeouts, so those time out under `swift test --parallel`.
@Suite(.serialized) struct CollageLayoutTests {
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
        for featured in 1...min(3, count) {
            for corner in TitleCorner.allCases {
                let layout = Collage.layout(photos(count, featured: featured), canvas: canvas, titleCorner: corner)
                let bounds = CGRect(origin: .zero, size: canvas)
                #expect(layout.photos.count == count)
                #expect(layout.photos.allSatisfy { bounds.contains($0.frame) && $0.frame.width > 0 && $0.frame.height > 0 },
                        "count \(count), featured \(featured), \(corner)")
                #expect(bounds.contains(layout.titleCard) && !layout.titleCard.isEmpty)
            }
        }
    }

    @Test(arguments: canvases, 4...20)
    func featuredFramesAreLargerThanEveryOtherFrame(canvas: CGSize, count: Int) {
        for featured in 1...3 {
            for corner in TitleCorner.allCases {
                for seed in seeds {
                    let layout = Collage.layout(photos(count, featured: featured), canvas: canvas, titleCorner: corner,
                                                seed: seed)
                    let smallest = layout.photos.prefix(featured).map { area($0.frame) }.min()!
                    let largest = layout.photos.dropFirst(featured).map { area($0.frame) }.max()!
                    #expect(smallest > largest, "count \(count), featured \(featured), seed \(seed), \(corner)")
                }
            }
        }
    }

    @Test(arguments: canvases, TitleCorner.allCases)
    func theTitleCardSitsInTheChosenCorner(canvas: CGSize, corner: TitleCorner) {
        for count in [0, 2, 5, 8, 20] {
            for seed in seeds {
                let card = Collage.layout(photos(count, featured: min(count, 2)), canvas: canvas, titleCorner: corner,
                                          seed: seed).titleCard
                // Core Graphics coordinates: y grows upward, so "top" is the high-y half.
                let top = card.midY > canvas.height / 2
                let left = card.midX < canvas.width / 2
                // Tucked into the corner: its corner within 5% of the short edge of the canvas corner.
                let near = 0.05 * min(canvas.width, canvas.height)
                let x = corner.isLeftCorner ? card.minX : canvas.width - card.maxX
                let y = corner.isTopCorner ? canvas.height - card.maxY : card.minY
                #expect(top == corner.isTopCorner && left == corner.isLeftCorner && x < near && y < near,
                        "\(count) photos, seed \(seed)")
            }
        }
    }

    @Test func withNothingFeaturedTheFirstPhotoIsFeatured() {
        let canvas = CGSize(width: 3600, height: 2400)
        let unflagged = photos(6, featured: 0)
        #expect(Collage.layout(unflagged, canvas: canvas, titleCorner: .topLeft)
            == Collage.layout(photos(6, featured: 1), canvas: canvas, titleCorner: .topLeft))
    }

    @Test func geometryScalesWithTheCanvasSoADraftMatchesTheFinal() {
        let full = Collage.layout(photos(12, featured: 3), canvas: CGSize(width: 3600, height: 2400),
                                  titleCorner: .bottomRight)
        let draft = Collage.layout(photos(12, featured: 3), canvas: CGSize(width: 1024, height: 2400.0 * 1024 / 3600),
                                   titleCorner: .bottomRight)
        let k = 1024.0 / 3600
        func close(_ a: CGRect, _ b: CGRect, scale k: CGFloat = k) -> Bool {
            abs(a.minX - b.minX * k) < 0.01 && abs(a.minY - b.minY * k) < 0.01
                && abs(a.width - b.width * k) < 0.01 && abs(a.height - b.height * k) < 0.01
        }
        #expect(zip(draft.photos, full.photos).allSatisfy {
            close($0.frame, $1.frame) && close($0.crop, $1.crop, scale: 1) && $0.zIndex == $1.zIndex
                && abs($0.rotation - $1.rotation) < 1e-9 && abs($0.border - $1.border * k) < 0.01
        })
        #expect(close(draft.titleCard, full.titleCard))
    }

    @Test func aWidePhotoInASquareFrameIsCroppedToItsCentre() {
        // A 2:1 photo filling a 1:1 frame shows the middle half of its width.
        #expect(Collage.fillCrop(aspectRatio: 2, frame: CGSize(width: 500, height: 500))
            == CGRect(x: 0.25, y: 0, width: 0.5, height: 1))
        // A 1:2 photo filling a 2:1 frame shows the middle quarter of its height.
        #expect(Collage.fillCrop(aspectRatio: 0.5, frame: CGSize(width: 400, height: 200))
            == CGRect(x: 0, y: 0.375, width: 1, height: 0.25))
    }

    @Test func aCropIsCentredOnTheSubjectBoxAsFarAsThePhotoAllows() {
        let square = CGSize(width: 500, height: 500)
        // A 2:1 photo in a 1:1 frame shows half its width: centred on a subject whose middle is at x 0.35.
        #expect(close(Collage.fillCrop(aspectRatio: 2, frame: square,
                                       subject: CGRect(x: 0.3, y: 0.4, width: 0.1, height: 0.2)),
                      CGRect(x: 0.1, y: 0, width: 0.5, height: 1)))
        // A subject near the right edge: the crop stops at the photo's edge.
        #expect(close(Collage.fillCrop(aspectRatio: 2, frame: square,
                                       subject: CGRect(x: 0.85, y: 0.1, width: 0.1, height: 0.1)),
                      CGRect(x: 0.5, y: 0, width: 0.5, height: 1)))
        // A 1:2 photo in a 2:1 frame shows a quarter of its height, centred on a subject at y 0.8.
        #expect(close(Collage.fillCrop(aspectRatio: 0.5, frame: CGSize(width: 400, height: 200),
                                       subject: CGRect(x: 0.2, y: 0.7, width: 0.4, height: 0.2)),
                      CGRect(x: 0, y: 0.675, width: 1, height: 0.25)))
        // No subject: the centre.
        #expect(Collage.fillCrop(aspectRatio: 2, frame: square, subject: nil) == CGRect(x: 0.25, y: 0, width: 0.5, height: 1))
    }

    @Test func layoutAimsEachCropAtItsPhotosSubject() {
        let canvas = CGSize(width: 3600, height: 2400)
        var input = photos(6, featured: 2)
        input[0].aspectRatio = 3
        input[0].subject = CGRect(x: 0.05, y: 0.4, width: 0.1, height: 0.2)
        let crop = Collage.layout(input, canvas: canvas, titleCorner: .topLeft).photos[0].crop
        // The subject is at the far left, so the crop starts at the photo's left edge.
        #expect(crop.minX == 0 && crop.width < 1)
    }

    @Test(arguments: canvases)
    func everyCropFillsItsFrameWithTheFramesShape(canvas: CGSize) {
        let input = photos(9, featured: 2)
        let layout = Collage.layout(input, canvas: canvas, titleCorner: .topRight)
        let unit = CGRect(x: 0, y: 0, width: 1, height: 1)
        for (photo, placement) in zip(input, layout.photos) {
            let crop = placement.crop
            #expect(unit.insetBy(dx: -1e-9, dy: -1e-9).contains(crop))
            #expect(crop.width == 1 || crop.height == 1)
            // The shown part of the photo has the frame's aspect ratio.
            let shown = crop.width * photo.aspectRatio / crop.height
            let image = placement.imageFrame
            #expect(abs(shown - image.width / image.height) < 1e-6)
        }
    }

    @Test(arguments: canvases)
    func theSameSeedGivesTheSamePlacementsAndAnotherSeedDifferentOnes(canvas: CGSize) {
        let input = photos(10, featured: 2)
        let first = Collage.layout(input, canvas: canvas, titleCorner: .topLeft, seed: 7)
        #expect(Collage.layout(input, canvas: canvas, titleCorner: .topLeft, seed: 7) == first)
        for other in [1, 2, 8, 1_000_000] {
            #expect(Collage.layout(input, canvas: canvas, titleCorner: .topLeft, seed: other).photos != first.photos,
                    "seed \(other)")
        }
    }

    @Test(arguments: canvases, 1...20)
    func tiltedPrintsStayOnTheCanvasAndOffTheTitleCard(canvas: CGSize, count: Int) {
        let bounds = CGRect(origin: .zero, size: canvas)
        for seed in seeds {
            for corner in TitleCorner.allCases {
                let layout = Collage.layout(photos(count, featured: min(count, 2)), canvas: canvas,
                                            titleCorner: corner, seed: seed)
                for (index, placement) in layout.photos.enumerated() {
                    let drawn = outline(placement)
                    #expect(bounds.contains(drawn), "photo \(index) of \(count), seed \(seed), \(corner)")
                    #expect(!drawn.intersects(layout.titleCard), "photo \(index) of \(count), seed \(seed), \(corner)")
                }
            }
        }
    }

    @Test(arguments: canvases, 1...20)
    func noPhotoAboveNorTheTitleCardCoversAFace(canvas: CGSize, count: Int) {
        for seed in seeds {
            for corner in TitleCorner.allCases {
                let input = photosWithFaces(count, featured: min(count, 2))
                let layout = Collage.layout(input, canvas: canvas, titleCorner: corner, seed: seed)
                for (index, (photo, placement)) in zip(input, layout.photos).enumerated() {
                    let above = layout.photos.filter { $0.zIndex > placement.zIndex }
                    for face in photo.faces {
                        // A lattice of points over the face, edges included.
                        for i in 0...8 { for j in 0...8 {
                            let point = CGPoint(x: face.minX + face.width * CGFloat(i) / 8,
                                                y: face.minY + face.height * CGFloat(j) / 8)
                            guard let spot = shown(point, in: placement) else { continue }
                            #expect(!layout.titleCard.contains(spot) && !above.contains { inside(spot, $0) },
                                    "face of photo \(index) of \(count) covered, seed \(seed), \(corner)")
                        } }
                    }
                }
            }
        }
    }

    @Test(arguments: canvases, 4...20)
    func printsStillOverlapFeaturedPhotosFullOfFacesAndKeepTheirTilt(canvas: CGSize, count: Int) {
        for featured in 1...3 {
            for seed in seeds {
                for corner in TitleCorner.allCases {
                    // Featured photos packed with faces, leaving only a band around the edges free. Each
                    // featured photo takes its frame's shape, so the crop shows it whole, free band included
                    // (featured frames depend on the canvas and counts, not on the photos' shapes).
                    var input = photos(count, featured: featured)
                    let first = Collage.layout(input, canvas: canvas, titleCorner: corner, seed: seed)
                    for index in 0..<featured {
                        let image = first.photos[index].imageFrame
                        input[index].aspectRatio = image.width / image.height
                        input[index].faces = [CGRect(x: 0.15, y: 0.15, width: 0.7, height: 0.7)]
                    }
                    let layout = Collage.layout(input, canvas: canvas, titleCorner: corner, seed: seed)
                    let featuredFrames = layout.photos.prefix(featured).map(\.frame)
                    let prints = layout.photos.dropFirst(featured)
                    #expect(prints.allSatisfy { $0.rotation != 0 },
                            "an untilted print among \(count), featured \(featured), seed \(seed), \(corner)")
                    // Most prints still reach over a featured photo: at least 2% of the print.
                    let reaching = prints.filter { print in
                        featuredFrames.contains { area(print.frame.intersection($0)) > 0.02 * area(print.frame) }
                    }.count
                    #expect(2 * reaching >= prints.count,
                            "\(reaching) of \(prints.count) reach over, featured \(featured), seed \(seed), \(corner)")
                }
            }
        }
    }

    @Test(arguments: canvases, 4...20)
    func noPrintCoversMoreThanAQuarterOfAFeaturedPhoto(canvas: CGSize, count: Int) {
        for featured in 1...3 {
            for seed in seeds {
                for corner in TitleCorner.allCases {
                    let layout = Collage.layout(photos(count, featured: featured), canvas: canvas, titleCorner: corner,
                                                seed: seed)
                    for anchor in layout.photos.prefix(featured).map(\.frame) {
                        for (index, print) in layout.photos.enumerated().dropFirst(featured) {
                            let shared = print.frame.intersection(anchor)
                            #expect(shared.isNull || area(shared) <= 0.25 * area(anchor),
                                    "print \(index) of \(count), featured \(featured), seed \(seed), \(corner)")
                        }
                    }
                }
            }
        }
    }

    @Test(arguments: canvases)
    func printsShrinkAsThePhotoCountGrows(canvas: CGSize) {
        for seed in seeds {
            for corner in TitleCorner.allCases {
                let sizes = [6, 12, 20].map { count -> CGFloat in
                    let prints = Collage.layout(photos(count, featured: 2), canvas: canvas, titleCorner: corner, seed: seed)
                        .photos.dropFirst(2)
                    return prints.map { area($0.frame) }.reduce(0, +) / CGFloat(prints.count)
                }
                #expect(sizes[0] > sizes[1] && sizes[1] > sizes[2], "seed \(seed), \(corner): \(sizes)")
            }
        }
    }

    @Test(arguments: canvases, 4...20)
    func everySmallPrintOverlapsAnotherPrintOrAFeaturedPhoto(canvas: CGSize, count: Int) {
        for featured in 1...3 {
            for seed in seeds {
                for corner in TitleCorner.allCases {
                    let frames = Collage.layout(photos(count, featured: featured), canvas: canvas, titleCorner: corner,
                                                seed: seed).photos.map(\.frame)
                    for index in featured..<count {
                        // A real overlap, not a touch: at least 2% of the print.
                        let overlapped = frames.indices.contains {
                            $0 != index && area(frames[index].intersection(frames[$0])) > 0.02 * area(frames[index])
                        }
                        #expect(overlapped, "print \(index) of \(count), featured \(featured), seed \(seed), \(corner)")
                    }
                }
            }
        }
    }

    @Test(arguments: canvases)
    func threeSeedsGiveStructurallyDifferentArrangements(canvas: CGSize) {
        let shortEdge = min(canvas.width, canvas.height)
        func centre(_ r: CGRect) -> CGPoint { CGPoint(x: r.midX, y: r.midY) }
        func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }
        for corner in TitleCorner.allCases {
            let layouts = [1, 2, 3].map {
                Collage.layout(photos(10, featured: 2), canvas: canvas, titleCorner: corner, seed: $0)
            }
            for i in 0..<3 { for j in (i + 1)..<3 {
                let (a, b) = (layouts[i].photos, layouts[j].photos)
                // The featured cluster moves or changes shape, not just its tilt.
                let featuredMoved = (0..<2).contains { !close(a[$0].frame, b[$0].frame) }
                // The prints sit somewhere else around it: on average a tenth of the short edge away.
                let printsMoved = (2..<10).map { distance(centre(a[$0].frame), centre(b[$0].frame)) }
                    .reduce(0, +) / 8
                #expect(featuredMoved && printsMoved > 0.1 * shortEdge,
                        "seeds \(i + 1) and \(j + 1), \(corner): prints moved \(printsMoved)")
            } }
        }
    }

    @Test(arguments: canvases, 4...20)
    func smallPrintsTiltThreeToEightDegreesAlternatingAroundTheRing(canvas: CGSize, count: Int) {
        let degree = CGFloat.pi / 180
        for featured in 1...3 {
            for seed in seeds {
                for corner in TitleCorner.allCases {
                    let layout = Collage.layout(photos(count, featured: featured), canvas: canvas, titleCorner: corner,
                                                seed: seed)
                    // The prints in drawing order, which runs around the ring from the title card.
                    let tilts = layout.photos.dropFirst(featured).sorted { $0.zIndex < $1.zIndex }.map(\.rotation)
                    let context = "count \(count), featured \(featured), seed \(seed), \(corner): \(tilts.map { $0 / degree })"
                    #expect(tilts.allSatisfy { abs($0) >= 3 * degree - 1e-9 && abs($0) <= 8 * degree + 1e-9 }, "\(context)")
                    #expect(zip(tilts, tilts.dropFirst()).allSatisfy { $0 * $1 < 0 }, "\(context)")
                    let mean = tilts.map { abs($0) }.reduce(0, +) / CGFloat(tilts.count)
                    #expect(mean >= 4 * degree, "\(context)")
                }
            }
        }
    }

    @Test(arguments: canvases, 1...20)
    func featuredPhotosAreBarelyTiltedPrintsWithAThinnerBorder(canvas: CGSize, count: Int) {
        for featured in 1...min(3, count) {
            for seed in seeds {
                let layout = Collage.layout(photos(count, featured: featured), canvas: canvas, titleCorner: .bottomLeft,
                                            seed: seed)
                // With 1-3 photos every photo is featured.
                let all = count <= 3 ? count : featured
                let (anchors, prints) = (layout.photos.prefix(all), layout.photos.dropFirst(all))
                #expect(anchors.allSatisfy { abs($0.rotation) <= 1.5 * .pi / 180 + 1e-9 }, "count \(count), seed \(seed)")
                #expect(anchors.allSatisfy { anchor in anchor.border > 0 && prints.allSatisfy { anchor.border < $0.border } },
                        "count \(count), seed \(seed)")
            }
        }
    }

    @Test(arguments: canvases, 2...20)
    func twoOrThreeFeaturedPhotosOverlapEachOtherSlightlyAndStayTheLargest(canvas: CGSize, count: Int) {
        for featured in 2...min(3, count) {
            for seed in seeds {
                for corner in TitleCorner.allCases {
                    let layout = Collage.layout(photos(count, featured: featured), canvas: canvas, titleCorner: corner,
                                                seed: seed)
                    let all = count <= 3 ? count : featured
                    let anchors = layout.photos.prefix(all).map(\.frame)
                    let context = "count \(count), featured \(featured), seed \(seed), \(corner)"
                    for (i, frame) in anchors.enumerated() {
                        let shares = anchors.indices.filter { $0 != i }.map {
                            let shared = frame.intersection(anchors[$0])
                            return shared.isNull ? 0 : area(shared) / min(area(frame), area(anchors[$0]))
                        }
                        // A real overlap, but slight: at the corners, not stacked.
                        #expect(shares.contains { $0 > 0.005 }, "featured \(i) overlaps no other, \(context)")
                        #expect(shares.allSatisfy { $0 < 0.12 }, "featured \(i) overlaps too much \(shares), \(context)")
                    }
                    let smallest = anchors.map(area).min()!
                    #expect(layout.photos.dropFirst(all).allSatisfy { area($0.frame) < smallest }, "\(context)")
                }
            }
        }
    }

    @Test(arguments: canvases, [2, 3, 4])
    func featuredPhotosDoNotOverlapWhereTheyWouldCoverAFace(canvas: CGSize, count: Int) {
        for featured in 2...min(3, count) {
            for seed in seeds {
                for corner in TitleCorner.allCases {
                    // Faces reaching every edge of every featured photo, so no seam is face-free.
                    var input = photos(count, featured: featured)
                    for index in 0..<min(3, count) where index < featured || count <= 3 {
                        input[index].faces = [CGRect(x: 0, y: 0, width: 1, height: 1)]
                    }
                    let layout = Collage.layout(input, canvas: canvas, titleCorner: corner, seed: seed)
                    let anchors = layout.photos.prefix(count <= 3 ? count : featured)
                    for (index, placement) in anchors.enumerated() {
                        let above = anchors.filter { $0.zIndex > placement.zIndex }
                        for i in 0...16 { for j in 0...16 {
                            let point = CGPoint(x: CGFloat(i) / 16, y: CGFloat(j) / 16)
                            guard let spot = shown(point, in: placement) else { continue }
                            #expect(!above.contains { inside(spot, $0) },
                                    "featured \(index) covered, count \(count), seed \(seed), \(corner)")
                        } }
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
}
