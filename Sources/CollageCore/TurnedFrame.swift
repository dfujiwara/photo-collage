import CoreGraphics

/// A rectangle turned about its centre, as a placement draws its frame: the one piece of geometry
/// that the layout's checks and its score share, so they measure a turned frame alike.
struct TurnedFrame {
    let centre: CGPoint
    /// Half the frame's width and height, in its own axes.
    let halfWidth: CGFloat, halfHeight: CGFloat
    private let cosine: CGFloat, sine: CGFloat

    init(_ frame: CGRect, rotation: CGFloat) {
        centre = CGPoint(x: frame.midX, y: frame.midY)
        (halfWidth, halfHeight) = (frame.width / 2, frame.height / 2)
        (cosine, sine) = (cos(rotation), sin(rotation))
    }

    init(_ placement: PhotoPlacement) { self.init(placement.frame, rotation: placement.rotation) }

    /// The canvas point `x` across and `y` up from the centre in the frame's own axes.
    func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        CGPoint(x: centre.x + x * cosine - y * sine, y: centre.y + x * sine + y * cosine)
    }

    /// The four corners on the canvas.
    var corners: [CGPoint] {
        [
            point(-halfWidth, -halfHeight), point(halfWidth, -halfHeight),
            point(halfWidth, halfHeight), point(-halfWidth, halfHeight),
        ]
    }

    /// The axis-aligned box round the turned frame.
    var outline: CGRect {
        // Each half-extent on the canvas is the half sides projected onto that axis.
        let (c, s) = (abs(cosine), abs(sine))
        let (x, y) = (halfWidth * c + halfHeight * s, halfWidth * s + halfHeight * c)
        return CGRect(x: centre.x - x, y: centre.y - y, width: 2 * x, height: 2 * y)
    }

    /// How far down and up `other`'s corners reach from the centre, along this frame's height.
    func heightExtent(of other: TurnedFrame) -> (low: CGFloat, high: CGFloat) {
        var (low, high) = (CGFloat.infinity, -CGFloat.infinity)
        for p in other.corners {
            let v = -(p.x - centre.x) * sine + (p.y - centre.y) * cosine
            (low, high) = (min(low, v), max(high, v))
        }
        return (low, high)
    }

    /// The axis-aligned box round these points, each turned with the frame about its centre.
    func outline(of points: [CGPoint]) -> CGRect {
        var (lowX, highX, lowY, highY) = (CGFloat.infinity, -CGFloat.infinity, CGFloat.infinity, -CGFloat.infinity)
        for p in points {
            let turned = point(p.x - centre.x, p.y - centre.y)
            (lowX, highX) = (min(lowX, turned.x), max(highX, turned.x))
            (lowY, highY) = (min(lowY, turned.y), max(highY, turned.y))
        }
        return CGRect(x: lowX, y: lowY, width: highX - lowX, height: highY - lowY)
    }

    /// The stretch of the line `start + t * direction` (t within `limit`) inside the turned frame, as
    /// its range of t; nil when the line misses it.
    func span(from start: CGPoint, _ direction: CGVector, within limit: ClosedRange<CGFloat>) -> Span? {
        let (dx, dy) = (start.x - centre.x, start.y - centre.y)
        var (low, high) = (limit.lowerBound, limit.upperBound)
        // Along the frame's own width, then its height: the line's coordinate there is `at + t * rate`,
        // which must stay within half the frame.
        func clip(_ at: CGFloat, _ rate: CGFloat, _ half: CGFloat) -> Bool {
            if abs(rate) < 1e-12 { return abs(at) <= half }
            let (a, b) = ((-half - at) / rate, (half - at) / rate)
            (low, high) = (max(low, min(a, b)), min(high, max(a, b)))
            return true
        }
        guard clip(dx * cosine + dy * sine, direction.dx * cosine + direction.dy * sine, halfWidth),
            clip(-dx * sine + dy * cosine, -direction.dx * sine + direction.dy * cosine, halfHeight),
            low < high
        else { return nil }
        return Span(low: low, high: high)
    }
}

/// A stretch of a line, from `low` to `high`.
struct Span {
    var low: CGFloat, high: CGFloat
    var length: CGFloat { high - low }
}

/// What shows of one placed photo, measured along `lines` evenly spaced lines across its turned
/// frame: on each, the exact stretches that the pieces drawn above it cover. Those lengths change
/// smoothly as a piece moves, so a draft and the full-size collage, whose geometry differs by
/// rounding, measure (almost exactly) the same share and make the same choices. The layout refuses
/// spots by it and the score rates candidates by it.
struct Showing {
    /// Fine enough that the share is within about a percent of the area's.
    private static let lines = 48
    private let frame: TurnedFrame
    private let outline: CGRect
    /// Each line's start (where it crosses the frame's middle, up its height) and its direction, along the width.
    private let starts: [CGPoint]
    private let direction: CGVector
    /// Each line's covered stretches, in order and apart from one another.
    private var covered: [[Span]]
    private var hidden: CGFloat = 0
    private let total: CGFloat

    init(_ placement: PhotoPlacement) {
        let frame = TurnedFrame(placement)
        (self.frame, outline) = (frame, frame.outline)
        let angle = placement.rotation
        direction = CGVector(dx: cos(angle), dy: sin(angle))
        let height = placement.frame.height
        starts = (0..<Self.lines).map { j in
            frame.point(0, ((CGFloat(j) + 0.5) / CGFloat(Self.lines) - 0.5) * height)
        }
        covered = Array(repeating: [], count: Self.lines)
        total = placement.frame.width * CGFloat(Self.lines)
    }

    /// The share of the photo left showing.
    var visible: CGFloat { 1 - hidden / total }

    /// Marks what `above`, drawn over the photo, covers.
    mutating func cover(_ above: TurnedFrame) {
        guard outline.intersects(above.outline) else { return }
        for j in lines(meeting: above) {
            guard let span = stretch(of: above, on: j) else { continue }
            hidden += uncovered(span, on: j)
            covered[j] = Self.joined(covered[j], span)
        }
    }

    /// Whether `above`, drawn over the photo, would hide more of it and leave less than `share` showing.
    func buried(by above: TurnedFrame, share: CGFloat = Collage.Tuning.visibleShare) -> Bool {
        guard outline.intersects(above.outline) else { return false }
        var more: CGFloat = 0
        for j in lines(meeting: above) {
            if let span = stretch(of: above, on: j) { more += uncovered(span, on: j) }
        }
        return more > 0 && hidden + more > (1 - share) * total
    }

    /// The lines that may cross `piece`: those between its lowest and highest corner, seen up this
    /// photo's height. The others miss it, so they need no span.
    private func lines(meeting piece: TurnedFrame) -> Range<Int> {
        let (low, high) = frame.heightExtent(of: piece)
        let height = 2 * frame.halfHeight
        let n = CGFloat(Self.lines)
        // Line j lies at ((j + 0.5) / n - 0.5) * height up from the centre.
        let first = max(0, Int(((low / height + 0.5) * n - 0.5).rounded(.down)))
        let last = min(Self.lines - 1, Int(((high / height + 0.5) * n - 0.5).rounded(.up)))
        return first <= last ? first..<(last + 1) : 0..<0
    }

    private func stretch(of piece: TurnedFrame, on line: Int) -> Span? {
        piece.span(from: starts[line], direction, within: -frame.halfWidth...frame.halfWidth)
    }

    /// The length of `span` not yet covered on the line.
    private func uncovered(_ span: Span, on line: Int) -> CGFloat {
        var length = span.length
        for other in covered[line] where other.high > span.low && other.low < span.high {
            length -= min(other.high, span.high) - max(other.low, span.low)
        }
        return length
    }

    /// The stretches with `span` added, overlapping ones joined, in order.
    private static func joined(_ spans: [Span], _ span: Span) -> [Span] {
        var merged = span
        var result: [Span] = []
        for other in spans {
            if other.high < merged.low || other.low > merged.high {
                result.append(other)
            } else {
                merged = Span(low: min(merged.low, other.low), high: max(merged.high, other.high))
            }
        }
        result.append(merged)
        return result.sorted { $0.low < $1.low }
    }
}
