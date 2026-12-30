/// A clip's length in seconds, and whether it is an estimated length: a Live Photo's motion given
/// the fixed guess of about 3 seconds rather than its measured length.
public struct ClipLength: Equatable, Encodable, Sendable {
    public var seconds: Double
    public var estimated: Bool

    public init(seconds: Double, estimated: Bool = false) {
        self.seconds = seconds
        self.estimated = estimated
    }

    /// A Live Photo's motion lasts about this long.
    static let liveMotionSeconds = 3.0

    /// A clip's length as search gives it, from the `reported` seconds PhotoKit knows without loading
    /// anything, or nil for a photo. A video's is its reported length. A live clip's is always the
    /// estimate: PhotoKit has no length for the motion without loading it, which would be too slow
    /// for a search, so only `photos metadata` measures it.
    public static func withoutLoading(_ kind: MediaKind, reported: Double) -> ClipLength? {
        switch kind {
        case .photo: return nil
        case .video: return ClipLength(seconds: reported)
        case .live: return ClipLength(seconds: liveMotionSeconds, estimated: true)
        }
    }

    /// `durationEstimated` as clip JSON gives it: a live clip has it, a video does not, as its length
    /// is always measured.
    func estimatedFlag(for kind: MediaKind) -> Bool? { kind == .live ? estimated : nil }
}
