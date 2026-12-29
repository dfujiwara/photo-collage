import Foundation

/// Written as its number, 1080 or 2160, in edit files and manifests.
extension ClipQuality: Codable {}

/// A reel's frame size in pixels: portrait 1080×1920, landscape 1920×1080 and square 1080×1080 at
/// quality 1080, doubled at 2160.
public func reelPixelSize(canvas: CollageCanvas, quality: ClipQuality) -> PixelSize {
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
    public var quality: ClipQuality
    public var clips: [Clip]

    public init(title: String, subtitle: String = "", canvas: CollageCanvas = .portrait,
                quality: ClipQuality = .hd1080, clips: [Clip]) {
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
        let document = try ReelDocument(json: data, kind: .editFile)
        self.init(title: document.title, subtitle: document.subtitle, canvas: document.canvas,
                  quality: document.quality,
                  clips: document.clips.map { Clip(id: $0.id, start: $0.segment!.start, end: $0.segment!.end) })
    }

    static func quality(_ value: String?, default fallback: ClipQuality, for name: String) throws -> ClipQuality {
        guard let value else { return fallback }
        guard let number = Int(value), let quality = ClipQuality(rawValue: number) else {
            throw UsageError("\(name) must be one of: 1080, 2160.")
        }
        return quality
    }
}

/// The fields an edit file and a reel plan share, checked: title, subtitle, canvas, quality, and the
/// clips in order, each once, with a segment that an edit file must give and a plan may.
struct ReelDocument {
    enum Kind {
        case editFile, plan

        var name: String { self == .editFile ? "the edit file" : "the plan" }
        var shape: String { self == .editFile ? ReelEdit.shape : ReelPlan.shape }
    }

    struct Clip {
        var id: String
        var segment: (start: Double, end: Double)?
    }

    var title: String
    var subtitle: String
    var canvas: CollageCanvas
    var quality: ClipQuality
    var clips: [Clip]

    init(json data: Data, kind: Kind) throws {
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
        let name = kind.name, capitalName = kind == .editFile ? "The edit file" : "The plan"
        guard let fields = try? JSONDecoder().decode(Fields.self, from: data) else {
            throw UsageError("\(capitalName) must be a JSON object: \(kind.shape)")
        }
        if kind == .editFile {
            guard fields.version == nil || fields.version == ReelEdit.currentVersion else {
                throw UsageError("The edit file is version \(fields.version!); this compose-reel reads version "
                                 + "\(ReelEdit.currentVersion). Draft the reel again.")
            }
        }
        guard let title = fields.title else { throw UsageError("\(capitalName) needs a title.") }
        guard let entries = fields.clips, !entries.isEmpty else {
            throw UsageError(kind == .editFile
                ? "The edit file's clips must list at least one clip: {\"id\", \"start\", \"end\"}."
                : "The plan's clips must list at least one clip: {\"id\"}, with an optional \"start\" and \"end\".")
        }
        var clips: [Clip] = []
        for (index, entry) in entries.enumerated() {
            guard let id = entry.id, !id.isEmpty else {
                throw UsageError("Clip \(index + 1) in \(name) needs an id: its Photos ID.")
            }
            var segment: (start: Double, end: Double)?
            switch (entry.start, entry.end) {
            case let (start?, end?):
                guard start >= 0, end > start else {
                    throw UsageError("Clip \(id) in \(name) must start at 0 s or later and end after it starts; "
                                     + "it runs from \(start) to \(end).")
                }
                segment = (start, end)
            case (nil, nil) where kind == .plan:
                segment = nil
            default:
                throw UsageError(kind == .editFile
                    ? "Clip \(id) in the edit file needs a start and an end, in seconds."
                    : "Clip \(id) in the plan needs both a start and an end, in seconds, or neither.")
            }
            guard !clips.contains(where: { $0.id == id }) else {
                throw UsageError("\(capitalName) lists clip \(id) more than once; a reel plays each clip once.")
            }
            clips.append(Clip(id: id, segment: segment))
        }
        self.title = title
        subtitle = fields.subtitle ?? ""
        canvas = try LayoutPlan.choice(fields.canvas, default: .portrait, for: "canvas")
        quality = try ReelEdit.quality(fields.quality.map(String.init), default: .hd1080, for: "quality")
        self.clips = clips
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
    public var quality: ClipQuality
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
