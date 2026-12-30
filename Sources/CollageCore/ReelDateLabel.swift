import AppKit
import CoreGraphics
import CoreText

/// A date label: the short label giving a clip's date or month, drawn over that clip as written in the
/// edit file. Small light lettering with the title's soft shadow and no band, in the lower-left corner
/// of the frame, below the title's place. It fades in over the first quarter second of its clip,
/// holds, and is gone by 1.75 s, or sooner over a shorter segment, so it is gone before the clip ends.
public enum ReelDateLabel {
    /// Seconds into its clip the label has faded in, over a segment at least `fadeEnd` long.
    public static let fadeIn = 0.25
    /// Seconds into its clip the label starts to fade, over a segment at least `fadeEnd` long.
    public static let fadeStart = 1.25
    /// Seconds into its clip the label is gone, over a segment at least this long.
    public static let fadeEnd = 1.75

    /// The overlay drawing `label` over its clip, or nil when there is no text to draw. It works out
    /// its size from the frame it is given, so it suits the final reel and the preview MP4 alike.
    public static func overlay(label: String) -> ReelOverlay? {
        guard !label.isEmpty else { return nil }
        let images = LetteringImages { canvas, context in draw(label, on: canvas, context: context) }
        return images.overlay(fadeIn: fadeIn, fadeStart: fadeStart, fadeEnd: fadeEnd)
    }

    /// The lettering's size as a fraction of the frame's short edge: about a third of the title's
    /// subtitle, which is set at about 3.2% of the short edge.
    static let size: CGFloat = 0.0108
    /// The gap between the lettering and the frame's left and bottom edges, as a fraction of the short edge.
    static let margin: CGFloat = 0.05

    /// How many times the lettering and its shadow are drawn, deepening the shadow each time.
    static let shadowPasses = 3

    private static func draw(_ label: String, on canvas: CGSize, context: CGContext) {
        let short = min(canvas.width, canvas.height)
        let font = NSFont.systemFont(ofSize: short * size, weight: .medium) as CTFont
        let text = NSAttributedString(string: label, attributes: [
            .init(kCTFontAttributeName as String): font,
            .init(kCTForegroundColorAttributeName as String): CGColor(gray: 1, alpha: 1),
        ])
        let line = CTLineCreateWithAttributedString(text)
        var descent: CGFloat = 0
        CTLineGetTypographicBounds(line, nil, &descent, nil)
        // The title's shadow, scaled to the label's lettering rather than the frame so it stays close
        // around the small strokes, and laid down `shadowPasses` times so, with no band, it is dark
        // enough to set them apart from a white clip.
        let fontSize = short * size
        context.setShadow(offset: CGSize(width: 0, height: -fontSize * 0.06), blur: fontSize * 0.3,
                          color: ReelTitle.shadowColor)
        for _ in 0..<shadowPasses {
            context.textPosition = CGPoint(x: short * margin, y: short * margin + descent)
            CTLineDraw(line, context)
        }
    }
}
