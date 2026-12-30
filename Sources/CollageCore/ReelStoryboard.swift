import AppKit
import AVFoundation
import CoreGraphics
import CoreText

/// A reel draft's storyboard: one row per clip, in playing order, of the first, middle and last frames
/// of its segment, labelled with the row's number and the segment's time range. It is small, within a
/// collage draft's long edge, so the agent can look at it in place of the video.
enum ReelStoryboard {
    struct Row {
        /// The segment, in seconds of its clip.
        var start: Double
        var end: Double
        /// Where the segment plays in the preview MP4, in seconds.
        var placed: ClosedRange<Double>
    }

    /// The space around and between frames, in pixels.
    static let gap = 6
    /// The width of the label beside each row, in pixels.
    static let labelWidth = 150
    /// Frames are never taller than this, in pixels, however few the rows.
    static let tallestFrame = 240
    static let longEdge = CollageSettings.draftLongEdge

    /// The size of each frame for `rows` rows of frames shaped like `frame`: as large as fits the long
    /// edge, with the label beside the row.
    static func frameSize(rows: Int, frame: PixelSize) -> PixelSize {
        let aspect = Double(frame.width) / Double(frame.height)
        let byHeight = Double((longEdge - gap) / max(1, rows) - gap)
        let byWidth = Double(longEdge - labelWidth - 5 * gap) / 3 / aspect
        let height = max(4, Int(min(Double(tallestFrame), Double(frame.height), byHeight, byWidth)))
        return PixelSize(width: max(4, Int((Double(height) * aspect).rounded(.down))), height: height)
    }

    /// Draws the rows from the preview MP4, whose frames are `frameSize`, and writes the JPEG.
    static func write(from previewMP4: URL, rows: [Row], frameSize frame: PixelSize, to url: URL) async throws {
        let cell = frameSize(rows: rows.count, frame: frame)
        let width = labelWidth + 3 * cell.width + 5 * gap
        let height = gap + rows.count * (cell.height + gap)
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
            throw RenderError.cannotDraw
        }
        context.setFillColor(CGColor(gray: 0.12, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.interpolationQuality = .high

        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: previewMP4))
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        // Half a frame inside each end, so a frame at a cut is the segment's own.
        let inset = 0.5 / Double(ReelRender.frameRate)
        let fontSize = CGFloat(min(16, max(9, Double(cell.height) * 0.35)))

        for (index, row) in rows.enumerated() {
            // Core Graphics counts from the bottom; rows run down from the top.
            let bottom = height - (index + 1) * (cell.height + gap)
            let times = [row.placed.lowerBound + inset, (row.placed.lowerBound + row.placed.upperBound) / 2,
                         row.placed.upperBound - inset]
            for (column, time) in times.enumerated() {
                guard let frame = try? await generator.image(at: CMTime(seconds: time, preferredTimescale: 600)).image
                else { throw ReelError.exportFailed("the preview MP4's frames could not be read for the storyboard.") }
                let x = labelWidth + 2 * gap + column * (cell.width + gap)
                context.draw(frame, in: CGRect(x: x, y: bottom, width: cell.width, height: cell.height))
            }
            let label = String(format: "%d   %.2f\u{2013}%.2f s", index + 1, row.start, row.end)
            drawLabel(label, size: fontSize, in: CGRect(x: gap, y: bottom, width: labelWidth, height: cell.height),
                      context: context)
        }
        guard let image = context.makeImage() else { throw RenderError.cannotDraw }
        do {
            try JPEG.encode(image).write(to: url, options: .atomic)
        } catch {
            throw CollageError.cannotWrite(url.path)
        }
    }

    /// One line of light text, centred vertically in `box` and shrunk to fit its width.
    private static func drawLabel(_ text: String, size: CGFloat, in box: CGRect, context: CGContext) {
        func line(_ size: CGFloat) -> CTLine {
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: .medium),
                .foregroundColor: CGColor(gray: 0.95, alpha: 1),
            ]
            return CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
        }
        var drawn = line(size)
        let fits = box.width - CGFloat(gap)
        let natural = CTLineGetTypographicBounds(drawn, nil, nil, nil)
        if natural > fits { drawn = line(size * fits / natural) }
        var ascent: CGFloat = 0, descent: CGFloat = 0
        CTLineGetTypographicBounds(drawn, &ascent, &descent, nil)
        context.textPosition = CGPoint(x: box.minX, y: box.midY - (ascent - descent) / 2)
        CTLineDraw(drawn, context)
    }
}
