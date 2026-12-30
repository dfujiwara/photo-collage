import CoreGraphics

/// How good a layout looks, from what can be measured of it: how much paper shows, how evenly the
/// page is weighted, and how much of its most hidden photo shows. Each part is a share, so a draft
/// and the full-size collage score (almost exactly) the same.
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
    /// Lines across the canvas, and across each photo, along which the score measures what is covered.
    private static let paperLines = 120
    private static let photoLines = 24

    /// Scores a layout on its canvas. Each measure runs along evenly spaced lines across the canvas,
    /// or across each photo, and takes the exact lengths that photos and the card cover on them. Those
    /// lengths change smoothly as a photo moves, so the slightly different geometry of a draft and
    /// the full-size collage gives almost the same score, never one a whole sample apart.
    public static func score(_ layout: CollageLayout, canvas: CGSize) -> LayoutScore {
        let photos = layout.photos
        let card = PhotoPlacement(frame: layout.titleCard, rotation: 0, crop: .zero, zIndex: .max)
        let pieces = photos + (layout.titleCard.isEmpty ? [] : [card])

        // The paper: covered length along each line across the canvas, and where it lies.
        var (covered, momentX, momentY) = (0.0, 0.0, 0.0)
        for j in 0..<paperLines {
            let y = (CGFloat(j) + 0.5) / CGFloat(paperLines) * canvas.height
            let spans = pieces.compactMap {
                span(of: $0, along: CGPoint(x: 0, y: y), CGVector(dx: 1, dy: 0), within: 0...canvas.width)
            }
            for (low, high) in merged(spans) {
                let length = Double(high - low)
                covered += length
                momentX += length * Double(low + high) / 2
                momentY += length * Double(y)
            }
        }
        let paper = Double(canvas.width) * Double(paperLines)
        let emptyPaper = 1 - covered / paper
        let offCentre = covered == 0 ? 0
            : hypot(momentX / covered / Double(canvas.width) - 0.5, momentY / covered / Double(canvas.height) - 0.5)

        // Each photo: the length left showing along lines across its turned frame.
        var leastVisible = 1.0
        for photo in photos {
            let above = pieces.filter { $0.zIndex > photo.zIndex }
            let frame = photo.frame
            let along = CGVector(dx: cos(photo.rotation), dy: sin(photo.rotation))
            var hidden = 0.0
            for j in 0..<photoLines {
                // The line through the frame's centre, moved up across the frame in its own axes.
                let v = ((CGFloat(j) + 0.5) / CGFloat(photoLines) - 0.5) * frame.height
                let start = CGPoint(x: frame.midX - v * along.dy, y: frame.midY + v * along.dx)
                let spans = above.compactMap {
                    span(of: $0, along: start, along, within: -frame.width / 2...frame.width / 2)
                }
                hidden += merged(spans).reduce(0) { $0 + Double($1.1 - $1.0) }
            }
            leastVisible = min(leastVisible, 1 - hidden / (Double(frame.width) * Double(photoLines)))
        }
        return LayoutScore(emptyPaper: emptyPaper, offCentre: offCentre, leastVisible: leastVisible)
    }

    /// The stretch of the line `start + t * direction` (t within `limit`) inside a placement's turned
    /// frame, as its range of t; nil when the line misses it.
    private static func span(of placement: PhotoPlacement, along start: CGPoint, _ direction: CGVector,
                             within limit: ClosedRange<CGFloat>) -> (CGFloat, CGFloat)? {
        let frame = placement.frame
        let (c, s) = (cos(placement.rotation), sin(placement.rotation))
        let (dx, dy) = (start.x - frame.midX, start.y - frame.midY)
        var (low, high) = (limit.lowerBound, limit.upperBound)
        // Along the frame's own width, then its height: the line's coordinate there is `at + t * rate`,
        // which must stay within half the frame.
        for (at, rate, half) in [(dx * c + dy * s, direction.dx * c + direction.dy * s, frame.width / 2),
                                 (-dx * s + dy * c, -direction.dx * s + direction.dy * c, frame.height / 2)] {
            if abs(rate) < 1e-12 {
                if abs(at) > half { return nil }
            } else {
                let (a, b) = ((-half - at) / rate, (half - at) / rate)
                (low, high) = (max(low, min(a, b)), min(high, max(a, b)))
            }
        }
        return low < high ? (low, high) : nil
    }

    /// Overlapping spans joined, in order.
    private static func merged(_ spans: [(CGFloat, CGFloat)]) -> [(CGFloat, CGFloat)] {
        var joined: [(CGFloat, CGFloat)] = []
        for span in spans.sorted(by: { $0.0 < $1.0 }) {
            if let last = joined.last, span.0 <= last.1 {
                joined[joined.count - 1].1 = max(last.1, span.1)
            } else {
                joined.append(span)
            }
        }
        return joined
    }
}
