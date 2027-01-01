import CoreGraphics
import CoreImage
import CoreText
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
        let shown = fadeIn * scale
        let start = fadeStart * scale
        let end = fadeEnd * scale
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
            let faded =
                opacity >= 1
                ? image
                : image.applyingFilter(
                    "CIColorMatrix",
                    parameters: [
                        "inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(opacity))
                    ])
            return faded.composited(over: frame)
        }
    }

    private func render(on canvas: CGSize) -> CIImage? {
        let (width, height) = (Int(canvas.width), Int(canvas.height))
        guard width > 0, height > 0,
            let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        draw(canvas, context)
        return context.makeImage().map { CIImage(cgImage: $0) }
    }
}

/// The reel's opening title: the title and subtitle in the collage title card's lettering, light with
/// a soft shadow, in the lower part of the frame over the first clip. A soft dark band behind it,
/// strongest at the lettering and fading to nothing above and below, keeps it readable over bright
/// clips such as snow, sand or sky. Title and band fade in together over the first quarter second,
/// hold until two seconds in, then fade out together, and are always gone before the first clip ends.
public enum ReelTitle {
    /// The title's fade: in by 0.25 s into the reel, out from 2 s, gone by 2.75 s, over an opening
    /// clip at least that long.
    public static let fade = LetteringFade(fadeIn: 0.25, fadeStart: 2.0, fadeEnd: 2.75)

    /// The opening clip's overlay drawing the title, or nil when there is no title or subtitle to draw.
    /// It works out its size from the frame it is given, so it suits the final reel and the smaller
    /// preview MP4 alike.
    public static func overlay(title: String, subtitle: String) -> ReelOverlay? {
        guard !(title.isEmpty && subtitle.isEmpty) else { return nil }
        let lettering = TitleLettering(title: title, subtitle: subtitle, titleInk: .white, subtitleInk: subtitleInk)
        let images = LetteringImages { canvas, context in
            drawBand(on: canvas, context: context)
            let short = min(canvas.width, canvas.height)
            shadow.draw(scaledBy: short, context: context) {
                lettering.draw(in: box(in: canvas), context: context)
            }
        }
        // The opening clip's segment starts the reel, so its time is the reel's.
        return images.overlay(fade: fade)
    }

    /// The subtitle's light grey, a little softer than the title's white. The date labels use it too.
    static let subtitleInk = RGBColor(red: 0.93, green: 0.93, blue: 0.93)

    /// The soft shadow under the lettering, sized to the frame's short edge.
    static let shadow = LetteringShadow(drop: 0.003, blur: 0.015)

    /// Where the lettering sits on a canvas (bottom-left origin): a band across the frame centred a
    /// little over a fifth of the way up, as tall as a quarter of the short edge.
    static func box(in canvas: CGSize) -> CGRect {
        let short = min(canvas.width, canvas.height)
        let size = CGSize(width: canvas.width * 0.84, height: short * 0.24)
        return CGRect(
            x: (canvas.width - size.width) / 2, y: canvas.height * 0.22 - size.height / 2,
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

extension ReelTitle {
    fileprivate static func drawBand(on canvas: CGSize, context: CGContext) {
        let box = box(in: canvas)
        let band = band(in: canvas)
        let span = band.top - band.bottom
        guard span > 0 else { return }
        // Eased in and out (smoothstep) between clear at the band's ends and full shade at the box's,
        // so neither end of the ramp shows as a line.
        let below = (box.minY - band.bottom) / span
        let above = (band.top - box.maxY) / span
        let steps = 12
        var locations: [CGFloat] = []
        var colors: [CGColor] = []
        func stop(_ location: CGFloat, _ share: CGFloat) {
            locations.append(location)
            colors.append(CGColor(gray: 0, alpha: bandStrength * share * share * (3 - 2 * share)))
        }
        for step in 0...steps {
            let t = CGFloat(step) / CGFloat(steps)
            stop(below * t, t)
        }
        for step in 0...steps {
            let t = CGFloat(step) / CGFloat(steps)
            stop(1 - above + above * t, 1 - t)
        }
        guard
            let gradient = CGGradient(
                colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                colors: colors as CFArray, locations: locations)
        else { return }
        context.drawLinearGradient(
            gradient, start: CGPoint(x: 0, y: band.bottom), end: CGPoint(x: 0, y: band.top),
            options: [])
    }
}

/// A date label: the short label giving a clip's date or month, drawn over that clip as written in the
/// edit file. Small lettering in the subtitle's font and light grey, with the title's soft shadow and
/// no band, in the lower-left corner of the frame, below the title's place. It fades in over the first quarter second of its clip,
/// holds, and is gone by 1.75 s, or sooner over a shorter segment, so it is gone before the clip ends.
public enum ReelDateLabel {
    /// The label's fade: in by 0.25 s into its clip, out from 1.25 s, gone by 1.75 s, over a segment
    /// at least that long.
    public static let fade = LetteringFade(fadeIn: 0.25, fadeStart: 1.25, fadeEnd: 1.75)

    /// The overlay drawing `label` over its clip, or nil when there is no text to draw. It works out
    /// its size from the frame it is given, so it suits the final reel and the preview MP4 alike.
    public static func overlay(label: String) -> ReelOverlay? {
        guard !label.isEmpty else { return nil }
        let images = LetteringImages { canvas, context in draw(label, on: canvas, context: context) }
        return images.overlay(fade: fade)
    }

    /// The lettering's size as a fraction of the frame's short edge: about a third of the title's
    /// subtitle, which is set at about 3.2% of the short edge.
    static let size: CGFloat = 0.0108
    /// The gap between the lettering and the frame's left and bottom edges, as a fraction of the short edge.
    static let margin: CGFloat = 0.05

    /// The title's shadow, scaled to the label's lettering rather than the frame so it stays close
    /// around the small strokes, and laid down three times so, with no band, it is dark enough to set
    /// them apart from a white clip.
    static let shadow = LetteringShadow(drop: 0.06, blur: 0.3, passes: 3)

    private static func draw(_ label: String, on canvas: CGSize, context: CGContext) {
        let short = min(canvas.width, canvas.height)
        // The title's subtitle's font and ink.
        let text = NSAttributedString(
            string: label,
            attributes: [
                .init(kCTFontAttributeName as String): TitleLettering.sans(size: short * size),
                .init(kCTForegroundColorAttributeName as String): ReelTitle.subtitleInk.cgColor,
            ])
        let line = CTLineCreateWithAttributedString(text)
        var descent: CGFloat = 0
        CTLineGetTypographicBounds(line, nil, &descent, nil)
        shadow.draw(scaledBy: short * size, context: context) {
            context.textPosition = CGPoint(x: short * margin, y: short * margin + descent)
            CTLineDraw(line, context)
        }
    }
}
