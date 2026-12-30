import CoreGraphics

/// How good a layout looks, from what can be measured of it: how much paper shows, how evenly the
/// page is weighted, and how much of its most hidden photo shows. Each part is a share, so a draft
/// and the full-size collage score the same.
public struct LayoutScore: Equatable, Sendable {
    /// The share of the canvas that no photo nor the title card covers.
    public var emptyPaper: Double
    /// How far the centre of the covered area lies from the canvas's centre: the distance in shares
    /// of the canvas's width and height, so 0 is a page weighted evenly.
    public var offCentre: Double
    /// The least share of any photo that the photos drawn above it and the title card leave showing;
    /// 1 with no photos.
    public var leastVisible: Double

    /// Higher is better: less empty paper, a page nearer balance and a more visible most-hidden photo,
    /// weighed by `Collage.Tuning`'s score weights.
    public var value: Double {
        Collage.Tuning.leastVisibleWeight * leastVisible - Collage.Tuning.emptyPaperWeight * emptyPaper
            - Collage.Tuning.offCentreWeight * offCentre
    }
}

extension Collage {
    /// Points across the canvas's short edge at which the paper is sampled.
    private static let paperLattice = 60
    /// Points across each side of a photo at which its visible share is sampled.
    private static let photoLattice = 20

    /// Scores a layout on its canvas. Every measure samples the canvas, or each photo, at a lattice of
    /// points; the loops are plain, since the layout scores several candidates for every seed.
    public static func score(_ layout: CollageLayout, canvas: CGSize) -> LayoutScore {
        let photos = layout.photos
        let outlines = photos.map(outline(of:))
        let card = layout.titleCard
        func covered(_ point: CGPoint, by index: Int) -> Bool {
            outlines[index].contains(point) && inside(point, photos[index])
        }

        let short = min(canvas.width, canvas.height)
        let across = max(1, Int((CGFloat(paperLattice) * canvas.width / short).rounded()))
        let up = max(1, Int((CGFloat(paperLattice) * canvas.height / short).rounded()))
        var (filled, sumI, sumJ) = (0, 0, 0)
        var i = 0
        while i < across {
            var j = 0
            while j < up {
                let point = CGPoint(x: (CGFloat(i) + 0.5) / CGFloat(across) * canvas.width,
                                    y: (CGFloat(j) + 0.5) / CGFloat(up) * canvas.height)
                var hit = card.contains(point)
                var k = 0
                while !hit && k < photos.count {
                    hit = covered(point, by: k)
                    k += 1
                }
                if hit { (filled, sumI, sumJ) = (filled + 1, sumI + i, sumJ + j) }
                j += 1
            }
            i += 1
        }
        let emptyPaper = 1 - Double(filled) / Double(across * up)
        // The covered area's centre, in shares of the canvas from its centre: lattice indices are
        // whole numbers, so this is the same at any canvas size.
        let offCentre = filled == 0 ? 0
            : hypot((Double(sumI) / Double(filled) + 0.5) / Double(across) - 0.5,
                    (Double(sumJ) / Double(filled) + 0.5) / Double(up) - 0.5)

        var leastVisible = 1.0
        for (index, photo) in photos.enumerated() {
            let above = photos.indices.filter { photos[$0].zIndex > photo.zIndex && outlines[$0].intersects(outlines[index]) }
            let frame = photo.frame, n = photoLattice
            let (c, s) = (cos(photo.rotation), sin(photo.rotation))
            var shown = 0
            var i = 0
            while i < n {
                let x = (CGFloat(i) + 0.5) / CGFloat(n) * frame.width - frame.width / 2
                var j = 0
                while j < n {
                    let y = (CGFloat(j) + 0.5) / CGFloat(n) * frame.height - frame.height / 2
                    let point = CGPoint(x: frame.midX + x * c - y * s, y: frame.midY + x * s + y * c)
                    var hidden = card.contains(point)
                    var k = 0
                    while !hidden && k < above.count {
                        hidden = covered(point, by: above[k])
                        k += 1
                    }
                    if !hidden { shown += 1 }
                    j += 1
                }
                i += 1
            }
            leastVisible = min(leastVisible, Double(shown) / Double(n * n))
        }
        return LayoutScore(emptyPaper: emptyPaper, offCentre: offCentre, leastVisible: leastVisible)
    }

    /// Whether a canvas point lies inside a placement's turned frame.
    private static func inside(_ point: CGPoint, _ placement: PhotoPlacement) -> Bool {
        let frame = placement.frame
        let (c, s) = (cos(placement.rotation), sin(placement.rotation))
        let (dx, dy) = (point.x - frame.midX, point.y - frame.midY)
        return abs(dx * c + dy * s) <= frame.width / 2 && abs(-dx * s + dy * c) <= frame.height / 2
    }
}
