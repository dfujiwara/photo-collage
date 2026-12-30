import CoreGraphics
import CoreImage
import Foundation

/// The reel's opening title: the title and subtitle in the collage title card's lettering, light with
/// a soft shadow so it reads over any clip, in the lower part of the frame over the first clip.
/// It holds for two seconds, then fades out, and is always gone before the first clip ends.
public enum ReelTitle {
    /// Seconds into the reel the title starts to fade, over an opening clip at least `fadeEnd` long.
    public static let fadeStart = 2.0
    /// Seconds into the reel the title is gone, over an opening clip at least this long.
    public static let fadeEnd = 2.75

    /// The overlay drawing the title, or nil when there is no title or subtitle to draw. It works out
    /// its size from the frame it is given, so it suits the final reel and the smaller preview MP4 alike.
    public static func overlay(title: String, subtitle: String) -> ReelOverlay? {
        guard !(title.isEmpty && subtitle.isEmpty) else { return nil }
        let lettering = TitleLettering(title: title, subtitle: subtitle, titleInk: .white,
                                       subtitleInk: RGBColor(red: 0.93, green: 0.93, blue: 0.93))
        let images = LetteringImages(lettering)
        return { frame, time, opening in
            let opacity = self.opacity(at: time, opening: opening)
            guard opacity > 0, let image = images.image(for: frame.extent.size) else { return frame }
            let faded = opacity >= 1 ? image : image.applyingFilter("CIColorMatrix", parameters: [
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(opacity)),
            ])
            return faded.composited(over: frame)
        }
    }

    /// 1 until the fade starts, falling evenly to 0 when it ends. Over an opening clip shorter than
    /// `fadeEnd`, the hold and the fade shrink in proportion, so the title is gone as the clip ends.
    static func opacity(at time: Double, opening: Double) -> Double {
        let scale = min(1, max(0, opening) / fadeEnd)
        let start = fadeStart * scale, end = fadeEnd * scale
        guard end > start else { return 0 }
        return min(1, max(0, (end - time) / (end - start)))
    }

    /// Where the lettering sits on a canvas (bottom-left origin): a band across the frame centred a
    /// little over a fifth of the way up, as tall as a quarter of the short edge.
    static func box(in canvas: CGSize) -> CGRect {
        let short = min(canvas.width, canvas.height)
        let size = CGSize(width: canvas.width * 0.84, height: short * 0.24)
        return CGRect(x: (canvas.width - size.width) / 2, y: canvas.height * 0.22 - size.height / 2,
                      width: size.width, height: size.height)
    }
}

/// The title's lettering drawn once per frame size, on a transparent canvas, and kept for every frame.
private final class LetteringImages: @unchecked Sendable {
    private let lettering: TitleLettering
    private let lock = NSLock()
    private var drawn: [String: CIImage] = [:]

    init(_ lettering: TitleLettering) { self.lettering = lettering }

    func image(for canvas: CGSize) -> CIImage? {
        let key = "\(Int(canvas.width))x\(Int(canvas.height))"
        lock.lock()
        defer { lock.unlock() }
        if let image = drawn[key] { return image }
        guard let image = draw(on: canvas) else { return nil }
        drawn[key] = image
        return image
    }

    private func draw(on canvas: CGSize) -> CIImage? {
        let (width, height) = (Int(canvas.width), Int(canvas.height))
        guard width > 0, height > 0,
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let short = min(canvas.width, canvas.height)
        context.setShadow(offset: CGSize(width: 0, height: -short * 0.003), blur: short * 0.015,
                          color: CGColor(gray: 0, alpha: 0.65))
        lettering.draw(in: ReelTitle.box(in: canvas), context: context)
        return context.makeImage().map { CIImage(cgImage: $0) }
    }
}
