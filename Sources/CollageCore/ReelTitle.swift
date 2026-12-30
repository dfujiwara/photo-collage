import CoreGraphics
import CoreImage
import Foundation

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
