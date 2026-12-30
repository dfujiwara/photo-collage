import CoreGraphics
import CoreText
import Foundation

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
        let text = NSAttributedString(string: label, attributes: [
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
