import CoreGraphics

/// How good a layout looks, from what can be measured of it: how much paper shows, how evenly the
/// page is weighted, how much of its most hidden photo shows, and whether any photo sits alone or
/// any prints line up. Each part is a share, or a count of shapes far from any threshold where a
/// draft's and the full-size collage's rounding differ, so the two score (almost exactly) the same.
public struct LayoutScore: Equatable, Sendable {
    /// The share of the canvas that no photo nor the title card covers.
    public var emptyPaper: Double
    /// How far the centre of the covered area lies from the canvas's centre: the distance in shares
    /// of the canvas's width and height, so 0 is a page weighted evenly.
    public var offCentre: Double
    /// The least share of any photo that the photos drawn above it and the title card leave showing;
    /// 1 with no photos.
    public var leastVisible: Double
    /// How many photos share less than `Collage.leastShared` of their own area with any other photo:
    /// flat on the paper by themselves, which only a fallback leaves a print.
    public var alone: Int
    /// How many runs of three or more photos, one after another in drawing order (round the ring)
    /// along the same canvas side, have centres lined up across that side within
    /// `Collage.leastStagger` of their mean depth: a strip, not a ring of prints in and out.
    public var straightRuns: Int

    /// Higher is better: less empty paper, a page nearer balance, a more visible most-hidden photo, and
    /// no photo alone nor prints in a strip, weighed by `Collage.Tuning`'s score weights. A photo alone
    /// or a strip outweighs any difference the shares make between candidates.
    public var value: Double {
        Collage.Tuning.leastVisibleWeight * leastVisible - Collage.Tuning.emptyPaperWeight * emptyPaper
            - Collage.Tuning.offCentreWeight * offCentre
            - Collage.Tuning.aloneWeight * Double(alone) - Collage.Tuning.straightRunWeight * Double(straightRuns)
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
        let offCentre =
            covered == 0
            ? 0
            : hypot(momentX / covered / Double(canvas.width) - 0.5, momentY / covered / Double(canvas.height) - 0.5)

        // Each photo: the share left showing by the photos above it and the card.
        var leastVisible = 1.0
        for photo in photos {
            var showing = Showing(photo)
            for (other, piece) in zip(photos, pieces) where other.zIndex > photo.zIndex { showing.cover(piece) }
            if let card { showing.cover(card) }
            leastVisible = min(leastVisible, Double(showing.visible))
        }
        let frames = photos.map(\.frame)
        let alone = frames.indices.filter { index in
            !frames.indices.contains { other in
                guard other != index else { return false }
                let shared = frames[index].intersection(frames[other])
                return !shared.isNull
                    && shared.width * shared.height > leastShared * frames[index].width * frames[index].height
            }
        }.count
        return LayoutScore(
            emptyPaper: emptyPaper, offCentre: offCentre, leastVisible: leastVisible, alone: alone,
            straightRuns: straightRuns(photos, canvas: canvas))
    }

    /// The least of its own area a photo must share with another not to count as alone: more than a
    /// brush of the borders.
    static let leastShared: CGFloat = 0.03
    /// How far apart across their side the centres of three photos in a row must lie, as a share of
    /// their mean depth across it, not to count as lined up.
    static let leastStagger: CGFloat = 0.1

    /// The runs of three or more photos in drawing order along one canvas side lined up across it.
    /// Each photo counts toward the side its centre lies nearest, in shares of the canvas across that
    /// side, so a print near a corner of a tall page counts toward the band it sits in.
    private static func straightRuns(_ photos: [PhotoPlacement], canvas: CGSize) -> Int {
        let frames = photos.sorted { $0.zIndex < $1.zIndex }.map(\.frame)
        // Clockwise from the top: 0 top, 1 right, 2 bottom, 3 left.
        let sides = frames.map { f in
            let distances = [
                (canvas.height - f.midY) / canvas.height, (canvas.width - f.midX) / canvas.width,
                f.midY / canvas.height, f.midX / canvas.width,
            ]
            return distances.indices.min { distances[$0] < distances[$1] }!
        }
        var (runs, start) = (0, 0)
        while start < frames.count {
            var end = start
            while end + 1 < frames.count && sides[end + 1] == sides[start] { end += 1 }
            if end - start >= 2 {
                let run = frames[start...end]
                let alongX = sides[start].isMultiple(of: 2)
                let across = run.map { alongX ? $0.midY : $0.midX }
                let depth = run.map { alongX ? $0.height : $0.width }.reduce(0, +) / CGFloat(run.count)
                if across.max()! - across.min()! < leastStagger * depth { runs += 1 }
            }
            start = end + 1
        }
        return runs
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
