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
///
/// The manifest written beside a reel, named after the whole output file name (reel.mp4 gets
/// reel.mp4.manifest.json), has the same shape at its own version: the clips played, in order. In
/// JSON the settings are top-level fields beside the version and the clips, not an object of their own.
public struct ReelEdit: Codable, Equatable, Sendable {
    public static let currentVersion = 2
    /// The version of the manifest beside a reel.
    public static let manifestVersion = 1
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

    /// The manifest beside a reel that played `clips` with these settings.
    static func manifest(settings: ReelSettings, clips: [Clip]) -> ReelEdit {
        ReelEdit(version: manifestVersion, settings: settings, clips: clips)
    }

    /// Reads the manifest beside a reel.
    public static func readManifest(from file: URL) throws -> ReelEdit {
        guard let data = FileManager.default.contents(atPath: file.path),
              let manifest = try? JSONDecoder().decode(ReelEdit.self, from: data) else {
            throw UsageError("\(file.path) is not a reel manifest.")
        }
        return manifest
    }

    func write(to file: URL) throws {
        try JSONOutput.write(self, to: file)
    }

    private enum CodingKeys: String, CodingKey { case version, clips }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(version: try container.decode(Int.self, forKey: .version),
                  settings: try ReelSettings(from: decoder),
                  clips: try container.decode([Clip].self, forKey: .clips))
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(version, forKey: .version)
        try settings.encode(to: encoder)
        try container.encode(clips, forKey: .clips)
    }

    /// Parses and checks an edit file. Every problem is a `UsageError` saying what to fix. `version`
    /// (the current one), `subtitle`, `canvas` (portrait), `quality` (1080) and each clip's `label`
    /// may be left out. A version 1 edit file reads with no labels.
    public init(json data: Data) throws {
        let document = try ReelDocument(json: data, kind: .editFile) { entry, _, version in
            // Date labels came with version 2 of the edit file.
            (version ?? Self.currentVersion) >= 2 ? entry.label.flatMap { $0.isEmpty ? nil : $0 } : nil
        }
        self.init(settings: document.settings,
                  clips: document.clips.map { Clip(id: $0.id, segment: $0.segment!, label: $0.detail) })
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

/// A clip's fields as written in an edit file or a plan, unchecked.
struct ReelDocumentEntry: Decodable {
    let id: String?
    let start: Double?
    let end: Double?
    /// An edit file's date label.
    let label: String?
    /// A plan's capture date.
    let date: String?
}

/// An edit file's or a plan's fields as written, unchecked.
private struct ReelDocumentFields: Decodable {
    let version: Int?
    let title: String?
    let subtitle: String?
    let canvas: String?
    let quality: Int?
    let clips: [ReelDocumentEntry]?
}

/// The fields an edit file and a reel plan share, checked: title, subtitle, canvas, quality, and the
/// clips in order, each once, with a segment that an edit file must give and a plan may. Each clip
/// also carries a `Detail` that only one of them has, read by the closure the document is parsed with:
/// an edit file's date label, or a plan's capture date.
struct ReelDocument<Detail> {
    typealias Kind = ReelDocumentKind

    struct Clip {
        var id: String
        var segment: Segment?
        var detail: Detail
    }

    var settings: ReelSettings
    var clips: [Clip]

    /// `detail` reads a clip's own detail from its entry, given its checked id and the document's
    /// version, if it gives one; it throws a `UsageError` when the detail is wrong.
    init(json data: Data, kind: Kind,
         detail: (_ entry: ReelDocumentEntry, _ id: String, _ version: Int?) throws -> Detail) throws {
        guard let fields = try? JSONDecoder().decode(ReelDocumentFields.self, from: data) else {
            throw UsageError("\(kind.capitalName) must be a JSON object: \(kind.shape)")
        }
        let versions = ReelEdit.readableVersions
        if kind == .editFile, let version = fields.version, !versions.contains(version) {
            throw UsageError("The edit file is version \(version); this compose-reel reads versions "
                             + "\(versions.lowerBound) to \(versions.upperBound). Draft the reel again.")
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
            clips.append(Clip(id: id, segment: segment, detail: try detail(entry, id, fields.version)))
        }
        settings = ReelSettings(
            title: title, subtitle: fields.subtitle ?? "",
            canvas: try CollageCanvas.parse(fields.canvas, default: .portrait, for: "canvas"),
            quality: try ClipQuality.parse(fields.quality.map(String.init), default: .hd1080, for: "quality"))
        self.clips = clips
    }
}
