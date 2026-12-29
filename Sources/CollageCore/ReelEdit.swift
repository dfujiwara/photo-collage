import Foundation

/// The output resolution of a reel, named by its short edge in pixels.
public enum ReelQuality: Int, CaseIterable, Codable, Sendable {
    case hd = 1080
    case uhd = 2160
}

/// A reel's frame size in pixels: portrait 1080×1920, landscape 1920×1080 and square 1080×1080 at
/// quality 1080, doubled at 2160.
public func reelPixelSize(canvas: CollageCanvas, quality: ReelQuality) -> PixelSize {
    let short = quality.rawValue, long = quality.rawValue * 16 / 9
    switch canvas {
    case .portrait: return PixelSize(width: short, height: long)
    case .landscape: return PixelSize(width: long, height: short)
    case .square: return PixelSize(width: short, height: short)
    }
}

/// An edit file: the reel's title, canvas and quality, and its clips in order by Photos ID, each with
/// the segment to play. `compose-reel --edit-from` renders it exactly as written.
public struct ReelEdit: Codable, Equatable, Sendable {
    public static let currentVersion = 1

    /// One clip's segment: the seconds from `start` to `end` of the clip.
    public struct Clip: Codable, Equatable, Sendable {
        public var id: String
        public var start: Double
        public var end: Double

        public init(id: String, start: Double, end: Double) {
            self.id = id
            self.start = start
            self.end = end
        }

        public var duration: Double { end - start }
    }

    public var version = ReelEdit.currentVersion
    public var title: String
    public var subtitle: String
    public var canvas: CollageCanvas
    public var quality: ReelQuality
    public var clips: [Clip]

    public init(title: String, subtitle: String = "", canvas: CollageCanvas = .portrait,
                quality: ReelQuality = .hd, clips: [Clip]) {
        self.title = title
        self.subtitle = subtitle
        self.canvas = canvas
        self.quality = quality
        self.clips = clips
    }

    public var ids: [String] { clips.map(\.id) }

    static let shape = #"{"title": "...", "subtitle": "...", "canvas": "portrait", "quality": 1080, "#
        + #""clips": [{"id": "ID1", "start": 0.0, "end": 3.0}, ...]}"#

    /// Parses and checks an edit file. Every problem is a `UsageError` saying what to fix. `subtitle`,
    /// `canvas` (portrait) and `quality` (1080) may be left out.
    public init(json data: Data) throws {
        struct Fields: Decodable {
            struct Clip: Decodable {
                let id: String?
                let start: Double?
                let end: Double?
            }
            let version: Int?
            let title: String?
            let subtitle: String?
            let canvas: String?
            let quality: Int?
            let clips: [Clip]?
        }
        guard let fields = try? JSONDecoder().decode(Fields.self, from: data) else {
            throw UsageError("The edit file must be a JSON object: \(Self.shape)")
        }
        guard fields.version == nil || fields.version == Self.currentVersion else {
            throw UsageError("The edit file is version \(fields.version!); this compose-reel reads version "
                             + "\(Self.currentVersion). Draft the reel again.")
        }
        guard let title = fields.title else { throw UsageError("The edit file needs a title.") }
        guard let entries = fields.clips, !entries.isEmpty else {
            throw UsageError("The edit file's clips must list at least one clip: {\"id\", \"start\", \"end\"}.")
        }
        var clips: [Clip] = []
        for (index, entry) in entries.enumerated() {
            guard let id = entry.id, !id.isEmpty else {
                throw UsageError("Clip \(index + 1) in the edit file needs an id: its Photos ID.")
            }
            guard let start = entry.start, let end = entry.end else {
                throw UsageError("Clip \(id) in the edit file needs a start and an end, in seconds.")
            }
            guard start >= 0, end > start else {
                throw UsageError("Clip \(id) in the edit file must start at 0 s or later and end after it starts; "
                                 + "it runs from \(start) to \(end).")
            }
            guard !clips.contains(where: { $0.id == id }) else {
                throw UsageError("The edit file lists clip \(id) more than once; a reel plays each clip once.")
            }
            clips.append(Clip(id: id, start: start, end: end))
        }
        self.init(title: title, subtitle: fields.subtitle ?? "",
                  canvas: try LayoutPlan.choice(fields.canvas, default: .portrait, for: "canvas"),
                  quality: try Self.quality(fields.quality.map(String.init), default: .hd, for: "quality"),
                  clips: clips)
    }

    static func quality(_ value: String?, default fallback: ReelQuality, for name: String) throws -> ReelQuality {
        guard let value else { return fallback }
        guard let number = Int(value), let quality = ReelQuality(rawValue: number) else {
            throw UsageError("\(name) must be one of: 1080, 2160.")
        }
        return quality
    }
}

/// The record written beside a reel, named after the whole output file name (reel.mp4 gets
/// reel.mp4.manifest.json): the title, canvas and quality, and the clips played, in order, with their
/// segments and files.
public struct ReelManifest: Codable, Equatable, Sendable {
    public static let currentVersion = 1

    public struct Clip: Codable, Equatable, Sendable {
        public var id: String
        public var file: String
        public var start: Double
        public var end: Double
    }

    public var version = ReelManifest.currentVersion
    public var title: String
    public var subtitle: String
    public var canvas: CollageCanvas
    public var quality: ReelQuality
    public var clips: [Clip]

    public static func read(from file: URL) throws -> ReelManifest {
        guard let data = FileManager.default.contents(atPath: file.path),
              let manifest = try? JSONDecoder().decode(ReelManifest.self, from: data) else {
            throw UsageError("\(file.path) is not a reel manifest.")
        }
        return manifest
    }

    func write(to file: URL) throws {
        do {
            try JSONOutput.data(self, pretty: true).write(to: file, options: .atomic)
        } catch {
            throw CollageError.cannotWrite(file.path)
        }
    }
}
