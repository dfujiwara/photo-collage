import CoreGraphics
import Foundation

/// Arrangements of the featured photos in the cluster area, the preferred first. Each frame has its
/// photo's shape, stretched along one axis by at most `maxStretch` to fill the area, and less when that
/// would crop out a face. The photos tuck slightly over each other's corners: the second beside the
/// first, and the third at the first's other corner on the same side (the two of them sharing that
/// side, tucked over each other where they meet), beyond the second, or at another side of the first. The
/// arrangement that fills the area best is tried at each of its corners, then with smaller tucks, and
/// last with the photos a gap apart, which is always usable.
struct FeaturedCluster {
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
        /// The share of the shorter side across the axis that the two share, at full tuck size.
        var span = tuckSpan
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
        let safe = photos.map(Collage.protectedSafeRatios)
        wider = zip(photos, safe).map { $1.upperBound / $0.aspectRatio }.min() ?? 1
        taller = zip(photos, safe).map { $0.aspectRatio / $1.lowerBound }.min() ?? 1
    }

    func arrangements(in area: CGRect, gap: CGFloat, firstCorner: Int, open: CGVector) -> [[CGRect]] {
        guard !photos.isEmpty else { return [[]] }
        func fitted(
            _ tucks: [Tuck], overlap: (CGFloat) -> CGFloat,
            span: CGFloat = Self.tuckSpan
        ) -> (frames: [CGRect], scale: CGFloat) {
            fit(Self.build(tucks, sizes: sizes, overlap: overlap, span: span), in: area)
        }
        let ranked = families(in: area)
        guard let best = ranked.first else { return [fitted([], overlap: { _ in 0 }).frames] }
        // How far a shape's photos, filling the area, weigh toward the ring's open sides: in shares of the
        // area, rounded, so a draft and the full-size collage order the corners the same.
        func towardOpen(_ tucks: [Tuck]) -> CGFloat {
            let frames = fitted(tucks, overlap: { Self.tuckDepth * $0 }).frames
            let total = frames.reduce(0) { $0 + $1.width * $1.height }
            let x = frames.reduce(0) { $0 + $1.width * $1.height * ($1.midX - area.midX) } / total / area.width
            let y = frames.reduce(0) { $0 + $1.width * $1.height * ($1.midY - area.midY) } / total / area.height
            return ((x * open.dx + y * open.dy) * 100).rounded()
        }
        // Each shape's corners, best shape first, those weighing least toward the open sides first, and
        // from `firstCorner` on. A shape leaves part of its box bare, on the side it weighs least: so the
        // bare part faces the open sides, where the band ends on either side reach into it, and the
        // photos' weight lies against the bands, balancing the prints on the far side. Smaller tucks reach
        // half as far and cover half as much of the side.
        let tucked = ranked.flatMap { family -> [[CGRect]] in
            let start = firstCorner % family.count
            let weights = family.map(towardOpen)
            let family = family.indices.sorted { (weights[$0], $0) < (weights[$1], $1) }.map { family[$0] }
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
        let group = Self.build(tucks, sizes: sizes, overlap: { Self.tuckDepth * $0 }).reduce(CGRect.null) {
            $0.union($1)
        }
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
            var meant = Set(tucks.map { [min($0.photo, $0.to), max($0.photo, $0.to)] })
            // Two photos at the two corners of one side tuck over each other where they meet.
            for a in tucks {
                for b in tucks
                where a.photo < b.photo && a.to == b.to && a.horizontal == b.horizontal
                    && a.after == b.after
                { meant.insert([a.photo, b.photo]) }
            }
            for i in rects.indices {
                for j in rects.indices where i < j && !meant.contains([i, j]) {
                    if rects[i].intersects(rects[j]) { return false }
                }
            }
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
            // Both others at the first's two corners on one side, sharing it: each takes a little more
            // than half, so they tuck over each other in the middle. At the full tuck span they would
            // overlap by most of a side, and the shape would never be used.
            { h, after, high in
                let span = Collage.Tuning.sharedSideSpan
                return [
                    Tuck(photo: 1, to: 0, horizontal: h, after: after, high: high, span: span),
                    Tuck(photo: 2, to: 0, horizontal: h, after: after, high: !high, span: span),
                ]
            },
            // A zigzag: the third beyond the second, at its other corner.
            { h, after, high in
                [
                    Tuck(photo: 1, to: 0, horizontal: h, after: after, high: high),
                    Tuck(photo: 2, to: 1, horizontal: h, after: after, high: !high),
                ]
            },
            // An L: the second beside the first, the third above or below it.
            { h, after, high in
                [
                    Tuck(photo: 1, to: 0, horizontal: h, after: after, high: high),
                    Tuck(photo: 2, to: 0, horizontal: !h, after: !high, high: !after),
                ]
            },
        ]
    }

    /// The photos' rectangles, the first at the origin and each other tucked beside its neighbour.
    /// `overlap` turns the shorter length along the axis into how far they overlap; negative sets them
    /// apart. `span` is the share of the shorter side across the axis that the two share.
    private static func build(
        _ tucks: [Tuck], sizes: [CGSize], overlap: (CGFloat) -> CGFloat,
        span: CGFloat = tuckSpan
    ) -> [CGRect] {
        var rects = sizes.map { CGRect(origin: .zero, size: $0) }
        for tuck in tucks {
            let base = rects[tuck.to]
            let size = sizes[tuck.photo]
            let (baseStart, baseLength) = tuck.horizontal ? (base.minX, base.width) : (base.minY, base.height)
            let (acrossStart, acrossLength) = tuck.horizontal ? (base.minY, base.height) : (base.minX, base.width)
            let (length, across) = tuck.horizontal ? (size.width, size.height) : (size.height, size.width)
            let into = overlap(min(baseLength, length))
            let along = tuck.after ? baseStart + baseLength - into : baseStart - length + into
            let span = span / tuckSpan * tuck.span * min(acrossLength, across)
            let side = tuck.high ? acrossStart + acrossLength - span : acrossStart - across + span
            rects[tuck.photo] =
                tuck.horizontal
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
            CGRect(
                x: origin.x + (rect.minX - group.minX) * sx, y: origin.y + (rect.minY - group.minY) * sy,
                width: rect.width * sx, height: rect.height * sy
            ).insetBy(dx: -border, dy: -border)
        }
        return (frames, scale)
    }
}
