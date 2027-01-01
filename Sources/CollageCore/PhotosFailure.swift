import Foundation

/// The Photos library access the user has given Photo Collage (mirrors PHAuthorizationStatus).
public enum PhotosAccess: Sendable {
    case authorized, limited, denied, restricted, notDetermined
}

/// Why a `photos` command failed: an actionable message for stderr and the exit status.
///
/// Exit statuses: 1 the command failed; 2 the command line is invalid; 3 Photos access is not
/// allowed; 4 some photos in a batch failed, and the JSON on stdout gives each one's reason.
public struct PhotosFailure: Error, Equatable, Sendable {
    public let message: String
    public let exitCode: Int32

    public init(_ message: String, exitCode: Int32 = 1) {
        self.message = message
        self.exitCode = exitCode
    }

    public init(_ usage: UsageError) {
        self.init(usage.message, exitCode: 2)
    }

    /// The failure for access that doesn't allow reading the library, or nil when it does.
    public init?(access: PhotosAccess) {
        switch access {
        case .authorized, .limited:
            return nil
        case .denied:
            self.init(
                "Photos access is not allowed. Allow Photo Collage in System Settings → Privacy & Security → "
                    + "Photos, then try again.", exitCode: 3)
        case .notDetermined:
            self.init(
                "Photos access was not granted. Run the command again and choose Allow when macOS asks "
                    + "about Photo Collage.", exitCode: 3)
        case .restricted:
            self.init(
                "Photos access is restricted on this Mac by Screen Time or a device management profile. "
                    + "Ask the Mac's administrator to allow it.", exitCode: 3)
        }
    }

    /// Some photos in a batch failed; the JSON already printed says which and why.
    static func partial(_ message: String) -> PhotosFailure {
        PhotosFailure(message, exitCode: 4)
    }
}
