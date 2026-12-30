/// A clip's length in seconds, and whether it is an estimated length: a Live Photo's motion given
/// the fixed guess of about 3 seconds rather than its measured length.
public struct ClipLength: Equatable, Encodable, Sendable {
    public var seconds: Double
    public var estimated: Bool

    public init(seconds: Double, estimated: Bool = false) {
        self.seconds = seconds
        self.estimated = estimated
    }

    /// `durationEstimated` as clip JSON gives it: a live clip has it, a video does not, as its length
    /// is always measured.
    func estimatedFlag(for kind: MediaKind) -> Bool? { kind == .live ? estimated : nil }
}
