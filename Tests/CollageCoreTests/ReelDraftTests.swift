import CollageCore
import CoreGraphics
import Foundation
import Testing
import os

/// A stub segment scorer: each clip, by file name, scores `score(t)` at every quarter second.
private func scorer(_ table: [String: @Sendable (Double) -> Double]) -> SegmentScorer {
    { clip, length in
        guard let score = table[clip.lastPathComponent] else { return [] }
        return stride(from: 0.0, through: length, by: 0.25).map { FrameScore(time: $0, score: score($0)) }
    }
}

private func everywhere(_ value: Double) -> @Sendable (Double) -> Double { { _ in value } }

extension ReelWork {
    /// A reel plan of clips `(id, start, end)` in order; a nil start and end leaves the segment to the
    /// draft. The clips in `dates` have those dates.
    @discardableResult
    func plan(
        _ clips: [(String, Double?, Double?)], dates: [String: String] = [:], canvas: String = "portrait",
        quality: Int = 1080, name: String = "plan.json"
    ) throws -> URL {
        let entries = clips.map { clip in
            let date = dates[clip.0].map { #", "date": "\#($0)""# } ?? ""
            guard let start = clip.1, let end = clip.2 else { return #"{"id": "\#(clip.0)"\#(date)}"# }
            return #"{"id": "\#(clip.0)", "start": \#(start), "end": \#(end)\#(date)}"#
        }
        return try write(
            name,
            """
            {"title": "Spring", "subtitle": "April 2026", "canvas": "\(canvas)", "quality": \(quality),
             "clips": [\(entries.joined(separator: ", "))]}
            """)
    }

    func draft(_ line: String, scores: [String: @Sendable (Double) -> Double]) throws -> ReelDraftRequest {
        guard case .draft(var request) = try parse(line) else {
            Issue.record("expected a draft request for \(line)")
            throw CancellationError()
        }
        request.scoreSegments = scorer(scores)
        request.detectSubjects = noSubjects
        return request
    }
}

extension ReelWork {
    /// Drafts a plan of clips C1, C2, ... in order, each playing `seconds` of one 6 s clip, with
    /// `dates` (nil leaves a clip's out), formatting in `locale` and `timeZone`. Returns the edit
    /// file's date labels, a clip at a time.
    func draftLabels(
        _ dates: [String?], seconds: Double = 4.5, locale: String = "en_US",
        timeZone: String = "America/Los_Angeles"
    ) async throws -> [String?] {
        try readEdit(try await draftLabelled(dates, seconds: seconds, locale: locale, timeZone: timeZone).edit)
            .clips.map(\.label)
    }

    /// Drafts the plan `draftLabels` describes and returns the draft.
    func draftLabelled(
        _ dates: [String?], seconds: Double = 4.5, locale: String = "en_US",
        timeZone: String = "America/Los_Angeles"
    ) async throws -> ReelDraftResult {
        try await clip("a.mov", seconds: 6, bands: [.red], tone: false)
        let ids = dates.indices.map { "C\($0 + 1)" }
        try write("clips.json", "[" + ids.map { #"{"id":"\#($0)","path":"a.mov"}"# }.joined(separator: ",") + "]")
        var given: [String: String] = [:]
        for (id, date) in zip(ids, dates) { given[id] = date }
        try plan(ids.map { ($0, 0.5, 0.5 + seconds) }, dates: given)
        var request = try draft(
            "--draft --output d.mp4 --plan plan.json --inputs clips.json "
                + "--duration \(seconds * Double(dates.count))", scores: [:])
        request.locale = Locale(identifier: locale)
        request.timeZone = try #require(TimeZone(identifier: timeZone))
        return try await request.run()
    }
}

/// The usage error for a plan's clip A with a `date` that is not ISO 8601.
private func notISO8601(_ date: String) -> String {
    "Clip A in the plan has the date \"\(date)\", which is not ISO 8601. Copy it from photos search, "
        + "such as 2026-12-24 or 2026-12-24T09:30:00-08:00."
}

private func readEdit(_ url: URL) throws -> ReelEdit {
    try ReelEdit(json: try #require(FileManager.default.contents(atPath: url.path)))
}

/// Serialized like the other reel suites: they write video.
@Suite(.serialized) struct ReelDraftTests {
    @Test func aDraftDividesTheTargetLengthAmongThePlansClipsAndWritesTheEditFileBesideTheOutput() async throws {
        let work = try ReelWork()
        for name in ["a", "b", "c"] { try await work.clip("\(name).mov", seconds: 6, bands: [.red], tone: false) }
        try work.write(
            "clips.json", #"[{"id":"C","path":"c.mov"},{"id":"A","path":"a.mov"},{"id":"B","path":"b.mov"}]"#)
        try work.plan([("B", nil, nil), ("A", nil, nil), ("C", nil, nil)], canvas: "square", quality: 2160)

        let request = try work.draft(
            "--draft --output draft.mp4 --plan plan.json --inputs clips.json --duration 9",
            scores: ["a.mov": everywhere(0.5), "b.mov": everywhere(0.5), "c.mov": everywhere(0.5)])
        let result = try await request.run()

        #expect(result.edit == work.file("draft.mp4.edit.json"))
        let edit = try readEdit(result.edit)
        #expect(edit.settings.title == "Spring" && edit.settings.subtitle == "April 2026")
        #expect(edit.settings.canvas == .square && edit.settings.quality == .uhd2160)
        #expect(edit.ids == ["B", "A", "C"])
        // Equal scores: equal shares, each from the middle of its clip.
        for clip in edit.clips {
            #expect(abs(clip.start - 1.5) < 0.01 && abs(clip.end - 4.5) < 0.01, "\(clip)")
        }
        #expect(abs(result.duration - 9) < 0.01 && result.target == 9 && result.shortfall == 0)
        #expect(result.used == 3 && result.notUsed.isEmpty && result.failure == nil)
    }

    @Test func betterScoringClipsGetLongerSharesOfAboutTwoToFiveSeconds() async throws {
        let work = try ReelWork()
        for name in ["a", "b", "c"] { try await work.clip("\(name).mov", seconds: 8, bands: [.red], tone: false) }
        try work.write(
            "clips.json", #"[{"id":"A","path":"a.mov"},{"id":"B","path":"b.mov"},{"id":"C","path":"c.mov"}]"#)
        try work.plan([("A", nil, nil), ("B", nil, nil), ("C", nil, nil)])

        let result = try await work.draft(
            "--draft --output d.mp4 --plan plan.json --inputs clips.json --duration 9",
            scores: [
                "a.mov": everywhere(0.9), "b.mov": everywhere(0.5),
                "c.mov": everywhere(0.2),
            ]
        ).run()
        let shares = try readEdit(result.edit).clips.map(\.duration)
        #expect(shares[0] > shares[1] && shares[1] > shares[2], "\(shares)")
        #expect(shares.allSatisfy { $0 >= 2 - 0.01 && $0 <= 5 + 0.01 }, "\(shares)")
        #expect(abs(shares.reduce(0, +) - 9) < 0.01)
    }

    @Test func eachSegmentIsTheBestScoringStretchOfItsClip() async throws {
        let work = try ReelWork()
        try await work.clip("a.mov", seconds: 10, bands: [.red], tone: false)
        try work.write("clips.json", #"[{"id":"A","path":"a.mov"}]"#)
        try work.plan([("A", nil, nil)])

        // Shaky and blurred except from 6 s to 9 s.
        let result = try await work.draft(
            "--draft --output d.mp4 --plan plan.json --inputs clips.json --duration 3",
            scores: ["a.mov": { (6..<9).contains($0) ? 0.9 : 0.2 }]
        ).run()
        let clip = try #require(try readEdit(result.edit).clips.first)
        #expect(clip.start >= 5.75 && clip.end <= 9.25 && abs(clip.duration - 3) < 0.01, "\(clip)")
    }

    @Test func aPlansOwnStartAndEndAreKeptAsWritten() async throws {
        let work = try ReelWork()
        for name in ["a", "b", "c"] { try await work.clip("\(name).mov", seconds: 8, bands: [.red], tone: false) }
        try work.write(
            "clips.json", #"[{"id":"A","path":"a.mov"},{"id":"B","path":"b.mov"},{"id":"C","path":"c.mov"}]"#)
        // Scoring would put A's segment late; the plan wants its opening second and a half.
        try work.plan([("A", 0.25, 1.75), ("B", nil, nil), ("C", nil, nil)])
        let result = try await work.draft(
            "--draft --output d.mp4 --plan plan.json --inputs clips.json --duration 9",
            scores: [
                "a.mov": { $0 > 5 ? 1 : 0.2 }, "b.mov": everywhere(0.5),
                "c.mov": everywhere(0.5),
            ]
        ).run()
        let clips = try readEdit(result.edit).clips
        #expect(clips[0] == ReelEdit.Clip(id: "A", start: 0.25, end: 1.75))
        // The rest of the target is shared among the others.
        #expect(abs(clips[1].duration - 3.75) < 0.01 && abs(clips[2].duration - 3.75) < 0.01, "\(clips)")
        #expect(abs(result.duration - 9) < 0.01)
    }

    @Test func shortClipsStretchSharesToAboutFiveSecondsButNeverPastAClipAndThenTheReelIsShorter() async throws {
        let work = try ReelWork()
        // Two Live Photo-length clips and one longer video.
        try await work.clip("a.mov", seconds: 3, bands: [.red], tone: false)
        try await work.clip("b.mov", seconds: 3, bands: [.green], tone: false)
        try await work.clip("c.mov", seconds: 12, bands: [.blue], tone: false)
        try work.write(
            "clips.json", #"[{"id":"A","path":"a.mov"},{"id":"B","path":"b.mov"},{"id":"C","path":"c.mov"}]"#)
        try work.plan([("A", nil, nil), ("B", nil, nil), ("C", nil, nil)])

        let result = try await work.draft(
            "--draft --output d.mp4 --plan plan.json --inputs clips.json --duration 20",
            scores: [
                "a.mov": everywhere(0.5), "b.mov": everywhere(0.5),
                "c.mov": everywhere(0.5),
            ]
        ).run()
        let clips = try readEdit(result.edit).clips
        // The Live Photos play whole and no longer; the video stops at five seconds.
        #expect(clips[0].start == 0 && abs(clips[0].end - 3) < 0.05, "\(clips[0])")
        #expect(clips[1].start == 0 && abs(clips[1].end - 3) < 0.05, "\(clips[1])")
        #expect(abs(clips[2].duration - 5) < 0.01, "\(clips[2])")
        #expect(abs(result.duration - 11) < 0.1 && abs(result.shortfall - 9) < 0.1)
        #expect(result.failure == nil)
        let json = try result.json()
        #expect(json.contains(#""target":20"#) && json.contains(#""shortfall":9"#), "\(json)")
    }

    @Test func whenThePlanHasMoreClipsThanFitAtTwoSecondsTheLowestScoringAreLeftOutForNoRoom() async throws {
        let work = try ReelWork()
        let ids = ["A", "B", "C", "D", "E", "F"]
        for id in ids { try await work.clip("\(id).mov", seconds: 6, bands: [.red], tone: false) }
        try work.write(
            "clips.json", "[" + ids.map { #"{"id":"\#($0)","path":"\#($0).mov"}"# }.joined(separator: ",") + "]")
        try work.plan(ids.map { ($0, nil, nil) })

        // Nine seconds holds four clips at two seconds each, not five.
        let result = try await work.draft(
            "--draft --output d.mp4 --plan plan.json --inputs clips.json --duration 9",
            scores: [
                "A.mov": everywhere(0.9), "B.mov": everywhere(0.3),
                "C.mov": everywhere(0.8), "D.mov": everywhere(0.2),
                "E.mov": everywhere(0.7), "F.mov": everywhere(0.6),
            ]
        ).run()
        let edit = try readEdit(result.edit)
        #expect(edit.ids == ["A", "C", "E", "F"])
        #expect(edit.clips.allSatisfy { $0.duration >= 2 - 0.01 }, "\(edit.clips)")
        #expect(abs(result.duration - 9) < 0.01)
        #expect(result.notUsed.map(\.id) == ["B", "D"])
        #expect(result.notUsed.map(\.reason) == ["no_room", "no_room"])
        #expect(
            result.notUsed[0].message == "A 9 s reel has no room for the clip at 2 s or more a clip, and it "
                + "scored lower than the clips kept. Leave it out, or draft a longer reel.")
        #expect(
            result.failure
                == PhotosFailure(
                    "2 of 6 clips were left out of the draft; see notUsed in the JSON output.", exitCode: 4))
    }

    @Test func clipsTooShortWithNoUsableSegmentOrUnreadableAreReportedByIDAndExitWithFour() async throws {
        let work = try ReelWork()
        try await work.clip("a.mov", seconds: 6, bands: [.red], tone: false)
        try await work.clip("b.mov", seconds: 0.5, bands: [.green], tone: false)
        try await work.clip("c.mov", seconds: 6, bands: [.blue], tone: false)
        try work.write("d.mov", "not a video")
        try await work.clip("e.mov", seconds: 2, bands: [.red], tone: false)
        try work.write(
            "clips.json",
            #"[{"id":"A","path":"a.mov"},{"id":"B","path":"b.mov"},{"id":"C","path":"c.mov"},"#
                + #"{"id":"D","path":"d.mov"},{"id":"E","path":"e.mov"}]"#)
        // E asks for a segment past its end.
        try work.plan([("A", nil, nil), ("B", nil, nil), ("C", nil, nil), ("D", nil, nil), ("E", 1, 4)])

        let result = try await work.draft(
            "--draft --output d.mp4 --plan plan.json --inputs clips.json --duration 4",
            scores: [
                "a.mov": everywhere(0.5), "b.mov": everywhere(0.5),
                "c.mov": everywhere(0),
            ]
        ).run()
        #expect(result.notUsed.map(\.id) == ["B", "C", "D", "E"])
        #expect(
            result.notUsed.map(\.reason) == ["too_short", "no_usable_segment", "unreadable", "segment_out_of_range"])
        #expect(
            result.notUsed[0].message
                == "The clip is only 0.50 s long; a reel needs at least 1 s of it. Choose another clip.")
        #expect(
            result.notUsed[1].message
                == "No part of the clip is sharp and steady enough to use. Choose another clip.")
        #expect(
            result.failure
                == PhotosFailure(
                    "4 of 5 clips were left out of the draft; see notUsed in the JSON output.", exitCode: 4))
        #expect(try result.json().contains(#""reason":"too_short""#))
        // The edit file plays what could be used.
        let edit = try readEdit(result.edit)
        #expect(edit.ids == ["A"] && abs(edit.clips[0].duration - 4) < 0.01)
    }

    @Test func aClipThePreviewMP4CannotRenderIsReportedAndLeftOutOfTheEditFile() async throws {
        let work = try ReelWork()
        try await work.clip("a.mov", seconds: 6, bands: [.red], tone: false)
        try await work.clip("b.mov", seconds: 6, bands: [.blue], tone: false)
        try work.write("clips.json", #"[{"id":"A","path":"a.mov"},{"id":"B","path":"b.mov"}]"#)
        try work.plan([("A", nil, nil), ("B", nil, nil)])
        var request = try work.draft(
            "--draft --output d.mp4 --plan plan.json --inputs clips.json --duration 6",
            scores: [:])
        // B passes the draft's checks and is scored, then its file stops being a video before the
        // preview MP4 renders it.
        let broken = work.file("b.mov")
        request.scoreSegments = { clip, length in
            if clip.lastPathComponent == "b.mov" { try? Data("not a video".utf8).write(to: broken) }
            return stride(from: 0.0, through: length, by: 0.25).map { FrameScore(time: $0, score: 0.5) }
        }
        let result = try await request.run()

        #expect(
            result.notUsed == [
                .init(
                    id: "B", reason: "unreadable",
                    message: "The clip's file could not be read as a video. Export the clip again.")
            ])
        #expect(
            result.failure
                == PhotosFailure(
                    "1 of 2 clips were left out of the draft; see notUsed in the JSON output.", exitCode: 4))
        #expect(try result.json().contains(#""notUsed":[{"id":"B","message":"#))
        // The edit file, the result and the preview MP4 all play only what rendered.
        let edit = try readEdit(result.edit)
        #expect(edit.ids == ["A"])
        #expect(result.used == 1 && abs(result.duration - edit.clips[0].duration) < 0.01)
        #expect(abs(try await ReelReader(result.previewMP4).duration - result.duration) < 0.1)
    }

    @Test func aDraftWhosePreviewMP4CanRenderNoClipFailsWithTheReasonsAndWritesNoEditFile() async throws {
        let work = try ReelWork()
        try await work.clip("a.mov", seconds: 6, bands: [.red], tone: false)
        try work.write("clips.json", #"[{"id":"A","path":"a.mov"}]"#)
        try work.plan([("A", nil, nil)])
        var request = try work.draft(
            "--draft --output d.mp4 --plan plan.json --inputs clips.json --duration 4",
            scores: [:])
        let broken = work.file("a.mov")
        request.scoreSegments = { _, length in
            try? Data("not a video".utf8).write(to: broken)
            return stride(from: 0.0, through: length, by: 0.25).map { FrameScore(time: $0, score: 0.5) }
        }
        await #expect(
            throws: ReelError.noClipsUsable(
                .plan,
                [
                    .init(
                        id: "A", reason: "unreadable",
                        message: "The clip's file could not be read as a video. Export the clip again.")
                ])
        ) {
            _ = try await request.run()
        }
        #expect(!FileManager.default.fileExists(atPath: work.file("d.mp4.edit.json").path))
    }

    @Test func aDraftWithNoUsableClipFailsWithTheReasons() async throws {
        let work = try ReelWork()
        try work.write("d.mov", "not a video")
        try work.write("clips.json", #"[{"id":"D","path":"d.mov"}]"#)
        try work.plan([("D", nil, nil)])
        let request = try work.draft("--draft --output d.mp4 --plan plan.json --inputs clips.json", scores: [:])
        await #expect(
            throws: ReelError.noClipsUsable(
                .plan,
                [
                    .init(
                        id: "D", reason: "unreadable",
                        message: "The clip's file could not be read as a video. Export the clip again.")
                ])
        ) {
            _ = try await request.run()
        }
        #expect(
            ReelError.noClipsUsable(.plan, [.init(id: "D", reason: "unreadable", message: "")]).localizedDescription
                == "None of the plan's clips could be used: D (unreadable). Choose other clips and draft again.")
        #expect(!FileManager.default.fileExists(atPath: work.file("d.mp4.edit.json").path))
    }

    @Test func theDraftsOwnScorerLooksForFacesWithTheFaceFinderTheRequestIsGiven() async throws {
        let work = try ReelWork()
        try await work.clip("a.mov", seconds: 3, bands: [.green, .red, .green], tone: false)
        try work.write("clips.json", #"[{"id":"A","path":"a.mov"}]"#)
        try work.plan([("A", nil, nil)])
        guard
            case .draft(var request) = try work.parse(
                "--draft --output d.mp4 --plan plan.json --inputs clips.json "
                    + "--duration 2")
        else {
            Issue.record("expected a draft request")
            return
        }
        request.detectSubjects = noSubjects
        // The scorer's own steadiness check makes synthetic clips' scores too uneven to tell a face's
        // share apart, so the finder reports what it was shown instead: frames of the clip.
        let shown = OSAllocatedUnfairLock<[RGB]>(initialState: [])
        request.findFaces = { frame in
            shown.withLock { $0.append(middleColor(of: frame)) }
            return []
        }
        _ = try await request.run()
        let middles = shown.withLock { $0 }
        #expect(middles.count >= 6 && middles.allSatisfy { $0.matches(.red) }, "\(middles)")
    }

    @Test func theFinalReelRenderedFromTheDraftsEditFilePlaysItsSegmentsExactly() async throws {
        let work = try ReelWork()
        try await work.clip("a.mov", seconds: 6, bands: [.red], tone: false)
        try await work.clip("b.mov", seconds: 6, bands: [.blue], tone: false)
        try work.write("clips.json", #"[{"id":"A","path":"a.mov"},{"id":"B","path":"b.mov"}]"#)
        try work.plan([("B", nil, nil), ("A", nil, nil)], canvas: "landscape")
        let draft = try await work.draft(
            "--draft --output d.mp4 --plan plan.json --inputs clips.json --duration 5",
            scores: ["a.mov": { $0 < 3 ? 0.9 : 0.2 }, "b.mov": { $0 > 3 ? 0.9 : 0.2 }]
        ).run()
        let edit = try readEdit(draft.edit)

        // The final run takes no scorer: it plays the edit file as written.
        let final = try await work.request("--output reel.mp4 --edit-from d.mp4.edit.json --inputs clips.json").run()
        let manifest = try ReelEdit.readManifest(from: final.manifest)
        #expect(manifest.clips.map(\.id) == edit.ids)
        #expect(manifest.clips.map(\.start) == edit.clips.map(\.start))
        #expect(manifest.clips.map(\.end) == edit.clips.map(\.end))
        #expect(manifest.settings.canvas == .landscape && final.width == 1920)
        #expect(abs(try await ReelReader(final.output).duration - draft.duration) < 0.1)
        #expect(try await ReelReader(final.output).color(at: 0.5).matches(.blue))
    }

    @Test func aMultiDayPlanInDateOrderLabelsTheClipsWhereTheDateMovesOnButNeverTheOpeningClip() async throws {
        // Clips start every 4.5 s. The second shares the opening clip's day; the third moves on, at
        // 9 s; the fifth moves on again, 9 s after the third's label.
        let labels = try await ReelWork().draftLabels([
            "2026-12-24", "2026-12-24", "2026-12-25", "2026-12-25",
            "2026-12-27",
        ])
        #expect(labels == [nil, nil, "Dec 25", nil, "Dec 27"])
    }

    static let spans: [([String], [String?])] = [
        // Up to a month, by day.
        (["2026-03-01", "2026-03-01", "2026-03-15", "2026-03-20", "2026-04-01"], [nil, nil, "Mar 15", nil, "Apr 1"]),
        // Longer, by month: the 15th is still the opening clip's month.
        (["2026-03-01", "2026-03-01", "2026-03-15", "2026-03-20", "2026-04-02"], [nil, nil, nil, nil, "April"]),
        (["2026-01-05", "2026-01-20", "2026-03-10", "2026-03-11", "2026-06-02"], [nil, nil, "March", nil, "June"]),
        // Across New Year, with the year.
        (
            ["2025-12-30", "2025-12-30", "2025-12-31", "2026-01-01", "2026-01-02"],
            [nil, nil, "Dec 31, 2025", nil, "Jan 2, 2026"]
        ),
        (
            ["2025-11-02", "2025-11-20", "2025-12-24", "2026-01-15", "2026-02-01"],
            [nil, nil, "Dec 2025", nil, "Feb 2026"]
        ),
    ]

    static let locales: [(String, String, [String], [String?])] = [
        (
            "en_US", "America/Los_Angeles", ["2026-12-23", "2026-12-23", "2026-12-24", "2026-12-24", "2026-12-27"],
            [nil, nil, "Dec 24", nil, "Dec 27"]
        ),
        (
            "en_GB", "America/Los_Angeles", ["2026-12-23", "2026-12-23", "2026-12-24", "2026-12-24", "2026-12-27"],
            [nil, nil, "24 Dec", nil, "27 Dec"]
        ),
        (
            "ja_JP", "America/Los_Angeles", ["2026-12-23", "2026-12-23", "2026-12-24", "2026-12-24", "2026-12-27"],
            [nil, nil, "12月24日", nil, "12月27日"]
        ),
        // A date-time falls on its day in the request's time zone: 6 am and 5:30 pm in Los Angeles on
        // the 24th are 11 pm on the 24th and 10:30 am on the 25th in Tokyo.
        (
            "en_US", "America/Los_Angeles",
            [
                "2026-12-24T06:00:00-08:00", "2026-12-24T07:00:00-08:00",
                "2026-12-24T17:30:00-08:00", "2026-12-25T18:00:00-08:00",
                "2026-12-26T09:00:00-08:00",
            ], [nil, nil, nil, "Dec 25", nil]
        ),
        (
            "en_US", "Asia/Tokyo",
            [
                "2026-12-24T06:00:00-08:00", "2026-12-24T07:00:00-08:00",
                "2026-12-24T17:30:00-08:00", "2026-12-25T18:00:00-08:00",
                "2026-12-26T09:00:00-08:00",
            ], [nil, nil, "Dec 25", nil, "Dec 27"]
        ),
    ]

    static let undatedOrUnordered: [[String?]] = [
        // Out of order, as in a single-event reel.
        ["2026-12-24", "2026-12-24", "2026-12-26", "2026-12-25", "2026-12-27"],
        // All on one day.
        ["2026-12-24", "2026-12-24T08:00:00-08:00", "2026-12-24", "2026-12-24T21:00:00-08:00", "2026-12-24"],
        // One played clip without a date.
        ["2026-12-24", "2026-12-24", "2026-12-25", nil, "2026-12-27"],
    ]

    @Test func aDateChangeWithinEightSecondsOfTheLastLabelIsHeldBackAndTheNextLabelShowsItsOwnDate() async throws {
        // Clips start every 3 s. The 25th (3 s) and 26th (6 s) come too soon after the reel starts; the
        // 26th shows at 9 s. The 27th and 28th come too soon after it; the 28th shows at 18 s.
        let labels = try await ReelWork().draftLabels(
            [
                "2026-12-24", "2026-12-25", "2026-12-26", "2026-12-26",
                "2026-12-27", "2026-12-28", "2026-12-28",
            ], seconds: 3)
        #expect(labels == [nil, nil, nil, "Dec 26", nil, nil, "Dec 28"])
    }

    @Test(arguments: ReelDraftTests.spans)
    func theSpanOfThePlayedClipsDatesSetsTheLabelsUnit(dates: [String], expected: [String?]) async throws {
        #expect(try await ReelWork().draftLabels(dates) == expected)
    }

    @Test(arguments: ReelDraftTests.locales)
    func labelsAreWrittenInTheRequestsLocaleAndFollowItsTimeZonesDays(
        locale: String, timeZone: String,
        dates: [String], expected: [String?]
    ) async throws {
        #expect(try await ReelWork().draftLabels(dates, locale: locale, timeZone: timeZone) == expected)
    }

    @Test(arguments: ReelDraftTests.undatedOrUnordered)
    func noClipIsLabelledWhenTheDatesGoBackStayOnOneDayOrAreMissing(dates: [String?]) async throws {
        #expect(try await ReelWork().draftLabels(dates) == [nil, nil, nil, nil, nil])
    }

    @Test func aPlanWithNoDatesDraftsAnEditFileWithNoLabels() async throws {
        let work = try ReelWork()
        #expect(try await work.draftLabels([nil, nil, nil]) == [nil, nil, nil])
        let text = try String(contentsOf: work.file("d.mp4.edit.json"), encoding: .utf8)
        #expect(!text.contains("label") && !text.contains("date"), "\(text)")
    }

    @Test func labelsAreChosenFromTheClipsLeftAfterNoRoomSoALeftOutClipsDateNeverShows() async throws {
        let work = try ReelWork()
        try await work.clip("a.mov", seconds: 6, bands: [.red], tone: false)
        try await work.clip("e.mov", seconds: 6, bands: [.blue], tone: false)
        let ids = ["A", "B", "C", "D", "E", "F", "G"]
        try work.write(
            "clips.json",
            "["
                + ids.map { #"{"id":"\#($0)","path":"\#($0 == "E" ? "e" : "a").mov"}"# }
                .joined(separator: ",") + "]")
        let dates = [
            "A": "2026-12-24", "B": "2026-12-24", "C": "2026-12-24", "D": "2026-12-24",
            "E": "2026-12-25", "F": "2026-12-26", "G": "2026-12-26",
        ]
        try work.plan(ids.map { ($0, nil, nil) }, dates: dates)
        // 13 s holds six clips at 2 s or more: E, the lowest-scoring, is left out. Had it played, from
        // 8.67 s, it would have shown the 25th; F plays from there instead.
        var request = try work.draft(
            "--draft --output d.mp4 --plan plan.json --inputs clips.json --duration 13",
            scores: ["a.mov": everywhere(0.5), "e.mov": everywhere(0.1)])
        request.locale = Locale(identifier: "en_US")
        request.timeZone = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let result = try await request.run()
        #expect(result.notUsed.map(\.reason) == ["no_room"])
        let edit = try readEdit(result.edit)
        #expect(edit.ids == ["A", "B", "C", "D", "F", "G"])
        #expect(edit.clips.map(\.label) == [nil, nil, nil, nil, "Dec 26", nil])
    }

    @Test func labelsAreChosenAgainWhenThePreviewMP4LeavesOutAClipItCouldNotRender() async throws {
        let work = try ReelWork()
        try await work.clip("a.mov", seconds: 6, bands: [.red], tone: false)
        try await work.clip("b.mov", seconds: 6, bands: [.blue], tone: false)
        try work.write(
            "clips.json",
            #"[{"id":"A","path":"a.mov"},{"id":"B","path":"b.mov"},"#
                + #"{"id":"C","path":"a.mov"},{"id":"D","path":"a.mov"}]"#)
        try work.plan(
            [("A", nil, nil), ("B", nil, nil), ("C", nil, nil), ("D", nil, nil)],
            dates: ["A": "2026-12-24", "B": "2026-12-24", "C": "2026-12-25", "D": "2026-12-25"])
        var request = try work.draft(
            "--draft --output d.mp4 --plan plan.json --inputs clips.json --duration 16",
            scores: [:])
        request.locale = Locale(identifier: "en_US")
        request.timeZone = try #require(TimeZone(identifier: "America/Los_Angeles"))
        // Four 4 s clips: C would show the 25th at 8 s. B stops being a video before the preview MP4
        // renders it, so C plays from 4 s, too soon, and D, from 8 s, shows the 25th instead.
        let broken = work.file("b.mov")
        request.scoreSegments = { clip, length in
            if clip.lastPathComponent == "b.mov" { try? Data("not a video".utf8).write(to: broken) }
            return stride(from: 0.0, through: length, by: 0.25).map { FrameScore(time: $0, score: 0.5) }
        }
        let result = try await request.run()
        #expect(result.notUsed.map(\.id) == ["B"])
        let edit = try readEdit(result.edit)
        #expect(edit.ids == ["A", "C", "D"])
        #expect(edit.clips.map(\.label) == [nil, nil, "Dec 25"])
        #expect(abs(try await ReelReader(result.previewMP4).duration - 12) < 0.1)
    }

    @Test func theFinalReelRenderedFromTheDraftsEditFileShowsTheSameLabels() async throws {
        let work = try ReelWork()
        let labels = try await work.draftLabels([
            "2026-12-24", "2026-12-24", "2026-12-25", "2026-12-25",
            "2026-12-27",
        ])
        let final = try await work.request("--output reel.mp4 --edit-from d.mp4.edit.json --inputs clips.json").run()
        #expect(try ReelEdit.readManifest(from: final.manifest).clips.map(\.label) == labels)
        #expect(labels.compactMap { $0 } == ["Dec 25", "Dec 27"])
    }

    @Test func theTargetLengthIsFortyFiveSecondsUnlessGiven() throws {
        let work = try ReelWork()
        try work.write("clips.json", #"[{"id":"A","path":"a.mov"}]"#)
        try work.plan([("A", nil, nil)])
        #expect(
            try work.draft("--draft --output d.mp4 --plan plan.json --inputs clips.json", scores: [:]).duration == 45)
        #expect(
            try work.draft(
                "--draft --output d.mp4 --plan plan.json --inputs clips.json --duration 30.5",
                scores: [:]
            ).duration == 30.5)
    }

    @Test(arguments: [
        (
            "--draft --output d.mp4 --inputs clips.json",
            "Give a --plan file and the --inputs list of files for its clips."
        ),
        ("--draft --output d.mp4 --plan plan.json", "Give a --plan file and the --inputs list of files for its clips."),
        (
            "--draft --output d.mp4 --plan plan.json --edit-from edit.json --inputs clips.json",
            "--draft chooses the segments from a --plan; give --edit-from only for the final reel."
        ),
        (
            "--output r.mp4 --plan plan.json --inputs clips.json",
            "--plan is for a --draft. Render the final reel from the draft's edit file with --edit-from."
        ),
        (
            "--output r.mp4 --edit-from edit.json --inputs clips.json --duration 30",
            "--duration is for a --draft. Render the final reel from the draft's edit file with --edit-from."
        ),
        (
            "--draft --output d.mp4 --plan plan.json --inputs clips.json --duration soon",
            "--duration must be the reel's length in seconds, such as 45."
        ),
        (
            "--draft --output d.mp4 --plan plan.json --inputs clips.json --duration 0",
            "--duration must be the reel's length in seconds, such as 45."
        ),
        (
            "--draft --output d.mp4 --plan plan.json --inputs clips.json --canvas square",
            "Unknown option --canvas for compose-reel. Run compose-reel --help for usage."
        ),
        (
            "--draft --output d.mp4 --plan plan.json --inputs clips.json --quality 2160",
            "Unknown option --quality for compose-reel. Run compose-reel --help for usage."
        ),
        (
            "--draft --output d.mp4 --plan plan.json a.mov",
            "compose-reel takes its clips from --plan and --inputs, not as arguments: a.mov."
        ),
        (
            "--draft --output d.mp4 --plan missing.json --inputs clips.json",
            "Could not read the --plan file missing.json."
        ),
        (
            "--draft --output d.mp4 --plan plan.json --inputs other.json",
            "The --inputs clips do not match the plan plan.json. Missing: A. Not in the plan: X. "
                + "Export exactly the plan's clips, or take the missing ones out of the plan."
        ),
    ])
    func rejectsInvalidDraftCommandLines(line: String, expected: String) throws {
        let work = try ReelWork()
        try work.write("clips.json", #"[{"id":"A","path":"a.mov"}]"#)
        try work.write("other.json", #"[{"id":"X","path":"x.mov"}]"#)
        try work.plan([("A", nil, nil)])
        try work.edit([("A", 0, 1)])
        #expect(message { _ = try work.parse(line) } == expected)
        #expect(throws: UsageError.self) { _ = try work.parse(line) }
    }

    @Test(arguments: [
        (
            "[]",
            "The plan must be a JSON object: {\"title\": \"...\", \"subtitle\": \"...\", \"canvas\": "
                + "\"portrait\", \"quality\": 1080, \"clips\": [{\"id\": \"ID1\"}, {\"id\": \"ID2\", \"start\": 1.0, "
                + "\"end\": 4.0}, ...]}"
        ),
        (#"{"clips": [{"id": "A"}]}"#, "The plan needs a title."),
        (
            #"{"title": "T", "clips": []}"#,
            "The plan's clips must list at least one clip: {\"id\"}, with an optional \"start\" and \"end\"."
        ),
        (#"{"title": "T", "clips": [{}]}"#, "Clip 1 in the plan needs an id: its Photos ID."),
        (
            #"{"title": "T", "clips": [{"id": "A", "start": 1}]}"#,
            "Clip A in the plan needs both a start and an end, in seconds, or neither."
        ),
        (
            #"{"title": "T", "clips": [{"id": "A", "start": 3, "end": 1}]}"#,
            "Clip A in the plan must start at 0 s or later and end after it starts; it runs from 3.0 to 1.0."
        ),
        (
            #"{"title": "T", "clips": [{"id": "A"}, {"id": "A"}]}"#,
            "The plan lists clip A more than once; a reel plays each clip once."
        ),
        (#"{"title": "T", "clips": [{"id": "A", "date": "Christmas"}]}"#, notISO8601("Christmas")),
        (#"{"title": "T", "clips": [{"id": "A", "date": "2026-02-30"}]}"#, notISO8601("2026-02-30")),
        // A date-time needs its offset.
        (#"{"title": "T", "clips": [{"id": "A", "date": "2026-12-24T09:30:00"}]}"#, notISO8601("2026-12-24T09:30:00")),
    ])
    func invalidPlansAreUsageErrors(plan: String, expected: String) throws {
        let work = try ReelWork()
        try work.write("clips.json", #"[{"id":"A","path":"a.mov"}]"#)
        try work.write("plan.json", plan)
        let line = "--draft --output d.mp4 --plan plan.json --inputs clips.json"
        #expect(message { _ = try work.parse(line) } == "Invalid --plan file plan.json: \(expected)")
    }

    @Test func aDraftWritesALowResolutionPreviewMP4OfTheEditFileAtItsOutput() async throws {
        let work = try ReelWork()
        try await work.clip("a.mov", seconds: 6, bands: [.red], tone: false)
        try await work.clip("b.mov", seconds: 6, bands: [.blue], tone: false)
        try work.write("clips.json", #"[{"id":"A","path":"a.mov"},{"id":"B","path":"b.mov"}]"#)
        try work.plan([("B", 1, 3.5), ("A", nil, nil)], quality: 2160)

        let result = try await work.draft(
            "--draft --output draft.mp4 --plan plan.json --inputs clips.json --duration 5",
            scores: ["a.mov": everywhere(0.5)]
        ).run()

        #expect(result.previewMP4 == work.file("draft.mp4"))
        let preview = ReelReader(result.previewMP4)
        // Portrait, small whatever the quality: 640 pixels on the long edge.
        #expect(try await preview.size() == CGSize(width: 360, height: 640))
        #expect(abs(try await preview.duration - result.duration) < 0.1 && abs(result.duration - 5) < 0.01)
        // The edit file's order: B, then A.
        #expect(try await preview.color(at: 1, y: 0.1).matches(.blue))
        #expect(try await preview.color(at: 4, y: 0.1).matches(.red))
        let json = try result.json()
        #expect(json.contains(#""previewMP4":"\#(work.file("draft.mp4").path)""#), "\(json)")
    }

    @Test func aDraftsStoryboardHasARowPerClipOfTheFirstMiddleAndLastFramesOfItsSegmentAndItsTimeRange() async throws {
        let work = try ReelWork()
        let yellow = RGB(red: 230, green: 230, blue: 20)
        // Yellow outside the segment the plan keeps, 1.5 s to 4.5 s; red, green and blue inside it.
        try await work.clip(
            "a.mov", seconds: 6, bands: [yellow],
            scenes: [
                (from: 1, bands: [.red]), (from: 2.5, bands: [.green]), (from: 3.5, bands: [.blue]),
                (from: 5, bands: [yellow]),
            ], tone: false)
        try await work.clip("b.mov", seconds: 6, bands: [.green], tone: false)
        try work.write("clips.json", #"[{"id":"A","path":"a.mov"},{"id":"B","path":"b.mov"}]"#)
        try work.plan([("A", 1.5, 4.5), ("B", nil, nil)], canvas: "landscape")

        let result = try await work.draft(
            "--draft --output draft.mp4 --plan plan.json --inputs clips.json --duration 6",
            scores: ["b.mov": everywhere(0.5)]
        ).run()

        #expect(result.storyboard == work.file("draft.mp4.storyboard.jpg"))
        let storyboard = try StoryboardReader(result.storyboard)
        let rows = storyboard.rows()
        #expect(rows.count == 2, "\(rows)")
        #expect(
            rows.first.map { $0.count == 3 && $0[0].matches(.red) && $0[1].matches(.green) && $0[2].matches(.blue) }
                == true, "\(rows)")
        #expect(rows.last.map { $0.count == 3 && $0.allSatisfy { $0.matches(.green) } } == true, "\(rows)")
        let text = try storyboard.text().joined(separator: " ")
        #expect(text.contains("1.50") && text.contains("4.50"), "\(text)")
        #expect(try result.json().contains(#""storyboard":"\#(result.storyboard.path)""#))
    }

    @Test func aDraftsPreviewMP4AndStoryboardShowAnHDRClipInTheSDRColoursOfTheFinal() async throws {
        let work = try ReelWork()
        let orange = RGB(red: 230, green: 140, blue: 20)
        try await work.hdrClip("hdr.mov", seconds: 6, bands: [orange])
        try await work.clip("sdr.mov", seconds: 6, bands: [.blue], tone: false)
        try work.write("clips.json", #"[{"id":"H","path":"hdr.mov"},{"id":"S","path":"sdr.mov"}]"#)
        try work.plan([("S", 0, 3), ("H", 1, 5)])

        let result = try await work.draft(
            "--draft --output draft.mp4 --plan plan.json --inputs clips.json --duration 7",
            scores: [:]
        ).run()
        #expect(result.used == 2 && result.notUsed.isEmpty)

        let preview = try await ReelReader(result.previewMP4).color(at: 5, y: 0.1)
        #expect(preview.matches(orange, tolerance: 30), "\(preview)")
        let rows = try StoryboardReader(result.storyboard).rows()
        #expect(rows.count == 2 && rows[1].count == 3, "\(rows)")
        for frame in rows.last ?? [] { #expect(frame.matches(orange, tolerance: 30), "\(rows)") }

        let final = try await work.request("--output reel.mp4 --edit-from draft.mp4.edit.json --inputs clips.json")
            .run()
        let shown = try await ReelReader(final.output).color(at: 5, y: 0.1)
        #expect(shown.matches(orange, tolerance: 30) && shown.matches(preview, tolerance: 20), "\(shown) \(preview)")
    }

    @Test func aDraftsPreviewMP4ShowsTheTitleOverTheOpeningClipAlone() async throws {
        let work = try ReelWork()
        try await work.clip("a.mov", seconds: 3, bands: [.blue], tone: false)
        try await work.clip("b.mov", seconds: 3, bands: [.blue], tone: false)
        try work.write("clips.json", #"[{"id":"A","path":"a.mov"},{"id":"B","path":"b.mov"}]"#)
        try work.plan([("A", 0, 3), ("B", 0, 3)])
        let draft = try await work.draft(
            "--draft --output d.mp4 --plan plan.json --inputs clips.json --duration 6",
            scores: [:]
        ).run()

        let preview = ReelReader(draft.previewMP4)
        let early = try await preview.lettering(at: 0.5)
        #expect(early.count > 100 && early.top > 0.55 && early.bottom < 0.95, "\(early)")
        for time in [3.2, 4.0] { #expect(try await preview.lettering(at: time).count == 0, "\(time)") }
    }

    @Test func aSidewaysClipPlaysUprightInTheDraftsPreviewMP4AndStoryboardAsInTheFinal() async throws {
        let work = try ReelWork()
        // Stored 320 by 240, green with a blue left quarter and a red top quarter, turned a quarter
        // clockwise: upright 3:4, red at the right and blue along the top, cropped to the portrait canvas.
        try await work.clip(
            "a.mov", width: 320, height: 240, seconds: 3, bands: [.blue, .green, .green, .green],
            top: .red, rotation: .quarter, tone: false)
        try work.write("clips.json", #"[{"id":"A","path":"a.mov"}]"#)
        try work.plan([("A", 0, 3)])
        let draft = try await work.draft(
            "--draft --output d.mp4 --plan plan.json --inputs clips.json --duration 3",
            scores: [:]
        ).run()

        let preview = ReelReader(draft.previewMP4)
        let final = ReelReader(
            try await work.request("--output r.mp4 --edit-from d.mp4.edit.json --inputs clips.json")
                .run().output)
        let storyboard = try StoryboardReader(draft.storyboard)
        for (x, y, expected) in [(0.95, 0.5, RGB.red), (0.5, 0.05, .blue), (0.05, 0.5, .green), (0.5, 0.95, .green)] {
            #expect(try await preview.color(at: 1.5, x: x, y: y).matches(expected), "preview \(x), \(y)")
            #expect(try await final.color(at: 1.5, x: x, y: y).matches(expected), "final \(x), \(y)")
            for frame in 0..<3 {
                #expect(
                    storyboard.color(row: 0, frame: frame, x: x, y: y).matches(expected),
                    "storyboard frame \(frame) at \(x), \(y)")
            }
        }
    }

    @Test func aStoryboardRowShowsItsClipsDateLabelOnTheSameLineAsItsNumberAndTimeRange() async throws {
        // Labelled as in the multi-day test: the third clip "Dec 25" and the fifth "Dec 27".
        let work = try ReelWork()
        let draft = try await work.draftLabelled(["2026-12-24", "2026-12-24", "2026-12-25", "2026-12-25", "2026-12-27"])
        let rows = try StoryboardReader(draft.storyboard).labelLines()
        #expect(rows.count == 5, "\(rows)")
        for (index, lines) in rows.enumerated() {
            #expect(lines.count == 1, "\(rows)")
            let line = lines.joined(separator: " ")
            #expect(line.contains("\(index + 1)") && line.contains("0.50") && line.contains("5.00"), "\(rows)")
        }
        #expect(rows[2].first?.hasSuffix("Dec 25") == true && rows[4].first?.hasSuffix("Dec 27") == true, "\(rows)")
        for row in [0, 1, 3] { #expect(!rows[row].joined().contains("Dec"), "\(rows)") }
    }

    @Test func aStoryboardRowPutsADateLabelTooLongForItsLineUnderItsNumberAndTimeRange() async throws {
        // Labelled as in the New Year test: the third clip "Dec 31, 2025" and the fifth "Jan 2, 2026".
        let work = try ReelWork()
        let draft = try await work.draftLabelled(["2025-12-30", "2025-12-30", "2025-12-31", "2026-01-01", "2026-01-02"])
        let rows = try StoryboardReader(draft.storyboard).labelLines()
        #expect(rows.count == 5, "\(rows)")
        for row in [2, 4] {
            #expect(rows[row].count == 2, "\(rows)")
            #expect(
                rows[row].first?.contains("0.50") == true && rows[row].first?.contains("Dec") == false
                    && rows[row].first?.contains("Jan") == false, "\(rows)")
        }
        #expect(rows[2].last == "Dec 31, 2025" && rows[4].last == "Jan 2, 2026", "\(rows)")
    }

    @Test func aStoryboardOfManyClipsStaysWithinTheCollageDraftSize() async throws {
        let work = try ReelWork()
        let ids = (1...12).map { "C\($0)" }
        for id in ids { try await work.clip("\(id).mov", seconds: 2, bands: [.blue], tone: false) }
        try work.write(
            "clips.json", "[" + ids.map { #"{"id":"\#($0)","path":"\#($0).mov"}"# }.joined(separator: ",") + "]")
        try work.plan(ids.map { ($0, nil, nil) })

        let result = try await work.draft(
            "--draft --output d.mp4 --plan plan.json --inputs clips.json --duration 24",
            scores: Dictionary(uniqueKeysWithValues: ids.map { ("\($0).mov", everywhere(0.5)) })
        ).run()
        let storyboard = try StoryboardReader(result.storyboard)
        #expect(max(storyboard.width, storyboard.height) <= CollageSettings.draftLongEdge)
        #expect(storyboard.rows().map(\.count) == Array(repeating: 3, count: 12))
        // Two columns of rows, so each frame is large enough to judge: one column would leave
        // portrait frames under 80 pixels tall.
        #expect(storyboard.frameHeight >= 120, "\(storyboard.frameHeight)")
    }

    @Test func aStoryboardRowsFramesAreAllFromItsOwnClipWhenACutFallsBetweenFrames() async throws {
        let work = try ReelWork()
        try await work.clip("a.mov", seconds: 4, bands: [.red], tone: false)
        try await work.clip("b.mov", seconds: 4, bands: [.green], tone: false)
        try await work.clip("c.mov", seconds: 4, bands: [.blue], tone: false)
        try work.write(
            "clips.json", #"[{"id":"A","path":"a.mov"},{"id":"B","path":"b.mov"},{"id":"C","path":"c.mov"}]"#)
        // At 30 fps the cuts, at 2.21 s and 4.41 s, fall a third of the way into a frame, as real clips' cuts do.
        try work.plan([("A", 0, 2.21), ("B", 0, 2.2), ("C", 0, 2)])

        let result = try await work.draft(
            "--draft --output draft.mp4 --plan plan.json --inputs clips.json --duration 7",
            scores: [:]
        ).run()
        let rows = try StoryboardReader(result.storyboard).rows()
        let colors: [RGB] = [.red, .green, .blue]
        #expect(rows.count == 3, "\(rows)")
        for (row, color) in zip(rows, colors) {
            #expect(row.count == 3 && row.allSatisfy { $0.matches(color) }, "\(rows)")
        }
    }

    @Test func aDraftsPreviewMP4FadesToBlackButItsStoryboardShowsTheLastClipBeforeTheFade() async throws {
        let work = try ReelWork()
        try await work.clip("a.mov", seconds: 4, bands: [.red], tone: false)
        try await work.clip("b.mov", seconds: 6, bands: [.blue], tone: false)
        try work.write("clips.json", #"[{"id":"A","path":"a.mov"},{"id":"B","path":"b.mov"}]"#)
        try work.plan([("A", 0, 3), ("B", 1.25, 4.75)])

        let result = try await work.draft(
            "--draft --output d.mp4 --plan plan.json --inputs clips.json --duration 6.5",
            scores: [:]
        ).run()
        let preview = ReelReader(result.previewMP4)
        let end = try await preview.duration
        let last = try await preview.color(at: end - 0.01)
        #expect(last.isAboutBlack, "\(last)")

        let storyboard = try StoryboardReader(result.storyboard)
        let rows = storyboard.rows()
        #expect(rows.count == 2, "\(rows)")
        #expect(rows.first.map { $0.count == 3 && $0.allSatisfy { $0.matches(.red) } } == true, "\(rows)")
        #expect(rows.last.map { $0.count == 3 && $0.allSatisfy { $0.matches(.blue) } } == true, "\(rows)")
        // The last row's label is still its segment's real range, fade and all.
        let labels = try storyboard.labels()
        #expect(labels.count == 2 && labels[1].contains("1.25") && labels[1].contains("4.75"), "\(labels)")
        #expect(labels.first.map { $0.contains("0.00") && $0.contains("3.00") } == true, "\(labels)")
    }

    @Test func helpDescribesTheDraft() {
        for text in [
            "--draft", "--plan <plan.json>", "--duration <seconds>", "edit.json", "too_short", "no_usable_segment",
            "no_room",
            "shortfall", "draft.mp4.storyboard.jpg", "preview MP4", "{status, edit, storyboard, previewMP4,",
            "the preview MP4 could not render", "copied from photos search", "date labels",
        ] {
            #expect(ReelInvocation.usage.contains(text), "\(text)")
        }
    }
}
