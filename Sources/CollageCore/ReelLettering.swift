import CoreGraphics
import CoreImage
import Foundation

/// How lettering over a reel clip fades: rising evenly from clear at the segment's start to full at
/// `fadeIn` seconds, holding until `fadeStart`, and falling evenly to clear at `fadeEnd`. Over a
/// segment shorter than `fadeEnd`, the fades and the hold shrink in proportion, so the lettering is
/// gone as the segment ends.
public struct LetteringFade: Equatable, Sendable {
    public var fadeIn: Double
    public var fadeStart: Double
    public var fadeEnd: Double

    public init(fadeIn: Double, fadeStart: Double, fadeEnd: Double) {
        self.fadeIn = fadeIn
        self.fadeStart = fadeStart
        self.fadeEnd = fadeEnd
    }

    /// The lettering's opacity, 0 to 1, `time` seconds into a segment `length` seconds long.
    func opacity(at time: Double, length: Double) -> Double {
        let scale = min(1, max(0, length) / fadeEnd)
        let shown = fadeIn * scale, start = fadeStart * scale, end = fadeEnd * scale
        guard end > start, shown > 0 else { return 0 }
        return min(1, max(0, min(time / shown, (end - time) / (end - start))))
    }
}

/// The soft dark shadow under the reel's lettering: the title's and the date labels'. Its drop and blur
/// are fractions of a length the caller gives, so each can size it to what it draws.
struct LetteringShadow {
    /// How far the shadow falls below the lettering.
    var drop: CGFloat
    var blur: CGFloat
    /// How many times the lettering and its shadow are drawn, deepening the shadow each time.
    var passes = 1

    static let color = CGColor(gray: 0, alpha: 0.65)

    /// Draws `lettering` with the shadow under it, its drop and blur scaled by `scale`.
    func draw(scaledBy scale: CGFloat, context: CGContext, _ lettering: () -> Void) {
        context.saveGState()
        defer { context.restoreGState() }
        context.setShadow(offset: CGSize(width: 0, height: -scale * drop), blur: scale * blur, color: Self.color)
        for _ in 0..<passes { lettering() }
    }
}

/// Lettering drawn once per frame size, on a transparent canvas, and kept for every frame.
final class LetteringImages: @unchecked Sendable {
    private let draw: (CGSize, CGContext) -> Void
    private let lock = NSLock()
    private var drawn: [String: CIImage] = [:]

    /// `draw` draws the lettering on a transparent canvas of the given size (bottom-left origin).
    init(draw: @escaping (CGSize, CGContext) -> Void) { self.draw = draw }

    func image(for canvas: CGSize) -> CIImage? {
        let key = "\(Int(canvas.width))x\(Int(canvas.height))"
        lock.lock()
        defer { lock.unlock() }
        if let image = drawn[key] { return image }
        guard let image = render(on: canvas) else { return nil }
        drawn[key] = image
        return image
    }

    /// An overlay drawing the lettering over each frame, faded by `fade` over the segment it is drawn over.
    func overlay(fade: LetteringFade) -> ReelOverlay {
        { frame, time, length in
            let opacity = fade.opacity(at: time, length: length)
            guard opacity > 0, let image = self.image(for: frame.extent.size) else { return frame }
            let faded = opacity >= 1 ? image : image.applyingFilter("CIColorMatrix", parameters: [
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(opacity)),
            ])
            return faded.composited(over: frame)
        }
    }

    private func render(on canvas: CGSize) -> CIImage? {
        let (width, height) = (Int(canvas.width), Int(canvas.height))
        guard width > 0, height > 0,
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        draw(canvas, context)
        return context.makeImage().map { CIImage(cgImage: $0) }
    }
}
