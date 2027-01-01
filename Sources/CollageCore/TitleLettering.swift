import AppKit
import CoreGraphics
import CoreText

extension Collage {
    /// Sets the plan's title on the title card in the card's dark inks.
    static func drawTitleText(for plan: LayoutPlan, in card: CGRect, context: CGContext) {
        TitleLettering(title: plan.title, subtitle: plan.subtitle, titleInk: titleInk, subtitleInk: subtitleInk)
            .draw(in: card, context: context)
    }

    private static let titleInk = RGBColor(red: 0.16, green: 0.15, blue: 0.14)
    private static let subtitleInk = RGBColor(red: 0.33, green: 0.31, blue: 0.29)
}

/// The title card's lettering: the title in the macOS system serif and the subtitle in the system
/// sans, centred as one block in a box. Shared by the collage's title card and the reel's opening title.
struct TitleLettering {
    var title: String
    var subtitle: String
    var titleInk: RGBColor
    var subtitleInk: RGBColor

    /// Draws the block centred in `box`. Sizes are proportional to the box, so the text looks the same
    /// at every size; a long title breaks into balanced lines between phrases (`TitleLines`), and the
    /// text shrinks only when no break fits in three lines or the block is taller than the box's
    /// padding. An empty subtitle leaves the title alone, centred.
    func draw(in box: CGRect, context: CGContext) {
        guard box.width > 0, box.height > 0, !(title.isEmpty && subtitle.isEmpty) else { return }
        // Lay the text out in a box of fixed size and scale it onto the real one, so point sizes,
        // line breaks and the fonts' optical sizes are the same at every size.
        let scale = min(box.width, box.height) / Self.referenceEdge
        context.saveGState()
        defer { context.restoreGState() }
        context.translateBy(x: box.minX, y: box.minY)
        context.scaleBy(x: scale, y: scale)
        let reference = CGRect(x: 0, y: 0, width: box.width / scale, height: box.height / scale)
        let inner = reference.insetBy(dx: Self.referenceEdge * 0.1, dy: Self.referenceEdge * 0.1)

        var titleSize = inner.height * 0.4
        var block: (title: TextBlock?, subtitle: TextBlock?, gap: CGFloat, height: CGFloat)
        repeat {
            let titleFont = Self.serif(size: titleSize)
            // 1 pt spare, so wrapping never splits a line.
            let titleLines = TitleLines.balanced(title, width: Double(inner.width) - 1) {
                TextBlock.width(of: $0, font: titleFont)
            }
            let titleBlock =
                title.isEmpty
                ? nil
                : titleLines.map {
                    TextBlock($0.joined(separator: "\n"), font: titleFont, color: titleInk, width: inner.width)
                }
            let subtitleBlock =
                subtitle.isEmpty
                ? nil
                : TextBlock(
                    subtitle, font: Self.sans(size: titleSize * 0.42),
                    color: subtitleInk, width: inner.width)
            let gap = titleBlock != nil && subtitleBlock != nil ? titleSize * 0.3 : 0
            block = (titleBlock, subtitleBlock, gap, (titleBlock?.height ?? 0) + (subtitleBlock?.height ?? 0) + gap)
            let fits =
                (title.isEmpty || titleBlock != nil) && block.height <= inner.height
                && subtitleBlock?.fitsWidth ?? true
            if fits || titleSize < 1 { break }
            titleSize *= 0.92
        } while true

        var top = inner.midY + block.height / 2
        for text in [block.title, block.subtitle].compactMap({ $0 }) {
            text.draw(
                in: CGRect(x: inner.minX, y: top - text.height, width: inner.width, height: text.height),
                context: context)
            top -= text.height + block.gap
        }
    }

    /// The short edge of the box the text is laid out in before it is scaled.
    private static let referenceEdge: CGFloat = 400

    private static func serif(size: CGFloat) -> CTFont {
        let system = NSFont.systemFont(ofSize: size)
        guard let descriptor = system.fontDescriptor.withDesign(.serif),
            let font = NSFont(descriptor: descriptor, size: size)
        else { return system }
        return font
    }

    /// The subtitle's font: the system sans at medium weight. The reel's date labels use it too.
    static func sans(size: CGFloat) -> CTFont { NSFont.systemFont(ofSize: size, weight: .medium) }
}

/// Centred text wrapped between words to a width, and at every newline.
private struct TextBlock {
    let framesetter: CTFramesetter
    let height: CGFloat
    /// Whether every word fits on a line, so wrapping never has to split one.
    let fitsWidth: Bool

    init(_ text: String, font: CTFont, color: RGBColor, width: CGFloat) {
        var alignment = CTTextAlignment.center
        var wrap = CTLineBreakMode.byWordWrapping
        let style = withUnsafeBytes(of: &alignment) { alignment in
            withUnsafeBytes(of: &wrap) { wrap in
                CTParagraphStyleCreate(
                    [
                        CTParagraphStyleSetting(
                            spec: .alignment, valueSize: alignment.count, value: alignment.baseAddress!),
                        CTParagraphStyleSetting(spec: .lineBreakMode, valueSize: wrap.count, value: wrap.baseAddress!),
                    ], 2)
            }
        }
        var attributes = Self.attributes(font: font)
        attributes[.init(kCTForegroundColorAttributeName as String)] = color.cgColor
        attributes[.init(kCTParagraphStyleAttributeName as String)] = style
        framesetter = CTFramesetterCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
        let size = CTFramesetterSuggestFrameSizeWithConstraints(
            framesetter, CFRange(), nil,
            CGSize(width: width, height: .greatestFiniteMagnitude), nil)
        height = size.height.rounded(.up) + 1
        fitsWidth = text.split(whereSeparator: \.isWhitespace).allSatisfy {
            Self.width(of: String($0), font: font) <= Double(width)
        }
    }

    /// How wide `text` is set on one line in `font`.
    static func width(of text: String, font: CTFont) -> Double {
        let line = CTLineCreateWithAttributedString(
            NSAttributedString(string: text, attributes: attributes(font: font)))
        return CTLineGetTypographicBounds(line, nil, nil, nil)
    }

    private static func attributes(font: CTFont) -> [NSAttributedString.Key: Any] {
        [.init(kCTFontAttributeName as String): font]
    }

    func draw(in rect: CGRect, context: CGContext) {
        let frame = CTFramesetterCreateFrame(framesetter, CFRange(), CGPath(rect: rect, transform: nil), nil)
        CTFrameDraw(frame, context)
    }
}
