import CollageCore
import Foundation
import Testing

/// A stub segment scorer: each clip, by file name, scores `score(t)` at every quarter second.
private func scorer(_ table: [String: @Sendable (Double) -> Double]) -> SegmentScorer {
    { clip, length in
        guard let score = table[clip.lastPathComponent] else { return [] }
        return stride(from: 0.0, through: length, by: 0.25).map { FrameScore(time: $0, score: score($0)) }
    }
}

private func everywhere(_ value: Double) -> @Sendable (Double) -> Double { { _ in value } }

extension ReelWork {
    /// A reel plan of clips `(id, start, end)` in order; a nil start and end leaves the segment to the draft.
    @discardableResult
    func plan(_ clips: [(String, Double?, Double?)], canvas: String = "portrait", quality: Int = 1080,
              name: String = "plan.json") throws -> URL {
        let entries = clips.map { clip in
            guard let start = clip.1, let end = clip.2 else { return #"{"id": "\#(clip.0)"}"# }
            return #"{"id": "\#(clip.0)", "start": \#(start), "end": \#(end)}"#
        }
        return try write(name, """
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
        return request
    }
}

private func readEdit(_ url: URL) throws -> ReelEdit {
    try ReelEdit(json: try #require(FileManager.default.contents(atPath: url.path)))
}

/// Serialized like the other reel suites: they write video.
@Suite(.serialized) struct ReelDraftTests {
    @Test func aDraftDividesTheTargetLengthAmongThePlansClipsAndWritesTheEditFileBesideTheOutput() async throws {
        let work = try ReelWork()
        for name in ["a", "b", "c"] { try await work.clip("\(name).mov", seconds: 6, bands: [.red], tone: false) }
        try work.write("clips.json", #"[{"id":"C","path":"c.mov"},{"id":"A","path":"a.mov"},{"id":"B","path":"b.mov"}]"#)
        try work.plan([("B", nil, nil), ("A", nil, nil), ("C", nil, nil)], canvas: "square", quality: 2160)

        let request = try work.draft("--draft --output draft.mp4 --plan plan.json --inputs clips.json --duration 9",
                                     scores: ["a.mov": everywhere(0.5), "b.mov": everywhere(0.5), "c.mov": everywhere(0.5)])
        let result = try await request.run()

        #expect(result.edit == work.file("draft.mp4.edit.json"))
        let edit = try readEdit(result.edit)
        #expect(edit.title == "Spring" && edit.subtitle == "April 2026")
        #expect(edit.canvas == .square && edit.quality == .uhd2160)
        #expect(edit.ids == ["B", "A", "C"])
        // Equal scores: equal shares, each from the middle of its clip.
        for clip in edit.clips {
            #expect(abs(clip.start - 1.5) < 0.01 && abs(clip.end - 4.5) < 0.01, "\(clip)")
        }
        #expect(abs(result.duration - 9) < 0.01 && result.target == 9 && result.shortfall == 0)
        #expect(result.used == 3 && result.notUsed.isEmpty && result.failure == nil)
    }
}
