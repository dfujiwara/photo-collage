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
    /// Faces, and a subject box around them all; with no faces, the subject is the area attention-based
    /// saliency picks out, unless it covers more than half the photo, which says nothing about where
    /// to aim (saliency on a blank image returns such a box). Anything Vision cannot do gives no boxes.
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
        if let first = faces.first {
            return SubjectBoxes(faces: faces, subject: faces.dropFirst().reduce(first) { $0.union($1) })
        }
        let salient = (saliencyRequest.results?.first?.salientObjects ?? []).map(\.boundingBox)
        guard let first = salient.first else { return .none }
        let subject = salient.dropFirst().reduce(first) { $0.union($1) }.intersection(unit)
        guard !subject.isNull, subject.width * subject.height <= 0.5 else { return .none }
        return SubjectBoxes(subject: subject)
    }
}
