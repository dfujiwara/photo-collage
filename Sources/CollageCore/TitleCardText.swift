import AppKit
import CoreGraphics
import CoreText

extension Collage {
    /// Sets the plan's title in the macOS system serif and the subtitle in the system sans, centred as one
    /// block on the card. Sizes are proportional to the card, so the text looks the same at every
    /// print size; a long title wraps between words and shrinks until the block fits inside the
    /// card's padding. An empty subtitle leaves the title alone, centred.
    static func drawTitleText(for plan: LayoutPlan, in card: CGRect, context: CGContext) {
        let (title, subtitle) = (plan.title, plan.subtitle)
        guard card.width > 0, card.height > 0, !(title.isEmpty && subtitle.isEmpty) else { return }
        // Lay the text out on a card of fixed size and scale it onto the real one, so point sizes,
        // line breaks and the fonts' optical sizes are the same at every print size.
        let scale = min(card.width, card.height) / referenceCardEdge
        context.saveGState()
        defer { context.restoreGState() }
        context.translateBy(x: card.minX, y: card.minY)
        context.scaleBy(x: scale, y: scale)
        let reference = CGRect(x: 0, y: 0, width: card.width / scale, height: card.height / scale)
        let inner = reference.insetBy(dx: referenceCardEdge * 0.1, dy: referenceCardEdge * 0.1)

        var titleSize = inner.height * 0.4
        var block: (title: TextBlock?, subtitle: TextBlock?, gap: CGFloat, height: CGFloat)
        repeat {
            let titleBlock = title.isEmpty ? nil : TextBlock(title, font: serif(size: titleSize),
                                                             color: titleInk, width: inner.width)
            let subtitleBlock = subtitle.isEmpty ? nil : TextBlock(subtitle, font: sans(size: titleSize * 0.42),
                                                                   color: subtitleInk, width: inner.width)
            let gap = titleBlock != nil && subtitleBlock != nil ? titleSize * 0.3 : 0
            block = (titleBlock, subtitleBlock, gap, (titleBlock?.height ?? 0) + (subtitleBlock?.height ?? 0) + gap)
            let fits = block.height <= inner.height && [titleBlock, subtitleBlock].allSatisfy { $0?.fitsWidth ?? true }
            if fits || titleSize < 1 { break }
            titleSize *= 0.92
        } while true

        var top = inner.midY + block.height / 2
        for text in [block.title, block.subtitle].compactMap({ $0 }) {
            text.draw(in: CGRect(x: inner.minX, y: top - text.height, width: inner.width, height: text.height),
                      context: context)
            top -= text.height + block.gap
        }
    }

    private static let titleInk = RGBColor(red: 0.16, green: 0.15, blue: 0.14)
    private static let subtitleInk = RGBColor(red: 0.33, green: 0.31, blue: 0.29)

    /// The short edge of the card the text is laid out on before it is scaled.
    private static let referenceCardEdge: CGFloat = 400

    private static func serif(size: CGFloat) -> CTFont {
        let system = NSFont.systemFont(ofSize: size)
        guard let descriptor = system.fontDescriptor.withDesign(.serif),
              let font = NSFont(descriptor: descriptor, size: size) else { return system }
        return font
    }

    private static func sans(size: CGFloat) -> CTFont { NSFont.systemFont(ofSize: size, weight: .medium) }
}

/// Centred text wrapped between words to a width.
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
                CTParagraphStyleCreate([
                    CTParagraphStyleSetting(spec: .alignment, valueSize: alignment.count, value: alignment.baseAddress!),
                    CTParagraphStyleSetting(spec: .lineBreakMode, valueSize: wrap.count, value: wrap.baseAddress!),
                ], 2)
            }
        }
        let attributes: [NSAttributedString.Key: Any] = [
            .init(kCTFontAttributeName as String): font,
            .init(kCTForegroundColorAttributeName as String): color.cgColor,
            .init(kCTParagraphStyleAttributeName as String): style,
        ]
        framesetter = CTFramesetterCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
        let size = CTFramesetterSuggestFrameSizeWithConstraints(framesetter, CFRange(), nil,
                                                                 CGSize(width: width, height: .greatestFiniteMagnitude), nil)
        height = size.height.rounded(.up) + 1
        fitsWidth = text.split(whereSeparator: \.isWhitespace).allSatisfy { word in
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: String(word), attributes: attributes))
            return CTLineGetTypographicBounds(line, nil, nil, nil) <= Double(width)
        }
    }

    func draw(in rect: CGRect, context: CGContext) {
        let frame = CTFramesetterCreateFrame(framesetter, CFRange(), CGPath(rect: rect, transform: nil), nil)
        CTFrameDraw(frame, context)
    }
}
