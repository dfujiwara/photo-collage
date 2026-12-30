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
    /// Lines across the canvas along which the score measures what is covered.
    private static let paperLines = 120

    /// Scores a layout on its canvas. Each measure runs along evenly spaced lines across the canvas,
    /// or across each photo (`Showing`, the same measure the layout keeps every photo visible by), and
    /// takes the exact lengths that photos and the card cover on them. Those lengths change smoothly as
    /// a photo moves, so the slightly different geometry of a draft and the full-size collage gives
    /// almost the same score, never one a whole sample apart.
    public static func score(_ layout: CollageLayout, canvas: CGSize) -> LayoutScore {
        let photos = layout.photos
        let card = layout.titleCard.isEmpty ? nil : TurnedFrame(layout.titleCard, rotation: 0)
        let pieces = photos.map(TurnedFrame.init) + (card.map { [$0] } ?? [])

        // The paper: covered length along each line across the canvas, and where it lies.
        var (covered, momentX, momentY) = (0.0, 0.0, 0.0)
        for j in 0..<paperLines {
            let y = (CGFloat(j) + 0.5) / CGFloat(paperLines) * canvas.height
            let spans = pieces.compactMap {
                $0.span(from: CGPoint(x: 0, y: y), CGVector(dx: 1, dy: 0), within: 0...canvas.width)
            }
            for span in merged(spans) {
                let length = Double(span.length)
                covered += length
                momentX += length * Double(span.low + span.high) / 2
                momentY += length * Double(y)
            }
        }
        let paper = Double(canvas.width) * Double(paperLines)
        let emptyPaper = 1 - covered / paper
        let offCentre = covered == 0 ? 0
            : hypot(momentX / covered / Double(canvas.width) - 0.5, momentY / covered / Double(canvas.height) - 0.5)

        // Each photo: the share left showing by the photos above it and the card.
        var leastVisible = 1.0
        for photo in photos {
            var showing = Showing(photo)
            for (other, piece) in zip(photos, pieces) where other.zIndex > photo.zIndex { showing.cover(piece) }
            if let card { showing.cover(card) }
            leastVisible = min(leastVisible, Double(showing.visible))
        }
        return LayoutScore(emptyPaper: emptyPaper, offCentre: offCentre, leastVisible: leastVisible)
    }

    /// Overlapping spans joined, in order.
    private static func merged(_ spans: [Span]) -> [Span] {
        var joined: [Span] = []
        for span in spans.sorted(by: { $0.low < $1.low }) {
            if let last = joined.last, span.low <= last.high {
                joined[joined.count - 1].high = max(last.high, span.high)
            } else {
                joined.append(span)
            }
        }
        return joined
    }
}
