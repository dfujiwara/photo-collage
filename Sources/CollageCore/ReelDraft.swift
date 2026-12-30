import AVFoundation
import Foundation

/// The agent's reel plan: the title, canvas and quality, and the clips by Photos ID in the order they
/// play. A clip may give its segment as `start` and `end`; the draft chooses the others.
public struct ReelPlan: Equatable, Sendable {
    public struct Clip: Equatable, Sendable {
        public var id: String
        /// The segment the plan asks for, kept as written; nil leaves it to the draft.
        public var start: Double?
        public var end: Double?
    }

    public var title: String
    public var subtitle: String
    public var canvas: CollageCanvas
    public var quality: ClipQuality
    public var clips: [Clip]

    public var ids: [String] { clips.map(\.id) }

    static let shape = #"{"title": "...", "subtitle": "...", "canvas": "portrait", "quality": 1080, "#
        + #""clips": [{"id": "ID1"}, {"id": "ID2", "start": 1.0, "end": 4.0}, ...]}"#

    /// Parses and checks a plan. Every problem is a `UsageError` saying what to fix.
    public init(json data: Data) throws {
        let document = try ReelDocument(json: data, kind: .plan)
        title = document.title
        subtitle = document.subtitle
        canvas = document.canvas
        quality = document.quality
        clips = document.clips.map { Clip(id: $0.id, start: $0.segment?.start, end: $0.segment?.end) }
    }
}

/// `compose-reel --draft`: chooses each clip's segment and writes the edit file the final reel is
/// rendered from.
public struct ReelDraftRequest: Sendable {
    public static let defaultDuration = 45.0
    /// The long edge of the preview MP4, in pixels, whatever the quality.
    public static let previewMP4LongEdge = 640

    /// The draft's output path: the preview MP4. The edit file is written beside it, named after the
    /// whole file name.
    public var output: URL
    /// The plan as read, with any --canvas and --quality applied.
    public var plan: ReelPlan
    /// Each of the plan's clips' files, by Photos ID.
    public var files: [String: URL]
    /// The reel's target length in seconds.
    public var duration: Double
    /// Scores the moments of each clip whose segment the plan leaves to the draft.
    public var scoreSegments: SegmentScorer = { await VisionSegmentScorer.score($0, length: $1) }
    /// Finds the subject a clip's crop aims at in the preview MP4; on-device Vision unless replaced.
    public var detectSubjects: SubjectDetector = { VisionSubjects.detect(in: $0) }

    /// The preview MP4's dimensions: the canvas's shape, `previewMP4LongEdge` pixels on the long edge.
    public var previewMP4Size: PixelSize {
        reelPixelSize(canvas: plan.canvas, quality: plan.quality).scaled(toLongEdge: Self.previewMP4LongEdge)
    }

    /// The edit file beside the output: draft.mp4 gets draft.mp4.edit.json.
    public var edit: URL { output.appendingPathExtension("edit.json") }

    /// The storyboard beside the output: draft.mp4 gets draft.mp4.storyboard.jpg.
    public var storyboard: URL { output.appendingPathExtension("storyboard.jpg") }

    init(_ line: ReelCommandLine) throws {
        output = line.output
        guard line.options.values["--edit-from"] == nil else {
            throw UsageError("--draft chooses the segments from a --plan; give --edit-from only for the final reel.")
        }
        let missing = "Give a --plan file and the --inputs list of files for its clips."
        guard let planPath = line.options.values["--plan"], let planData = try line.contents("--plan") else {
            throw UsageError(missing)
        }
        do {
            plan = try ReelPlan(json: planData)
        } catch let error as UsageError {
            throw UsageError("Invalid --plan file \(planPath): \(error.message)")
        }
        plan.canvas = try line.canvas(default: plan.canvas)
        plan.quality = try line.quality(default: plan.quality)
        if let value = line.options.values["--duration"] {
            guard let seconds = Double(value), seconds.isFinite, seconds > 0 else {
                throw UsageError("--duration must be the reel's length in seconds, such as 45.")
            }
            duration = seconds
        } else {
            duration = Self.defaultDuration
        }
        files = try line.files(for: plan.ids, missing: missing, document: "the plan \(planPath)",
                               documentShort: "the plan")
    }

    /// Chooses the segments and writes the edit file.
    public func run() async throws -> ReelDraftResult {
        var candidates: [ReelSegmentChoice.Candidate] = []
        var notUsed: [ReelClipFailure] = []
        for clip in plan.clips {
            let file = files[clip.id]!
            guard let length = await Self.length(of: file) else {
                notUsed.append(.unreadable(clip.id))
                continue
            }
            if let start = clip.start, let end = clip.end {
                // Allow for a clip's length ending between frames, as the final render does.
                guard end <= length + 0.05 else {
                    notUsed.append(.segmentOutOfRange(clip.id, end: end, length: length))
                    continue
                }
                candidates.append(.init(id: clip.id, length: length, fixed: (start, end), scores: []))
                continue
            }
            guard length >= ReelSegmentChoice.shortestClip else {
                notUsed.append(.tooShort(clip.id, length: length))
                continue
            }
            candidates.append(.init(id: clip.id, length: length, fixed: nil,
                                    scores: await scoreSegments(file, length)))
        }
        let choice = ReelSegmentChoice.choose(candidates, target: duration)
        notUsed += choice.notUsed
        // Report in the plan's order.
        notUsed.sort { plan.ids.firstIndex(of: $0.id)! < plan.ids.firstIndex(of: $1.id)! }
        guard !choice.clips.isEmpty else { throw ReelDraftError.noClipsUsable(notUsed) }

        let record = ReelEdit(title: plan.title, subtitle: plan.subtitle, canvas: plan.canvas, quality: plan.quality,
                              clips: choice.clips)
        do {
            try JSONOutput.data(record, pretty: true).write(to: edit, options: .atomic)
        } catch {
            throw CollageError.cannotWrite(edit.path)
        }
        // The preview MP4 renders the way the final reel will: the same fit, subjects and title.
        let segments = record.clips.map { ReelSegment(id: $0.id, file: files[$0.id]!, start: $0.start, end: $0.end) }
        let outcome = try await ReelRender.render(segments, to: output, size: previewMP4Size,
                                                  detectSubjects: detectSubjects,
                                                  overlay: ReelTitle.overlay(title: record.title,
                                                                             subtitle: record.subtitle))
        // The storyboard's frames come from the preview MP4, so the agent sees them as the reel shows them.
        try await ReelStoryboard.write(from: output, rows: zip(outcome.used, outcome.placed).map {
            ReelStoryboard.Row(start: $0.start, end: $0.end, placed: $1)
        }, frameSize: previewMP4Size, to: storyboard)
        let total = choice.clips.reduce(0) { $0 + $1.duration }
        return ReelDraftResult(edit: edit, storyboard: storyboard, previewMP4: output, duration: total,
                               target: duration, used: choice.clips.count, notUsed: notUsed)
    }

    private static func length(of file: URL) async -> Double? {
        let asset = AVURLAsset(url: file)
        guard (try? await asset.loadTracks(withMediaType: .video).first) != nil,
              let length = try? await asset.load(.duration), length.seconds > 0 else { return nil }
        return length.seconds
    }
}

/// What `compose-reel --draft` wrote.
public struct ReelDraftResult: Equatable {
    /// The edit file.
    public let edit: URL
    /// The storyboard JPEG: a row per clip of the first, middle and last frames of its segment, for the agent.
    public let storyboard: URL
    /// The low-resolution preview MP4 of the reel the edit file describes, for the user to watch.
    public let previewMP4: URL
    /// The length of the reel the edit file describes, in seconds.
    public let duration: Double
    /// The --duration asked for.
    public let target: Double
    /// How many clips the edit file plays.
    public let used: Int
    /// The plan's clips left out, with reasons.
    public let notUsed: [ReelClipFailure]

    /// How many seconds short of the target the reel is, when the usable clips run short.
    public var shortfall: Double { max(0, ((target - duration) * 1000).rounded() / 1000) }

    /// `{status, edit, storyboard, previewMP4, duration, target, shortfall, used, notUsed}`.
    public func json() throws -> String {
        struct Result: Encodable {
            let status = "ok"
            let edit: String
            let storyboard: String
            let previewMP4: String
            let duration: Double
            let target: Double
            let shortfall: Double
            let used: Int
            let notUsed: [ReelClipFailure]

            enum CodingKeys: CodingKey { case status, edit, storyboard, previewMP4, duration, target, shortfall, used, notUsed }
        }
        return try JSONOutput.string(Result(edit: edit.path, storyboard: storyboard.path, previewMP4: previewMP4.path, duration: (duration * 1000).rounded() / 1000,
                                            target: target, shortfall: shortfall, used: used, notUsed: notUsed))
    }

    /// The failure to exit with when clips were left out, or nil when every clip was used.
    public var failure: PhotosFailure? {
        guard !notUsed.isEmpty else { return nil }
        return .partial("\(notUsed.count) of \(used + notUsed.count) clips were left out of the draft; "
                        + "see notUsed in the JSON output.")
    }
}

public enum ReelDraftError: LocalizedError, Equatable {
    /// Every clip was left out; the reasons, since no JSON result is printed.
    case noClipsUsable([ReelClipFailure])

    public var errorDescription: String? {
        switch self {
        case .noClipsUsable(let failures):
            let reasons = failures.map { "\($0.id) (\($0.reason))" }.joined(separator: ", ")
            return "None of the plan's clips could be used: \(reasons). Choose other clips and draft again."
        }
    }
}

extension ReelClipFailure {
    static func tooShort(_ id: String, length: Double) -> ReelClipFailure {
        ReelClipFailure(id: id, reason: "too_short",
                        message: String(format: "The clip is only %.2f s long; a reel needs at least %.0f s of it. "
                                        + "Choose another clip.", length, ReelSegmentChoice.shortestClip))
    }

    static func noRoom(_ id: String, target: Double) -> ReelClipFailure {
        ReelClipFailure(id: id, reason: "no_room",
                        message: String(format: "A %g s reel has no room for the clip at %g s or more a clip, and it "
                                        + "scored lower than the clips kept. Leave it out, or draft a longer reel.",
                                        target, ReelSegmentChoice.shortestShare))
    }

    static func noUsableSegment(_ id: String) -> ReelClipFailure {
        ReelClipFailure(id: id, reason: "no_usable_segment",
                        message: "No part of the clip is sharp and steady enough to use. Choose another clip.")
    }
}

/// Divides a reel's target length among its clips and picks each one's best-scoring stretch.
enum ReelSegmentChoice {
    /// A clip's share of the reel is at least this long, or the whole clip when it is shorter...
    static let shortestShare = 2.0
    /// ...and grows up to this long when the clips run short. It never exceeds the clip itself.
    static let longestShare = 5.0
    /// Clips shorter than this, in seconds, are left out.
    static let shortestClip = 1.0
    /// A clip whose best stretch scores below this, on average, has no usable segment.
    static let lowestScore = 0.05
    /// Segment starts are tried this far apart, in seconds.
    static let step = 0.05

    struct Candidate {
        var id: String
        var length: Double
        /// The plan's own segment, kept as written.
        var fixed: (start: Double, end: Double)?
        var scores: [FrameScore]
    }

    struct Choice {
        var clips: [ReelEdit.Clip]
        var notUsed: [ReelClipFailure]
    }

    static func choose(_ candidates: [Candidate], target: Double) -> Choice {
        var notUsed: [ReelClipFailure] = []
        // Each scored clip's best score: the mean score of its best stretch at the shortest share.
        var bestScore: [String: Double] = [:]
        for candidate in candidates where candidate.fixed == nil {
            let best = bestStretch(of: candidate, seconds: min(candidate.length, shortestShare))
            if best.score < lowestScore {
                notUsed.append(.noUsableSegment(candidate.id))
            } else {
                bestScore[candidate.id] = best.score
            }
        }
        let fixedTotal = candidates.compactMap(\.fixed).reduce(0) { $0 + ($1.end - $1.start) }
        let room = max(0, target - fixedTotal)
        // Keep the best-scoring clips while they fit at the shortest share; leave out the rest.
        let ranked = candidates.enumerated().filter { bestScore[$0.element.id] != nil }
            .sorted { (bestScore[$0.element.id]!, -$0.offset) > (bestScore[$1.element.id]!, -$1.offset) }
            .map(\.element)
        var kept: Set<String> = [], needed = 0.0, full = false
        for candidate in ranked {
            let floor = min(candidate.length, shortestShare)
            full = full || needed + floor > room + 1e-9
            if full {
                notUsed.append(.noRoom(candidate.id, target: target))
            } else {
                kept.insert(candidate.id)
                needed += floor
            }
        }
        let usable = candidates.filter { $0.fixed != nil || kept.contains($0.id) }
        let scored = usable.filter { $0.fixed == nil }
        let shares = divide(room, among: scored.map { (weight: 0.5 + bestScore[$0.id]!, length: $0.length) })

        var clips: [ReelEdit.Clip] = []
        var index = 0
        for candidate in usable {
            if let fixed = candidate.fixed {
                clips.append(ReelEdit.Clip(id: candidate.id, start: fixed.start, end: fixed.end))
                continue
            }
            let seconds = shares[index]
            index += 1
            let start = bestStretch(of: candidate, seconds: seconds).start
            clips.append(ReelEdit.Clip(id: candidate.id, start: rounded(start), end: rounded(start + seconds)))
        }
        return Choice(clips: clips, notUsed: notUsed)
    }

    /// Shares of `total` seconds in proportion to each clip's weight, each between the shortest and
    /// longest share and never longer than its clip. When the clips run short every clip gets as much
    /// as it can, and the shares fall short of `total`. `choose` leaves out clips until every share
    /// can be at least the shortest.
    static func divide(_ total: Double, among clips: [(weight: Double, length: Double)]) -> [Double] {
        guard !clips.isEmpty else { return [] }
        func shares(_ scale: Double) -> [Double] {
            clips.map { clip in
                min(max(scale * clip.weight, min(clip.length, shortestShare)), min(clip.length, longestShare))
            }
        }
        var low = 0.0, high = longestShare / clips.map(\.weight).min()!
        guard shares(high).reduce(0, +) > total else { return shares(high) }
        for _ in 0..<60 {
            let middle = (low + high) / 2
            if shares(middle).reduce(0, +) < total { low = middle } else { high = middle }
        }
        return shares(high)
    }

    /// The start and mean score of the best `seconds`-long stretch of a clip. Among equally good
    /// stretches, the one nearest the middle of the clip.
    static func bestStretch(of candidate: Candidate, seconds: Double) -> (start: Double, score: Double) {
        let latest = max(0, candidate.length - seconds)
        let middle = latest / 2
        var best = (start: middle, score: -1.0)
        for start in stride(from: 0.0, through: latest + 1e-9, by: step).map({ min($0, latest) }) + [middle] {
            let inside = candidate.scores.filter { $0.time >= start - 1e-9 && $0.time <= start + seconds + 1e-9 }
            let score = inside.isEmpty ? 0 : inside.reduce(0) { $0 + $1.score } / Double(inside.count)
            if score > best.score + 1e-9
                || (abs(score - best.score) <= 1e-9 && abs(start - middle) < abs(best.start - middle)) {
                best = (start, score)
            }
        }
        return best
    }

    private static func rounded(_ seconds: Double) -> Double { (seconds * 1000).rounded() / 1000 }
}
