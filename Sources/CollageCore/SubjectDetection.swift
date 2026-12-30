import CoreGraphics
import Vision

/// Where the people and the main subject are in one photo, in unit coordinates of the upright photo
/// (0...1 on both axes, origin bottom-left).
public struct SubjectBoxes: Equatable, Sendable {
    /// Faces, each grown 5% on every side so a print stops just short of them.
    public var faces: [CGRect]
    /// The box a crop is aimed at; nil when nothing was found, which centres the crop.
    public var subject: CGRect?

    public init(faces: [CGRect] = [], subject: CGRect? = nil) {
        self.faces = faces
        self.subject = subject
    }

    public static let none = SubjectBoxes()
}

/// Finds subject boxes in a decoded, upright image.
public typealias SubjectDetector = @Sendable (CGImage) -> SubjectBoxes

/// A thin adapter over Vision, which runs on the Mac: nothing is sent anywhere.
public enum VisionSubjects {
    /// Faces, and a subject box around them all together with the area attention-based saliency picks
    /// out, so a pet or an object beside the people counts as part of the subject. A salient area
    /// covering more than half the photo says nothing about where to aim (saliency on a blank image
    /// returns such a box), so it is left out. Anything Vision cannot do gives no boxes.
    public static func detect(in image: CGImage) -> SubjectBoxes {
        let faceRequest = VNDetectFaceRectanglesRequest()
        let saliencyRequest = VNGenerateAttentionBasedSaliencyImageRequest()
        let handler = VNImageRequestHandler(cgImage: image, orientation: .up, options: [:])
        guard (try? handler.perform([faceRequest, saliencyRequest])) != nil else { return .none }

        let unit = CGRect(x: 0, y: 0, width: 1, height: 1)
        let faces = (faceRequest.results ?? []).map { face in
            let box = face.boundingBox
            return box.insetBy(dx: -box.width * 0.05, dy: -box.height * 0.05).intersection(unit)
        }.filter { !$0.isNull && !$0.isEmpty }
        let salient = (saliencyRequest.results?.first?.salientObjects ?? []).map(\.boundingBox)
            .reduce(CGRect.null) { $0.union($1) }.intersection(unit)
        let telling = salient.isNull || salient.width * salient.height > 0.5 ? CGRect.null : salient
        let subject = faces.reduce(telling) { $0.union($1) }
        return SubjectBoxes(faces: faces, subject: subject.isNull ? nil : subject)
    }
}
