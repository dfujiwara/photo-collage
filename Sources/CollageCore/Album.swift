import Foundation

/// One of the user's albums, as listed by `photos albums`.
public struct Album: Equatable {
    /// The album's local identifier: stable on this Mac, and what `photos search --album` takes.
    public let id: String
    public let title: String
    /// How many photos `photos search --album` can find in it (images, not hidden, not screenshots).
    public let photoCount: Int

    public init(id: String, title: String, photoCount: Int) {
        self.id = id
        self.title = title
        self.photoCount = photoCount
    }

    /// The albums as printed by `photos albums`: `[{id, title, photoCount}]`.
    public static func json(_ albums: [Album]) throws -> String {
        struct Result: Encodable {
            let id: String
            let title: String
            let photoCount: Int
        }
        return try JSONOutput.string(albums.map { Result(id: $0.id, title: $0.title, photoCount: $0.photoCount) })
    }

    /// The error for an `--album` ID that matches none of the user's albums.
    public static func unknown(_ id: String) -> UsageError {
        UsageError("No album has ID \(id). Run photos albums to list album IDs.")
    }
}
