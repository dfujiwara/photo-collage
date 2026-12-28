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

    public var errorDescription: String? {
        switch self {
        case .notAManifest(let path): return "\(path) is not a collage manifest."
        case .noPhotos: return "Give at least one HEIC or JPEG file, or a folder containing them."
        case .tooManyPhotos(let count): return "A collage holds at most \(Collage.maxPhotos) photos; \(count) were given."
        case .noPhotosLoaded: return "None of the input photos could be read as an image."
        case .notAnImageOrFolder(let path): return "\(path) is not a HEIC or JPEG file or a folder."
        case .cannotWrite(let path): return "Could not write \(path)."
        }
    }
}

/// The record written next to a collage: the photos it used, in tile order, and its settings.
/// Rendering the same photos with the same settings reproduces the collage's layout.
public struct CollageManifest: Codable, Equatable, Sendable {
    public var version = 1
    public var photos: [CollagePhoto]
    public var settings: CollageSettings

    public init(photos: [CollagePhoto], settings: CollageSettings) {
        self.photos = photos
        self.settings = settings
    }

    public func write(to file: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        do {
            try encoder.encode(self).write(to: file, options: .atomic)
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
                let files = try manager.contentsOfDirectory(at: url, includingPropertiesForKeys: nil,
                                                            options: [.skipsHiddenFiles])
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
