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
}

/// An edit file: the reel's title, canvas and quality, and its clips in order by Photos ID, each with
/// the segment to play and any date label. `compose-reel --edit-from` renders it exactly as written.
/// Version 2 added the date labels; a version 1 edit file still reads, with none.
public struct ReelEdit: ReelRecord, Equatable, Sendable {
    public static let currentVersion = 2
    /// The edit file versions this compose-reel reads.
    static let readableVersions = 1...currentVersion

    /// One clip's segment, the seconds from `start` to `end` of the clip, and the date label drawn
    /// over it, exactly as written, if it has one.
    public struct Clip: Codable, Equatable, Sendable {
        public var id: String
        public var start: Double
        public var end: Double
        public var label: String?

        public init(id: String, start: Double, end: Double, label: String? = nil) {
            self.id = id
            self.start = start
            self.end = end
            self.label = label
        }

        public init(id: String, segment: Segment, label: String? = nil) {
            self.init(id: id, start: segment.start, end: segment.end, label: label)
        }

        public var segment: Segment { Segment(start: start, end: end) }
        public var duration: Double { segment.duration }
    }

    public var version: Int
    public var settings: ReelSettings
    public var clips: [Clip]

    public init(version: Int = currentVersion, settings: ReelSettings, clips: [Clip]) {
        self.version = version
        self.settings = settings
        self.clips = clips
    }

    public var ids: [String] { clips.map(\.id) }

    static let shape = #"{"version": 2, "title": "...", "subtitle": "...", "canvas": "portrait", "quality": 1080, "#
        + #""clips": [{"id": "ID1", "start": 0.0, "end": 3.0, "label": "Dec 24"}, ...]}"#

    /// The clips in order, each with its file from `files` (which has every clip's), ready to render.
    /// The opening clip carries the title as its overlay, and each clip with a date label carries it.
    func reelClips(files: [String: URL]) -> [ReelClip] {
        let title = settings.titleOverlay
        return clips.enumerated().map { index, clip in
            let overlays = [index == 0 ? title : nil, clip.label.flatMap(ReelDateLabel.overlay)].compactMap { $0 }
            let overlay: ReelOverlay? = overlays.count > 1
                ? { frame, time, length in overlays.reduce(frame) { $1($0, time, length) } }
                : overlays.first
            return ReelClip(id: clip.id, file: files[clip.id]!, segment: clip.segment, overlay: overlay)
        }
    }

    func write(to file: URL) throws {
        try JSONOutput.write(self, to: file)
    }

    /// Parses and checks an edit file. Every problem is a `UsageError` saying what to fix. `version`
    /// (the current one), `subtitle`, `canvas` (portrait), `quality` (1080) and each clip's `label`
    /// may be left out. A version 1 edit file reads with no labels.
    public init(json data: Data) throws {
        let document = try ReelDocument(json: data, kind: .editFile)
        self.init(settings: document.settings,
                  clips: document.clips.map { Clip(id: $0.id, segment: $0.segment!, label: $0.label) })
    }
}

/// An edit file or a manifest: a version, the reel's settings and its clips with their segments. In
/// JSON the settings are top-level fields beside the version and the clips, not an object of their own.
public protocol ReelRecord: Codable {
    var version: Int { get }
    var settings: ReelSettings { get }
    var clips: [ReelEdit.Clip] { get }

    init(version: Int, settings: ReelSettings, clips: [ReelEdit.Clip])
}

private enum ReelRecordKeys: String, CodingKey { case version, clips }

extension ReelRecord {
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: ReelRecordKeys.self)
        self.init(version: try container.decode(Int.self, forKey: .version),
                  settings: try ReelSettings(from: decoder),
                  clips: try container.decode([ReelEdit.Clip].self, forKey: .clips))
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: ReelRecordKeys.self)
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
        /// An edit file clip's date label; always nil in a plan or a version 1 edit file.
        var label: String?
        /// A plan clip's capture date; always nil in an edit file.
        var date: ReelCaptureDate?
    }

    var settings: ReelSettings
    var clips: [Clip]

    init(json data: Data, kind: Kind) throws {
        struct Fields: Decodable {
            struct Clip: Decodable {
                let id: String?
                let start: Double?
                let end: Double?
                let label: String?
                let date: String?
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
        let versions = ReelEdit.readableVersions
        if kind == .editFile, let version = fields.version, !versions.contains(version) {
            throw UsageError("The edit file is version \(version); this compose-reel reads versions "
                             + "\(versions.lowerBound) to \(versions.upperBound). Draft the reel again.")
        }
        // Date labels came with version 2 of the edit file; plans carry none.
        let readsLabels = kind == .editFile && (fields.version ?? ReelEdit.currentVersion) >= 2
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
            let label = readsLabels ? entry.label.flatMap { $0.isEmpty ? nil : $0 } : nil
            var date: ReelCaptureDate?
            if kind == .plan, let text = entry.date {
                guard let parsed = ReelCaptureDate(iso: text) else {
                    throw UsageError("Clip \(id) in the plan has the date \"\(text)\", which is not ISO 8601. Copy it "
                                     + "from photos search, such as 2026-12-24 or 2026-12-24T09:30:00-08:00.")
                }
                date = parsed
            }
            clips.append(Clip(id: id, segment: segment, label: label, date: date))
        }
        settings = ReelSettings(
            title: title, subtitle: fields.subtitle ?? "",
            canvas: try CollageCanvas.parse(fields.canvas, default: .portrait, for: "canvas"),
            quality: try ClipQuality.parse(fields.quality.map(String.init), default: .hd1080, for: "quality"))
        self.clips = clips
    }
}

/// The record written beside a reel, named after the whole output file name (reel.mp4 gets
/// reel.mp4.manifest.json): the title, canvas and quality, and the clips played, in order, by Photos
/// ID with their segments.
public struct ReelManifest: ReelRecord, Equatable, Sendable {
    public static let currentVersion = 1

    public typealias Clip = ReelEdit.Clip

    public var version: Int
    public var settings: ReelSettings
    public var clips: [Clip]

    public init(version: Int = currentVersion, settings: ReelSettings, clips: [Clip]) {
        self.version = version
        self.settings = settings
        self.clips = clips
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
