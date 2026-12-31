import CoreGraphics
import Foundation

extension Array where Element == [CGPoint] {
    /// The points in order of their place in each list: every list's first, then every list's second.
    func transposed() -> [CGPoint] {
        (0..<(map(\.count).max() ?? 0)).flatMap { i in compactMap { i < $0.count ? $0[i] : nil } }
    }
}

extension CGRect {
    /// This frame, shrunk about its centre only as far as needed so that turned by `angle` it lies
    /// inside the original grown by `slack` on every side. The photo inside the border shrinks and the
    /// border keeps its width, so the photo keeps its shape.
    func shrunk(toHoldTilt angle: CGFloat, slack: CGFloat, border: CGFloat) -> CGRect {
        let (c, s) = (abs(cos(angle)), abs(sin(angle)))
        let image = insetBy(dx: border, dy: border)
        let k = Swift.min(1, (width + 2 * slack - 2 * border * (c + s)) / (image.width * c + image.height * s),
                          (height + 2 * slack - 2 * border * (c + s)) / (image.width * s + image.height * c))
        return scaled(by: k, border: border)
    }

    /// This frame, grown about its centre only as far as needed for its shorter side to be at least
    /// `side`. The photo inside the border grows and the border keeps its width, so the photo keeps
    /// its shape.
    func grown(toShortSide side: CGFloat, border: CGFloat) -> CGRect {
        let short = Swift.min(width, height)
        guard short < side, short > 2 * border else { return self }
        return scaled(by: (side - 2 * border) / (short - 2 * border), border: border)
    }

    /// This frame scaled about its centre by `k`. The photo inside the border scales and the border
    /// keeps its width, so the photo keeps its shape.
    func scaled(by k: CGFloat, border: CGFloat) -> CGRect {
        let image = insetBy(dx: border, dy: border)
        return image.insetBy(dx: image.width * (1 - k) / 2, dy: image.height * (1 - k) / 2)
            .insetBy(dx: -border, dy: -border)
    }

    /// This rectangle, shrunk about its centre to at most `area`.
    func shrunk(toArea area: CGFloat) -> CGRect {
        let current = width * height
        guard current > area, current > 0 else { return self }
        let k = (area / current).squareRoot()
        return insetBy(dx: width * (1 - k) / 2, dy: height * (1 - k) / 2)
    }

    /// This frame reshaped about its centre, keeping the area inside its border, so that area's
    /// shape (width over height) lies in `ratios`; then shrunk and moved as needed to lie within `limit`.
    func reshaped(toImageRatioIn ratios: ClosedRange<CGFloat>, border: CGFloat,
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
    func moved(outOf area: CGRect, within limit: CGRect) -> CGRect {
        guard intersects(area) else { return self }
        let dx = midX < area.midX ? area.minX - maxX : area.maxX - minX
        let dy = midY < area.midY ? area.minY - maxY : area.maxY - minY
        let moved = abs(dx) < abs(dy) ? offsetBy(dx: dx, dy: 0) : offsetBy(dx: 0, dy: dy)
        return moved.offsetBy(dx: Swift.max(limit.minX - moved.minX, Swift.min(0, limit.maxX - moved.maxX)),
                              dy: Swift.max(limit.minY - moved.minY, Swift.min(0, limit.maxY - moved.maxY)))
    }
}
