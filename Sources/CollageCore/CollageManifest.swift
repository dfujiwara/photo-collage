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
    case notAnImageOrFolder(String)
    case cannotWrite(String)
    case notAnInputList
    case cannotReadFolder(String)

    public var errorDescription: String? {
        switch self {
        case .notAManifest(let path): return "\(path) is not a collage manifest."
        case .noPhotos: return "Give at least one HEIC or JPEG file, or a folder containing them."
        case .tooManyPhotos(let count): return "A collage holds at most \(Collage.maxPhotos) photos; \(count) were given."
        case .noPhotosLoaded:
            return "None of the input photos could be read as an image. Check that the files still exist and are "
                + "HEIC or JPEG, or export the photos again."
        case .notAnImageOrFolder(let path): return "\(path) is not a HEIC or JPEG file or a folder."
        case .cannotWrite(let path): return "Could not write \(path). Check that its folder exists and is writable."
        case .notAnInputList:
            return "--inputs needs the JSON array printed by photos export, or an array of {\"file\": ..., \"photoID\": ...} objects."
        case .cannotReadFolder(let path):
            return "Could not list the photos in \(path). Check that the folder exists and that you can read it."
        }
    }
}

/// The record written next to a collage: the photos it used, in tile order, its settings, and
/// the format it was written in. Rendering the same photos with the same settings reproduces the
/// collage's layout.
public struct CollageManifest: Codable, Equatable, Sendable {
    public var version = 1
    public var photos: [CollagePhoto]
    public var settings: CollageSettings
    public var format: CollageFormat

    public init(photos: [CollagePhoto], settings: CollageSettings, format: CollageFormat = .jpeg) {
        self.photos = photos
        self.settings = settings
        self.format = format
    }

    private enum CodingKeys: String, CodingKey { case version, photos, settings, format }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decode(Int.self, forKey: .version)
        photos = try container.decode([CollagePhoto].self, forKey: .photos)
        settings = try container.decode(CollageSettings.self, forKey: .settings)
        // Manifests written before PDF output existed always describe a JPEG.
        format = try container.decodeIfPresent(CollageFormat.self, forKey: .format) ?? .jpeg
    }

    public func write(to file: URL) throws {
        do {
            try JSONOutput.data(self, pretty: true).write(to: file, options: .atomic)
        } catch {
            throw CollageError.cannotWrite(file.path)
        }
    }

    public static func read(from file: URL) throws -> CollageManifest {
        do {
            return try JSONDecoder().decode(CollageManifest.self, from: Data(contentsOf: file))
        } catch {
            throw CollageError.notAManifest(file.path)
        }
    }
}

extension CollagePhoto {
    static let imageExtensions: Set<String> = ["heic", "heif", "jpg", "jpeg"]

    /// Resolves command-line inputs: image files as given, and folders as their HEIC and JPEG
    /// files (not recursive, hidden files skipped) in Finder name order.
    public static func inputs(from paths: [String]) throws -> [CollagePhoto] {
        let manager = FileManager.default
        var photos: [CollagePhoto] = []
        for path in paths {
            var isFolder: ObjCBool = false
            guard manager.fileExists(atPath: path, isDirectory: &isFolder) else {
                throw CollageError.notAnImageOrFolder(path)
            }
            let url = URL(fileURLWithPath: path, isDirectory: isFolder.boolValue)
            if isFolder.boolValue {
                guard let contents = try? manager.contentsOfDirectory(at: url, includingPropertiesForKeys: nil,
                                                                      options: [.skipsHiddenFiles]) else {
                    throw CollageError.cannotReadFolder(path)
                }
                let files = contents
                    .filter { imageExtensions.contains($0.pathExtension.lowercased()) }
                    .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
                photos += files.map { CollagePhoto(file: $0.standardizedFileURL.path) }
            } else {
                guard imageExtensions.contains(url.pathExtension.lowercased()) else {
                    throw CollageError.notAnImageOrFolder(path)
                }
                photos.append(CollagePhoto(file: url.standardizedFileURL.path))
            }
        }
        return photos
    }
}

/// The photos named by a `compose-collage --inputs` file: either the JSON printed by
/// `photos export` (`[{id, path} | {id, error}]`) or `[{file, photoID}]`, in tile order.
public struct CollageInputList: Equatable, Sendable {
    public var photos: [CollagePhoto]
    /// IDs of photos that `photos export` could not export, in the order listed.
    public var notExported: [String]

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
        photos = []
        notExported = []
        for entry in entries {
            if let file = entry.file ?? entry.path {
                photos.append(CollagePhoto(file: file, photoID: entry.photoID ?? entry.id))
            } else if let id = entry.id {
                notExported.append(id)
            } else {
                throw CollageError.notAnInputList
            }
        }
    }
}
