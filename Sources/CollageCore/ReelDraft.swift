import AVFoundation
import Foundation

/// The agent's reel plan: the title, canvas and quality, and the clips by Photos ID in the order they
/// play. A clip may give its segment as `start` and `end`; the draft chooses the others.
public struct ReelPlan: Equatable, Sendable {
    public struct Clip: Equatable, Sendable {
        public var id: String
        /// The segment the plan asks for, kept as written; nil leaves it to the draft.
        public var segment: Segment?
        /// When the clip was captured, copied from `photos search`; nil when the plan leaves it out.
        public var date: ReelCaptureDate?
    }

    public var settings: ReelSettings
    public var clips: [Clip]

    public var ids: [String] { clips.map(\.id) }

    static let shape = #"{"title": "...", "subtitle": "...", "canvas": "portrait", "quality": 1080, "#
        + #""clips": [{"id": "ID1"}, {"id": "ID2", "start": 1.0, "end": 4.0}, ...]}"#

    /// Parses and checks a plan. Every problem is a `UsageError` saying what to fix.
    public init(json data: Data) throws {
        let document = try ReelDocument(json: data, kind: .plan) { entry, id -> ReelCaptureDate? in
            guard let text = entry.date else { return nil }
            guard let date = ReelCaptureDate(iso: text) else {
                throw UsageError("Clip \(id) in the plan has the date \"\(text)\", which is not ISO 8601. Copy it "
                                 + "from photos search, such as 2026-12-24 or 2026-12-24T09:30:00-08:00.")
            }
            return date
        }
        settings = document.settings
        clips = document.clips.map { Clip(id: $0.id, segment: $0.segment, date: $0.detail) }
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
    /// The plan as read.
    public var plan: ReelPlan
    /// Each of the plan's clips' files, by Photos ID.
    public var files: [String: URL]
    /// The reel's target length in seconds.
    public var duration: Double
    /// Scores the moments of each clip whose segment the plan leaves to the draft:
    /// `VisionSegmentScorer`, finding faces with `findFaces`, unless replaced.
    public var scoreSegments: SegmentScorer {
        get {
            replacedScorer ?? { [findFaces] clip, length in
                await VisionSegmentScorer.score(clip, length: length, findFaces: findFaces)
            }
        }
        set { replacedScorer = newValue }
    }
    private var replacedScorer: SegmentScorer?
    /// Finds the faces the draft's own scorer favours; on-device Vision unless replaced.
    public var findFaces: FaceFinder = { VisionFaces.find(in: $0) }
    /// Finds the subject a clip's crop aims at in the preview MP4; on-device Vision unless replaced.
    public var detectSubjects: SubjectDetector = { VisionSubjects.detect(in: $0) }
    /// The locale the date labels are written in; the Mac's unless replaced.
    public var locale: Locale = .current
    /// The time zone whose calendar days the date labels follow; the Mac's unless replaced.
    public var timeZone: TimeZone = .current

    /// The preview MP4's dimensions: the canvas's shape, `previewMP4LongEdge` pixels on the long edge.
    public var previewMP4Size: PixelSize {
        plan.settings.pixelSize.scaled(toLongEdge: Self.previewMP4LongEdge)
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
        guard let planPath = line.options.values["--plan"], let planData = try line.contents("--plan") else {
            throw UsageError(ReelDocumentKind.plan.missing)
        }
        do {
            plan = try ReelPlan(json: planData)
        } catch let error as UsageError {
            throw UsageError("Invalid --plan file \(planPath): \(error.message)")
        }
        if let value = line.options.values["--duration"] {
            guard let seconds = Double(value), seconds.isFinite, seconds > 0 else {
                throw UsageError("--duration must be the reel's length in seconds, such as 45.")
            }
            duration = seconds
        } else {
            duration = Self.defaultDuration
        }
        files = try line.files(for: plan.ids, of: .plan)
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
            if let segment = clip.segment {
                // Allow for a clip's length ending between frames, as the final render does.
                guard segment.end <= length + 0.05 else {
                    notUsed.append(.segmentOutOfRange(clip.id, end: segment.end, length: length))
                    continue
                }
                candidates.append(.init(id: clip.id, length: length, fixed: segment, scores: []))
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
        guard !choice.clips.isEmpty else { throw ReelError.noClipsUsable(.plan, inPlanOrder(notUsed)) }

        // The preview MP4 renders the way the final reel will: the same fit, subjects, title and date
        // labels. A clip it cannot render is left out with the render's reason, so the edit file, and
        // the final reel, play what the user watched. The labels are chosen from the clips played, so
        // when leaving one out changes them, the preview MP4 renders again with the new ones.
        var dates: [String: ReelCaptureDate] = [:]
        for clip in plan.clips { dates[clip.id] = clip.date }
        /// The clips with the date labels chosen for them from the plan's dates.
        func labelled(_ clips: [ReelEdit.Clip]) -> [ReelEdit.Clip] {
            ReelDateLabelChoice.label(clips, dates: dates, locale: locale, timeZone: timeZone)
        }
        var played = labelled(choice.clips)
        var outcome: ReelRender.Outcome
        var labelsChanged: Bool
        repeat {
            do {
                outcome = try await ReelRender.render(ReelEdit(settings: plan.settings, clips: played)
                                                        .reelClips(files: files),
                                                      to: output, size: previewMP4Size, detectSubjects: detectSubjects)
            } catch ReelError.noClipsUsable(_, let dropped) {
                throw ReelError.noClipsUsable(.plan, inPlanOrder(notUsed + dropped))
            }
            notUsed += outcome.notUsed
            let rendered = Set(outcome.used.map(\.id))
            let kept = played.filter { rendered.contains($0.id) }
            played = labelled(kept)
            // Render again only when leaving a clip out changed the labels.
            labelsChanged = played != kept
        } while labelsChanged
        let record = ReelEdit(settings: plan.settings, clips: played)
        try record.write(to: edit)
        // The storyboard's frames come from the preview MP4, so the agent sees them as the reel shows them.
        // The used clips are the record's clips, in order, so each row takes its clip's date label.
        // The last row carries the end fade, so its last frame comes from before it and shows what the reel ends on.
        let lastRow = outcome.used.count - 1
        let rows = zip(zip(outcome.used, outcome.placed), record.clips).enumerated().map { index, row in
            let ((clip, placed), recorded) = row
            return ReelStoryboard.Row(start: clip.segment.start, end: clip.segment.end, placed: placed,
                                      label: recorded.label, endFade: index == lastRow ? outcome.endFade : nil)
        }
        try await ReelStoryboard.write(from: output, rows: rows, frameSize: previewMP4Size, to: storyboard)
        let total = record.clips.reduce(0) { $0 + $1.duration }
        return ReelDraftResult(edit: edit, storyboard: storyboard, previewMP4: output, duration: total,
                               target: duration, used: record.clips.count, notUsed: inPlanOrder(notUsed))
    }

    /// Clips left out, reported in the plan's order.
    private func inPlanOrder(_ failures: [ReelClipFailure]) -> [ReelClipFailure] {
        failures.sorted { plan.ids.firstIndex(of: $0.id)! < plan.ids.firstIndex(of: $1.id)! }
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
    public var shortfall: Double { max(0, (target - duration).toMilliseconds) }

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
        return try JSONOutput.string(Result(edit: edit.path, storyboard: storyboard.path, previewMP4: previewMP4.path,
                                            duration: duration.toMilliseconds,
                                            target: target, shortfall: shortfall, used: used, notUsed: notUsed))
    }

    /// The failure to exit with when clips were left out, or nil when every clip was used.
    public var failure: PhotosFailure? {
        guard !notUsed.isEmpty else { return nil }
        return .partial("\(notUsed.count) of \(used + notUsed.count) clips were left out of the draft; "
                        + "see notUsed in the JSON output.")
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
