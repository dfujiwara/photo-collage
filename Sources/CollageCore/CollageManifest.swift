import Foundation

/// One input photo: an image file, and its Photos library ID when it came from Photos.
public struct CollagePhoto: Codable, Equatable, Sendable {
    public var file: String
    public var photoID: String?

    public init(file: String, photoID: String? = nil) {
        self.file = file
        self.photoID = photoID
    }
}

public enum CollageError: LocalizedError, Equatable {
    case notAManifest(String)
    case noPhotos
    case tooManyPhotos(Int)
    case noPhotosLoaded
    case cannotWrite(String)
    case notAnInputList

    public var errorDescription: String? {
        switch self {
        case .notAManifest(let path): return "\(path) is not a collage manifest."
        case .noPhotos:
            return "None of the plan's photos has a file in the --inputs list. Give the list printed by photos export "
                + "or photos thumbnails for the plan's IDs."
        case .tooManyPhotos(let count): return "A collage holds at most \(Collage.maxPhotos) photos; \(count) were given."
        case .noPhotosLoaded:
            return "None of the input photos could be read as an image. Check that the files still exist and are "
                + "HEIC or JPEG, or export the photos again."
        case .cannotWrite(let path): return "Could not write \(path). Check that its folder exists and is writable."
        case .notAnInputList:
            return "--inputs needs the JSON array printed by photos export or photos thumbnails, or an array of {\"file\": ..., \"photoID\": ...} objects."
        }
    }
}

/// The record written next to a collage: the photos it used, in reading order, the layout plan
/// (with `featured` the photos actually drawn large), the seed that scattered the smaller prints,
/// every photo's placement, and the format it was written in. `--manifest` draws the recorded
/// placements again, so a PDF made from a JPEG's manifest matches it exactly.
public struct CollageManifest: Codable, Equatable, Sendable {
    public static let currentVersion = 2

    public var version = CollageManifest.currentVersion
    public var photos: [CollagePhoto]
    public var plan: LayoutPlan
    public var seed: Int
    public var layout: RecordedLayout
    public var format: CollageFormat

    public init(photos: [CollagePhoto], plan: LayoutPlan, seed: Int = Collage.defaultSeed, layout: RecordedLayout,
                format: CollageFormat = .jpeg) {
        self.photos = photos
        self.plan = plan
        self.seed = seed
        self.layout = layout
        self.format = format
    }

    public func write(to file: URL) throws {
        do {
            try JSONOutput.data(self, pretty: true).write(to: file, options: .atomic)
        } catch {
            throw CollageError.cannotWrite(file.path)
        }
    }

    /// Reads a manifest of the current version that records its placements; older manifests are not
    /// collage manifests any more.
    public static func read(from file: URL) throws -> CollageManifest {
        guard let manifest = try? JSONDecoder().decode(CollageManifest.self, from: Data(contentsOf: file)),
              manifest.version == currentVersion, !manifest.photos.isEmpty,
              manifest.layout.ids == manifest.photos.map({ $0.photoID ?? $0.file }) else {
            throw CollageError.notAManifest(file.path)
        }
        return manifest
    }
}

/// The photos named by a `compose-collage --inputs` file: either the JSON printed by
/// `photos export` or `photos thumbnails` (`[{id, path} | {id, error}]`) or `[{file, photoID}]`, in
/// the order listed. Error entries name photos with no file and are left out.
public struct CollageInputList: Equatable, Sendable {
    public var photos: [CollagePhoto]

    public init(json data: Data) throws {
        struct Entry: Decodable {
            let file: String?
            let photoID: String?
            let id: String?
            let path: String?
        }
        guard let entries = try? JSONDecoder().decode([Entry].self, from: data) else {
            throw CollageError.notAnInputList
        }
        photos = try entries.compactMap { entry in
            if let file = entry.file ?? entry.path { return CollagePhoto(file: file, photoID: entry.photoID ?? entry.id) }
            guard entry.id != nil else { throw CollageError.notAnInputList }
            return nil
        }
    }
}
