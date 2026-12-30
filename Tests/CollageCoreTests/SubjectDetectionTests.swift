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

    @Test func theAnimalRequestRunsOnASyntheticImageAndReturnsUnitBoxes() async throws {
        // A pale image with a dark blob: no cat or dog, so no animal box, but the request must run.
        let context = try #require(CGContext(data: nil, width: 512, height: 384, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(red: 0.9, green: 0.85, blue: 0.8, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 512, height: 384))
        context.setFillColor(red: 0.3, green: 0.2, blue: 0.1, alpha: 1)
        context.fillEllipse(in: CGRect(x: 180, y: 120, width: 160, height: 120))
        let image = try #require(context.makeImage())

        let boxes = await detectOnOwnThread(image)

        let unit = CGRect(x: 0, y: 0, width: 1, height: 1)
        #expect(boxes.animals.allSatisfy { unit.contains($0) && !$0.isEmpty }, "animals \(boxes.animals)")
        if let subject = boxes.subject {
            #expect(boxes.animals.allSatisfy { subject.insetBy(dx: -1e-9, dy: -1e-9).contains($0) })
        }
    }

    @Test func theSubjectBoxHoldsTheFacesTheAnimalsAndATellingSalientArea() {
        let face = CGRect(x: 0.1, y: 0.5, width: 0.1, height: 0.15)
        let dog = CGRect(x: 0.6, y: 0.1, width: 0.3, height: 0.25)
        let salient = CGRect(x: 0.3, y: 0.3, width: 0.2, height: 0.2)

        let boxes = SubjectBoxes(faces: [face], animals: [dog], salient: salient)

        #expect(boxes.faces == [face] && boxes.animals == [dog])
        #expect(boxes.subject == face.union(dog).union(salient))
    }

    @Test func anAnimalAloneIsTheSubjectWhenTheSalientAreaSaysNothing() {
        let cat = CGRect(x: 0.55, y: 0.2, width: 0.3, height: 0.3)
        let everywhere = CGRect(x: 0, y: 0, width: 0.9, height: 0.9)

        #expect(SubjectBoxes(faces: [], animals: [cat], salient: everywhere).subject == cat)
        #expect(SubjectBoxes(faces: [], animals: [], salient: everywhere).subject == nil)
    }
}
