import CoreGraphics
import Vision

/// Where the people, the pets and the main subject are in one photo, in unit coordinates of the
/// upright photo (0...1 on both axes, origin bottom-left).
public struct SubjectBoxes: Equatable, Sendable {
    /// Faces, each grown 5% on every side so a print stops just short of them.
    public var faces: [CGRect]
    /// Cats and dogs, protected exactly as faces are: never covered, never cut by a crop.
    public var animals: [CGRect]
    /// The box a crop is aimed at; nil when nothing was found, which centres the crop.
    public var subject: CGRect?

    public init(faces: [CGRect] = [], animals: [CGRect] = [], subject: CGRect? = nil) {
        self.faces = faces
        self.animals = animals
        self.subject = subject
    }

    /// Faces and animals with a subject box around them all together with the salient area, so an
    /// object beside the people and pets counts as part of the subject. A salient area covering more
    /// than half the photo says nothing about where to aim (saliency on a blank image returns such a
    /// box), so it is left out.
    public init(faces: [CGRect], animals: [CGRect], salient: CGRect) {
        let telling = salient.isNull || salient.width * salient.height > 0.5 ? CGRect.null : salient
        let subject = (faces + animals).reduce(telling) { $0.union($1) }
        self.init(faces: faces, animals: animals, subject: subject.isNull ? nil : subject)
    }

    public static let none = SubjectBoxes()
}

/// Finds subject boxes in a decoded, upright image.
public typealias SubjectDetector = @Sendable (CGImage) -> SubjectBoxes

/// A thin adapter over Vision, which runs on the Mac: nothing is sent anywhere.
public enum VisionSubjects {
    /// Faces, cats and dogs, and the area attention-based saliency picks out, combined into a subject
    /// box as `SubjectBoxes(faces:animals:salient:)` does. Anything Vision cannot do gives no boxes.
    public static func detect(in image: CGImage) -> SubjectBoxes {
        let faceRequest = VNDetectFaceRectanglesRequest()
        let animalRequest = VNRecognizeAnimalsRequest()
        let saliencyRequest = VNGenerateAttentionBasedSaliencyImageRequest()
        let handler = VNImageRequestHandler(cgImage: image, orientation: .up, options: [:])
        guard (try? handler.perform([faceRequest, animalRequest, saliencyRequest])) != nil else { return .none }

        let unit = CGRect(x: 0, y: 0, width: 1, height: 1)
        let faces = (faceRequest.results ?? []).map { face in
            let box = face.boundingBox
            return box.insetBy(dx: -box.width * 0.05, dy: -box.height * 0.05).intersection(unit)
        }.filter { !$0.isNull && !$0.isEmpty }
        let pets: Set<VNAnimalIdentifier> = [.cat, .dog]
        let animals = (animalRequest.results ?? []).filter { animal in
            animal.labels.contains { pets.contains(VNAnimalIdentifier(rawValue: $0.identifier)) }
        }.map { $0.boundingBox.intersection(unit) }.filter { !$0.isNull && !$0.isEmpty }
        let salient = (saliencyRequest.results?.first?.salientObjects ?? []).map(\.boundingBox)
            .reduce(CGRect.null) { $0.union($1) }.intersection(unit)
        return SubjectBoxes(faces: faces, animals: animals, salient: salient)
    }
}
