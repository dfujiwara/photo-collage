import Foundation

/// Written as its number, 1080 or 2160, in edit files and manifests.
extension ClipQuality: Codable {}

extension Double {
    /// These seconds rounded to the nearest millisecond, as edit files and reel JSON give times.
    var toMilliseconds: Double { (self * 1000).rounded() / 1000 }
}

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

/// What a reel plan, an edit file and a manifest all record about the reel as a whole: its title and
/// subtitle, canvas and quality. In their JSON these are top-level fields beside the clips.
public struct ReelSettings: Codable, Equatable, Sendable {
    public var title: String
    public var subtitle: String
    public var canvas: CollageCanvas
    public var quality: ClipQuality

    public init(title: String, subtitle: String = "", canvas: CollageCanvas = .portrait,
                quality: ClipQuality = .hd1080) {
        self.title = title
        self.subtitle = subtitle
        self.canvas = canvas
        self.quality = quality
    }

    /// The reel's frame size in pixels at its canvas and quality.
    public var pixelSize: PixelSize { reelPixelSize(canvas: canvas, quality: quality) }

    /// The title drawn over the reel's opening clip, or nil when there is none.
    var titleOverlay: ReelOverlay? { ReelTitle.overlay(title: title, subtitle: subtitle) }

    /// A reel's canvas from its name in a plan, an edit file or `--canvas`, or `fallback` when none
    /// is given. `name` names the field or option in the error.
    static func canvas(_ value: String?, default fallback: CollageCanvas, for name: String) throws -> CollageCanvas {
        guard let value else { return fallback }
        guard let canvas = CollageCanvas(rawValue: value) else {
            throw UsageError("\(name) must be one of: \(CollageCanvas.allCases.map(\.rawValue).joined(separator: ", ")).")
        }
        return canvas
    }
}

/// A reel document that holds `ReelSettings`, whose fields read and write as the document's own:
/// `edit.canvas` is `edit.settings.canvas`.
@dynamicMemberLookup
public protocol ReelSettingsHolder {
    var settings: ReelSettings { get set }
}

extension ReelSettingsHolder {
    public subscript<Value>(dynamicMember field: WritableKeyPath<ReelSettings, Value>) -> Value {
        get { settings[keyPath: field] }
        set { settings[keyPath: field] = newValue }
    }
}

/// An edit file: the reel's title, canvas and quality, and its clips in order by Photos ID, each with
/// the segment to play. `compose-reel --edit-from` renders it exactly as written.
public struct ReelEdit: ReelSettingsHolder, Codable, Equatable, Sendable {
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

        public init(id: String, segment: Segment) {
            self.init(id: id, start: segment.start, end: segment.end)
        }

        public var segment: Segment { Segment(start: start, end: end) }
        public var duration: Double { segment.duration }
    }

    public var version = ReelEdit.currentVersion
    public var settings: ReelSettings
    public var clips: [Clip]

    public init(settings: ReelSettings, clips: [Clip]) {
        self.settings = settings
        self.clips = clips
    }

    public init(title: String, subtitle: String = "", canvas: CollageCanvas = .portrait,
                quality: ClipQuality = .hd1080, clips: [Clip]) {
        self.init(settings: ReelSettings(title: title, subtitle: subtitle, canvas: canvas, quality: quality),
                  clips: clips)
    }

    public var ids: [String] { clips.map(\.id) }

    static let shape = #"{"title": "...", "subtitle": "...", "canvas": "portrait", "quality": 1080, "#
        + #""clips": [{"id": "ID1", "start": 0.0, "end": 3.0}, ...]}"#

    /// The clips in order, each with its file from `files` (which has every clip's), ready to render.
    func segments(files: [String: URL]) -> [ReelSegment] {
        clips.map { ReelSegment(id: $0.id, file: files[$0.id]!, segment: $0.segment) }
    }

    func write(to file: URL) throws {
        try JSONOutput.write(self, to: file)
    }

    /// Parses and checks an edit file. Every problem is a `UsageError` saying what to fix. `subtitle`,
    /// `canvas` (portrait) and `quality` (1080) may be left out.
    public init(json data: Data) throws {
        let document = try ReelDocument(json: data, kind: .editFile)
        self.init(settings: document.settings,
                  clips: document.clips.map { Clip(id: $0.id, segment: $0.segment!) })
    }

    private enum CodingKeys: String, CodingKey { case version, clips }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decode(Int.self, forKey: .version)
        settings = try ReelSettings(from: decoder)
        clips = try container.decode([Clip].self, forKey: .clips)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(version, forKey: .version)
        try settings.encode(to: encoder)
        try container.encode(clips, forKey: .clips)
    }
}

/// A stretch of a clip, from `start` to `end` in seconds, that plays in the reel.
public struct Segment: Equatable, Sendable {
    public var start: Double
    public var end: Double

    public init(start: Double, end: Double) {
        self.start = start
        self.end = end
    }

    public var duration: Double { end - start }
}

/// Which document `compose-reel` reads a reel from: the edit file of a final run, or a draft's plan.
public enum ReelDocumentKind: Sendable {
    case editFile, plan

    /// "the edit file" or "the plan", for messages.
    var name: String { self == .editFile ? "the edit file" : "the plan" }
    var capitalName: String { self == .editFile ? "The edit file" : "The plan" }
    /// The option that names the document's file.
    var option: String { self == .editFile ? "--edit-from" : "--plan" }
    var shape: String { self == .editFile ? ReelEdit.shape : ReelPlan.shape }
    /// Whether a clip may leave its segment out, for the draft to choose.
    var segmentsOptional: Bool { self == .plan }

    /// What to give when the document or the --inputs list is missing.
    var missing: String {
        self == .editFile ? "Give an --edit-from file and the --inputs list of files for its clips."
                          : "Give a --plan file and the --inputs list of files for its clips."
    }
    var clipsShape: String {
        self == .editFile ? "{\"id\", \"start\", \"end\"}" : "{\"id\"}, with an optional \"start\" and \"end\""
    }
    func segmentNeeded(_ id: String) -> String {
        self == .editFile ? "Clip \(id) in the edit file needs a start and an end, in seconds."
                          : "Clip \(id) in the plan needs both a start and an end, in seconds, or neither."
    }
    /// What to do when none of the document's clips could be used.
    var noClipsAdvice: String {
        self == .editFile ? "Export the clips again or choose others." : "Choose other clips and draft again."
    }
}

/// The fields an edit file and a reel plan share, checked: title, subtitle, canvas, quality, and the
/// clips in order, each once, with a segment that an edit file must give and a plan may.
struct ReelDocument {
    typealias Kind = ReelDocumentKind

    struct Clip {
        var id: String
        var segment: Segment?
    }

    var settings: ReelSettings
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
        guard let fields = try? JSONDecoder().decode(Fields.self, from: data) else {
            throw UsageError("\(kind.capitalName) must be a JSON object: \(kind.shape)")
        }
        if kind == .editFile, let version = fields.version, version != ReelEdit.currentVersion {
            throw UsageError("The edit file is version \(version); this compose-reel reads version "
                             + "\(ReelEdit.currentVersion). Draft the reel again.")
        }
        guard let title = fields.title else { throw UsageError("\(kind.capitalName) needs a title.") }
        guard let entries = fields.clips, !entries.isEmpty else {
            throw UsageError("\(kind.capitalName)'s clips must list at least one clip: \(kind.clipsShape).")
        }
        var clips: [Clip] = []
        for (index, entry) in entries.enumerated() {
            guard let id = entry.id, !id.isEmpty else {
                throw UsageError("Clip \(index + 1) in \(kind.name) needs an id: its Photos ID.")
            }
            var segment: Segment?
            switch (entry.start, entry.end) {
            case let (start?, end?):
                guard start >= 0, end > start else {
                    throw UsageError("Clip \(id) in \(kind.name) must start at 0 s or later and end after it starts; "
                                     + "it runs from \(start) to \(end).")
                }
                segment = Segment(start: start, end: end)
            case (nil, nil) where kind.segmentsOptional:
                segment = nil
            default:
                throw UsageError(kind.segmentNeeded(id))
            }
            guard !clips.contains(where: { $0.id == id }) else {
                throw UsageError("\(kind.capitalName) lists clip \(id) more than once; a reel plays each clip once.")
            }
            clips.append(Clip(id: id, segment: segment))
        }
        settings = ReelSettings(
            title: title, subtitle: fields.subtitle ?? "",
            canvas: try ReelSettings.canvas(fields.canvas, default: .portrait, for: "canvas"),
            quality: try ClipQuality.parse(fields.quality.map(String.init), default: .hd1080, for: "quality"))
        self.clips = clips
    }
}

/// The record written beside a reel, named after the whole output file name (reel.mp4 gets
/// reel.mp4.manifest.json): the title, canvas and quality, and the clips played, in order, by Photos
/// ID with their segments.
public struct ReelManifest: ReelSettingsHolder, Codable, Equatable, Sendable {
    public static let currentVersion = 1

    public typealias Clip = ReelEdit.Clip

    public var version = ReelManifest.currentVersion
    public var settings: ReelSettings
    public var clips: [Clip]

    public init(settings: ReelSettings, clips: [Clip]) {
        self.settings = settings
        self.clips = clips
    }

    private enum CodingKeys: String, CodingKey { case version, clips }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decode(Int.self, forKey: .version)
        settings = try ReelSettings(from: decoder)
        clips = try container.decode([Clip].self, forKey: .clips)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(version, forKey: .version)
        try settings.encode(to: encoder)
        try container.encode(clips, forKey: .clips)
    }

    public static func read(from file: URL) throws -> ReelManifest {
        guard let data = FileManager.default.contents(atPath: file.path),
              let manifest = try? JSONDecoder().decode(ReelManifest.self, from: data) else {
            throw UsageError("\(file.path) is not a reel manifest.")
        }
        return manifest
    }

    func write(to file: URL) throws {
        try JSONOutput.write(self, to: file)
    }
}
