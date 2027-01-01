import AVFoundation
import AppKit
import CoreGraphics
import CoreText

/// A reel draft's storyboard: one row per clip, in playing order, of the first, middle and last frames
/// of its segment, labelled with the row's number, the segment's time range and any date label. It is small, within a
/// collage draft's long edge, so the agent can look at it in place of the video; many rows are set in
/// columns so their frames stay large enough to judge.
enum ReelStoryboard {
    struct Row {
        /// The segment, in seconds of its clip.
        var start: Double
        var end: Double
        /// Where the segment plays in the preview MP4, in seconds.
        var placed: ClosedRange<Double>
        /// The clip's date label, if it has one.
        var label: String? = nil
        /// The reel's end fade, on the row of the clip that ends the reel; nil on every other.
        var endFade: ReelEndFade? = nil
    }

    /// The space around and between frames, in pixels.
    static let gap = 6
    /// The width of the label beside each row, in pixels: wide enough at the largest text size for a
    /// row's number, time range and a short date label, such as "3   0.50–5.00 s   Dec 25", on one line.
    static let labelWidth = 200
    /// Frames are never taller than this, in pixels, however few the rows.
    static let tallestFrame = 240
    static let longEdge = CollageSettings.draftLongEdge

    /// How the rows are laid out: in `columns` side-by-side columns of rows, filled top to bottom and
    /// then left to right, each frame `frame` pixels.
    struct Layout: Equatable {
        var columns: Int
        var frame: PixelSize
        var rowsPerColumn: Int
    }

    /// The layout for `rows` rows of frames shaped like `frame`: as many columns of rows (up to three)
    /// as makes the frames largest within the long edge, each row with its label beside it.
    static func layout(rows: Int, frame: PixelSize) -> Layout {
        let aspect = Double(frame.width) / Double(frame.height)
        let rows = max(1, rows)
        return (1...min(3, rows)).map { columns -> Layout in
            let rowsPerColumn = (rows + columns - 1) / columns
            let byHeight = Double((longEdge - gap) / rowsPerColumn - gap)
            let byWidth = Double((longEdge - gap) / columns - labelWidth - 4 * gap) / 3 / aspect
            let height = max(4, Int(min(Double(tallestFrame), Double(frame.height), byHeight, byWidth)))
            let size = PixelSize(width: max(4, Int((Double(height) * aspect).rounded(.down))), height: height)
            return Layout(columns: columns, frame: size, rowsPerColumn: rowsPerColumn)
        }.max { $0.frame.height < $1.frame.height }!
    }

    /// The width of one column of rows: its label and three frames, with the gaps after them.
    static func columnWidth(_ layout: Layout) -> Int { labelWidth + 3 * layout.frame.width + 4 * gap }

    /// The times to show for a segment placed at `placed` in a video of `frameRate` frames a second:
    /// the middle of its first whole frame, its middle, and the middle of its last frame. A cut can fall
    /// partway through a frame, and that frame shows the clip before it. When the reel's `endFade` plays
    /// over the segment, the last frame is the one before the fade, so it shows what the clip ends on, not black.
    static func sampleTimes(_ placed: ClosedRange<Double>, endFade: ReelEndFade? = nil, frameRate: Int32) -> [Double] {
        let rate = Double(frameRate)
        let shown = min(placed.upperBound, endFade?.span.lowerBound ?? placed.upperBound)
        // The first frame that starts at or after the cut, and the last that starts before the end (or the
        // fade). The tolerance keeps a cut that is a whole frame from being read as just past one.
        let first = (placed.lowerBound * rate - 1e-6).rounded(.up)
        let last = max(first, (shown * rate - 1e-6).rounded(.up) - 1)
        return [(first + 0.5) / rate, (placed.lowerBound + placed.upperBound) / 2, (last + 0.5) / rate]
    }

    /// Draws the rows from the preview MP4, whose frames are `frameSize`, and writes the JPEG.
    static func write(from previewMP4: URL, rows: [Row], frameSize frame: PixelSize, to url: URL) async throws {
        let layout = layout(rows: rows.count, frame: frame)
        let cell = layout.frame
        let width = gap + layout.columns * columnWidth(layout)
        let height = gap + layout.rowsPerColumn * (cell.height + gap)
        guard
            let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else {
            throw RenderError.cannotDraw
        }
        context.setFillColor(CGColor(gray: 0.12, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.interpolationQuality = .high

        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: previewMP4))
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let fontSize = CGFloat(min(16, max(9, Double(cell.height) * 0.35)))

        for (index, row) in rows.enumerated() {
            let column = index / layout.rowsPerColumn
            let left = gap + column * columnWidth(layout)
            // Core Graphics counts from the bottom; rows run down from the top.
            let bottom = height - (index % layout.rowsPerColumn + 1) * (cell.height + gap)
            for (position, time) in sampleTimes(row.placed, endFade: row.endFade, frameRate: ReelRender.frameRate)
                .enumerated()
            {
                guard let frame = try? await generator.image(at: CMTime(seconds: time, preferredTimescale: 600)).image
                else { throw ReelError.exportFailed("the preview MP4's frames could not be read for the storyboard.") }
                let x = left + labelWidth + gap + position * (cell.width + gap)
                context.draw(frame, in: CGRect(x: x, y: bottom, width: cell.width, height: cell.height))
            }
            let heading = String(format: "%d   %.2f\u{2013}%.2f s", index + 1, row.start, row.end)
            drawLabel(
                heading, row.label, size: fontSize,
                in: CGRect(x: left, y: bottom, width: labelWidth, height: cell.height), context: context)
        }
        guard let image = context.makeImage() else { throw RenderError.cannotDraw }
        do {
            try JPEG.encode(image).write(to: url, options: .atomic)
        } catch {
            throw CollageError.cannotWrite(url.path)
        }
    }

    /// A row's heading, its number and time range, in light text centred vertically in `box`, with its
    /// date label, if it has one, after the time range on the same line when the line fits the box's
    /// width at `size`, and on a line of its own under the heading when it doesn't. Each line is shrunk
    /// to fit the width.
    private static func drawLabel(
        _ heading: String, _ label: String?, size: CGFloat, in box: CGRect,
        context: CGContext
    ) {
        let width = box.width - CGFloat(gap)
        var lines = [heading]
        if let label {
            let together = heading + labelSpacing + label
            if CTLineGetTypographicBounds(line(together, size: size), nil, nil, nil) <= Double(width) {
                lines = [together]
            } else {
                lines.append(label)
            }
        }
        let drawn = lines.map { fitted($0, size: size, width: width) }
        let leading = size * 1.25
        // The baseline of the first line, so the block's middle sits at the box's middle.
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        CTLineGetTypographicBounds(drawn[0], &ascent, &descent, nil)
        var baseline = box.midY - (ascent - descent) / 2 + leading * CGFloat(drawn.count - 1) / 2
        for line in drawn {
            context.textPosition = CGPoint(x: box.minX, y: baseline)
            CTLineDraw(line, context)
            baseline -= leading
        }
    }

    /// The space between the time range and a date label on the same line: the same as between the
    /// row's number and its time range.
    private static let labelSpacing = "   "

    private static func line(_ text: String, size: CGFloat) -> CTLine {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: .medium),
            .foregroundColor: CGColor(gray: 0.95, alpha: 1),
        ]
        return CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
    }

    /// `text` set at `size`, or smaller if it would be wider than `width`.
    private static func fitted(_ text: String, size: CGFloat, width fits: CGFloat) -> CTLine {
        let drawn = line(text, size: size)
        let natural = CTLineGetTypographicBounds(drawn, nil, nil, nil)
        return natural > fits ? line(text, size: size * fits / natural) : drawn
    }
}
