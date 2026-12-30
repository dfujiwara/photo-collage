import CoreGraphics
import CoreImage
import Foundation

/// The reel's opening title: the title and subtitle in the collage title card's lettering, light with
/// a soft shadow, in the lower part of the frame over the first clip. A soft dark band behind it,
/// strongest at the lettering and fading to nothing above and below, keeps it readable over bright
/// clips such as snow, sand or sky. Title and band fade in together over the first quarter second,
/// hold until two seconds in, then fade out together, and are always gone before the first clip ends.
public enum ReelTitle {
    /// Seconds into the reel the title has faded in, over an opening clip at least `fadeEnd` long.
    public static let fadeIn = 0.25
    /// Seconds into the reel the title starts to fade, over an opening clip at least `fadeEnd` long.
    public static let fadeStart = 2.0
    /// Seconds into the reel the title is gone, over an opening clip at least this long.
    public static let fadeEnd = 2.75

    /// The opening clip's overlay drawing the title, or nil when there is no title or subtitle to draw.
    /// It works out its size from the frame it is given, so it suits the final reel and the smaller
    /// preview MP4 alike.
    public static func overlay(title: String, subtitle: String) -> ReelOverlay? {
        guard !(title.isEmpty && subtitle.isEmpty) else { return nil }
        let lettering = TitleLettering(title: title, subtitle: subtitle, titleInk: .white,
                                       subtitleInk: RGBColor(red: 0.93, green: 0.93, blue: 0.93))
        let images = LetteringImages { canvas, context in
            drawBand(on: canvas, context: context)
            let short = min(canvas.width, canvas.height)
            context.setShadow(offset: CGSize(width: 0, height: -short * 0.003), blur: short * 0.015,
                              color: shadowColor)
            lettering.draw(in: box(in: canvas), context: context)
        }
        // The opening clip's segment starts the reel, so its time is the reel's.
        return images.overlay(fadeIn: fadeIn, fadeStart: fadeStart, fadeEnd: fadeEnd)
    }

    /// The soft shadow under the title's lettering, and under a date label's.
    static let shadowColor = CGColor(gray: 0, alpha: 0.65)

    /// Rising evenly from 0 at the start to 1 at `fadeIn`, 1 until the fade out starts at `fadeStart`,
    /// and falling evenly to 0 at `fadeEnd`. Over a segment shorter than `fadeEnd`, the fades and the
    /// hold shrink in proportion, so the lettering is gone as the segment ends.
    static func opacity(at time: Double, length: Double, fadeIn: Double, fadeStart: Double,
                        fadeEnd: Double) -> Double {
        let scale = min(1, max(0, length) / fadeEnd)
        let shown = fadeIn * scale, start = fadeStart * scale, end = fadeEnd * scale
        guard end > start, shown > 0 else { return 0 }
        return min(1, max(0, min(time / shown, (end - time) / (end - start))))
    }

    /// Where the lettering sits on a canvas (bottom-left origin): a band across the frame centred a
    /// little over a fifth of the way up, as tall as a quarter of the short edge.
    static func box(in canvas: CGSize) -> CGRect {
        let short = min(canvas.width, canvas.height)
        let size = CGSize(width: canvas.width * 0.84, height: short * 0.24)
        return CGRect(x: (canvas.width - size.width) / 2, y: canvas.height * 0.22 - size.height / 2,
                      width: size.width, height: size.height)
    }

    /// The band behind the lettering: the full width of the frame, from `bandReach` lettering boxes
    /// below the box to as far above it, black at `bandStrength` across the box and easing to clear at its ends.
    static func band(in canvas: CGSize) -> (bottom: CGFloat, top: CGFloat) {
        let box = box(in: canvas)
        return (box.minY - box.height * bandReach, box.maxY + box.height * bandReach)
    }

    /// How far the band reaches past the lettering box, in box heights, so its edges are too gradual to see.
    static let bandReach: CGFloat = 0.9
    /// How dark the band is behind the lettering: a soft, low-contrast shade that takes a white clip
    /// to about 80% white, just enough to set the white strokes apart from it, so it reads as shade
    /// over the video rather than a box on it.
    static let bandStrength: CGFloat = 0.45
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

    /// An overlay drawing the lettering over each frame, fading as `ReelTitle.opacity` says over the
    /// segment it is drawn over.
    func overlay(fadeIn: Double, fadeStart: Double, fadeEnd: Double) -> ReelOverlay {
        { frame, time, length in
            let opacity = ReelTitle.opacity(at: time, length: length, fadeIn: fadeIn, fadeStart: fadeStart,
                                            fadeEnd: fadeEnd)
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

extension ReelTitle {
    fileprivate static func drawBand(on canvas: CGSize, context: CGContext) {
        let box = box(in: canvas), band = band(in: canvas)
        let span = band.top - band.bottom
        guard span > 0 else { return }
        // Eased in and out (smoothstep) between clear at the band's ends and full shade at the box's,
        // so neither end of the ramp shows as a line.
        let below = (box.minY - band.bottom) / span, above = (band.top - box.maxY) / span
        let steps = 12
        var locations: [CGFloat] = [], colors: [CGColor] = []
        func stop(_ location: CGFloat, _ share: CGFloat) {
            locations.append(location)
            colors.append(CGColor(gray: 0, alpha: bandStrength * share * share * (3 - 2 * share)))
        }
        for step in 0...steps { let t = CGFloat(step) / CGFloat(steps); stop(below * t, t) }
        for step in 0...steps { let t = CGFloat(step) / CGFloat(steps); stop(1 - above + above * t, 1 - t) }
        guard let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                                        colors: colors as CFArray, locations: locations) else { return }
        context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: band.bottom), end: CGPoint(x: 0, y: band.top),
                                   options: [])
    }
}
