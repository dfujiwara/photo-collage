import CollageCore
import CoreGraphics
import Foundation
import Testing

@Suite struct SubjectDetectionTests {
    /// Vision blocks its thread while it works, so run it on a thread of its own, never one of the
    /// Swift concurrency pool's threads that the other tests need.
    private func detectOnOwnThread(_ image: CGImage) async -> SubjectBoxes {
        await withCheckedContinuation { continuation in
            Thread { continuation.resume(returning: VisionSubjects.detect(in: image)) }.start()
        }
    }

    @Test func whenVisionFindsNothingTheCropIsCentred() async throws {
        // A plain grey 400x200 image: no faces and nothing that stands out.
        let context = try #require(CGContext(data: nil, width: 400, height: 200, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(red: 0.5, green: 0.5, blue: 0.5, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 400, height: 200))
        let image = try #require(context.makeImage())

        let boxes = await detectOnOwnThread(image)

        #expect(boxes.faces.isEmpty)
        let crop = Collage.fillCrop(aspectRatio: 2, frame: CGSize(width: 300, height: 300), subject: boxes.subject)
        #expect(abs(crop.minX - 0.25) < 1e-6 && crop.minY == 0 && abs(crop.width - 0.5) < 1e-6 && crop.height == 1,
                "crop \(crop) for subject \(String(describing: boxes.subject))")
    }
}
