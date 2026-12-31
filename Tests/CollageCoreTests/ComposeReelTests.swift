import AVFoundation
import CollageCore
import CoreImage
import Foundation
import Testing

/// A temporary working folder for `compose-reel` runs.
final class ReelWork {
    let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("compose-reel-\(UUID().uuidString)", isDirectory: true)

    init() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: folder) }

    func file(_ name: String) -> URL { folder.appendingPathComponent(name).standardizedFileURL }

    @discardableResult
    func write(_ name: String, _ text: String) throws -> URL {
        let url = file(name)
        try Data(text.utf8).write(to: url)
        return url
    }

    /// Writes a synthetic clip into the folder.
    func clip(_ name: String, width: Int = 320, height: Int = 180, seconds: Double, bands: [RGB],
              scenes: [(from: Double, bands: [RGB])] = [], top: RGB? = nil, rotation: Rotation = .none,
              tone: Bool = true) async throws {
        try await SyntheticClip.write(to: file(name), width: width, height: height, seconds: seconds,
                                      bands: bands, scenes: scenes, top: top, rotation: rotation, tone: tone)
    }

    /// Writes a synthetic HDR clip into the folder, HLG unless another transfer function is given.
    func hdrClip(_ name: String, transfer: HDRTransfer = .hlg, width: Int = 320, height: Int = 180,
                 seconds: Double, bands: [RGB]) async throws {
        try await SyntheticClip.writeHDR(to: file(name), transfer: transfer, width: width, height: height,
                                         seconds: seconds, bands: bands)
    }

    /// An edit file of clips `(id, start, end)` in order, the clips in `labels` with those date labels.
    /// `version` is written when given.
    @discardableResult
    func edit(_ clips: [(String, Double, Double)], labels: [String: String] = [:], canvas: String = "portrait",
              quality: Int = 1080, version: Int? = nil, name: String = "edit.json") throws -> URL {
        let entries = clips.map { clip in
            let label = labels[clip.0].map { #", "label": "\#($0)""# } ?? ""
            return #"{"id": "\#(clip.0)", "start": \#(clip.1), "end": \#(clip.2)\#(label)}"#
        }
        let versionField = version.map { #""version": \#($0), "# } ?? ""
        return try write(name, """
            {\(versionField)"title": "Spring", "subtitle": "April 2026", "canvas": "\(canvas)", "quality": \(quality),
             "clips": [\(entries.joined(separator: ", "))]}
            """)
    }

    func parse(_ line: String) throws -> ReelInvocation {
        try ReelInvocation(line.split(separator: " ").map(String.init), workingDirectory: folder)
    }

    /// The request a command line parses to, finding subjects with `detectSubjects` (none by default,
    /// so crops stay centred and Vision never runs in tests).
    func request(_ line: String, detectSubjects: @escaping SubjectDetector = noSubjects) throws -> ReelRequest {
        guard case .compose(var request) = try parse(line) else {
            Issue.record("expected a compose request for \(line)")
            throw CancellationError()
        }
        request.detectSubjects = detectSubjects
        return request
    }
}

/// Serialized: each test encodes video, and running them all at once starves the timing-sensitive
/// suites that run alongside.
@Suite(.serialized) struct ComposeReelTests {
    @Test func anEditFileRendersItsSegmentsInOrderAsA30fpsH264Reel() async throws {
        let work = try ReelWork()
        try await work.clip("a.mov", seconds: 1.5, bands: [.red])
        try await work.clip("b.mov", seconds: 2.5, bands: [.blue])
        try work.write("clips.json", #"[{"id":"B","path":"b.mov"},{"id":"A","path":"a.mov"}]"#)
        try work.edit([("A", 0.25, 1.25), ("B", 0.5, 2.0)])

        let result = try await work.request("--output reel.mp4 --edit-from edit.json --inputs clips.json").run()
        #expect(result.output == work.file("reel.mp4"))
        #expect(result.width == 1080 && result.height == 1920)

        let reel = ReelReader(result.output)
        #expect(abs(try await reel.duration - 2.5) < 0.1)
        #expect(try await reel.size() == CGSize(width: 1080, height: 1920))
        #expect(abs(try await reel.frameRate() - 30) < 0.5)
        #expect(try await reel.codec() == kCMVideoCodecType_H264)
        #expect(try await reel.color(at: 0.5).matches(.red))
        #expect(try await reel.color(at: 2.0).matches(.blue))
    }

    @Test(arguments: [HDRTransfer.hlg, .pq])
    func anHDRClipRendersAsSDRRec709WithItsColoursNeitherWashedOutNorClipped(transfer: HDRTransfer) async throws {
        let work = try ReelWork()
        let grey = RGB(red: 128, green: 128, blue: 128)
        try await work.hdrClip("hdr.mov", transfer: transfer, seconds: 4, bands: [.red, .green, .blue, grey, .white])
        let source = try await ReelReader(work.file("hdr.mov")).colorProperties()
        #expect(source.transfer == transfer.name)
        try work.write("clips.json", #"[{"id":"H","path":"hdr.mov"}]"#)
        try work.edit([("H", 0, 4)], canvas: "landscape")

        let result = try await work.request("--output reel.mp4 --edit-from edit.json --inputs clips.json").run()
        #expect(result.failure == nil)

        let reel = ReelReader(result.output)
        #expect(try await reel.codec() == kCMVideoCodecType_H264)
        let color = try await reel.colorProperties()
        #expect(color.primaries == AVVideoColorPrimaries_ITU_R_709_2)
        #expect(color.transfer == AVVideoTransferFunction_ITU_R_709_2)
        #expect(color.matrix == AVVideoYCbCrMatrix_ITU_R_709_2)
        // After the title has faded, and before the reel fades out: each band's SDR colour, as the clip
        // was made from.
        for (index, expected) in [RGB.red, .green, .blue, grey, .white].enumerated() {
            let seen = try await reel.color(at: 2.9, x: (Double(index) + 0.5) / 5, y: 0.5)
            #expect(seen.matches(expected, tolerance: 30), "band \(index): \(seen), expected \(expected)")
        }
    }

    @Test func eachClipKeepsItsOwnSoundFadingInAndOutAtEveryCut() async throws {
        let work = try ReelWork()
        try await work.clip("a.mov", seconds: 2, bands: [.red])
        try await work.clip("b.mov", seconds: 2, bands: [.blue])
        try work.write("clips.json", #"[{"id":"A","path":"a.mov"},{"id":"B","path":"b.mov"}]"#)
        try work.edit([("A", 0.5, 1.5), ("B", 0.5, 1.5)])
        let result = try await work.request("--output reel.mp4 --edit-from edit.json --inputs clips.json").run()

        let reel = ReelReader(result.output)
        #expect(try await reel.hasAudio())
        // The tone is at half of full scale; 10 ms windows.
        let loudness = try await reel.loudness(window: 0.01)
        #expect(loudness.count >= 195)
        #expect(loudness[0] < 0.1)                      // fading in at the start
        #expect(loudness[50] > 0.35 && loudness[150] > 0.35) // full in the middle of each clip
        #expect(loudness[99] < 0.1 && loudness[100] < 0.1)  // down at the cut
        #expect(loudness[95] > 0.1 && loudness[105] > 0.1)  // but only briefly
    }

    @Test func aClipWithNoSoundIsSilentAndAReelOfSilentClipsHasNoSoundTrack() async throws {
        let work = try ReelWork()
        try await work.clip("a.mov", seconds: 1, bands: [.red], tone: false)
        try await work.clip("b.mov", seconds: 1, bands: [.blue])
        try work.write("clips.json", #"[{"id":"A","path":"a.mov"},{"id":"B","path":"b.mov"}]"#)
        try work.edit([("A", 0, 1), ("B", 0, 1)])
        let mixed = try await work.request("--output mixed.mp4 --edit-from edit.json --inputs clips.json").run()
        let loudness = try await ReelReader(mixed.output).loudness(window: 0.01)
        #expect(loudness[50] < 0.02 && loudness[150] > 0.35)

        try work.write("silent.json", #"[{"id":"A","path":"a.mov"}]"#)
        try work.edit([("A", 0, 1)], name: "silent-edit.json")
        let silent = try await work.request("--output silent.mp4 --edit-from silent-edit.json --inputs silent.json").run()
        #expect(silent.failure == nil)
        #expect(try await !ReelReader(silent.output).hasAudio())
        #expect(abs(try await ReelReader(silent.output).duration - 1) < 0.1)
    }

    @Test func theManifestBesideTheReelRecordsItsClipsSegmentsOrderCanvasQualityAndTitle() async throws {
        let work = try ReelWork()
        try await work.clip("a.mov", seconds: 1, bands: [.red])
        try await work.clip("b.mov", seconds: 1, bands: [.blue])
        try work.write("clips.json", #"[{"id":"A","path":"a.mov"},{"id":"B","path":"b.mov"}]"#)
        try work.edit([("B", 0.25, 0.75), ("A", 0, 0.5)], canvas: "square")
        let result = try await work.request("--output out.mp4 --edit-from edit.json --inputs clips.json").run()
        #expect(result.manifest == work.file("out.mp4.manifest.json"))

        let text = try String(contentsOf: result.manifest, encoding: .utf8)
        let manifest = try ReelManifest.read(from: result.manifest)
        #expect(manifest.version == 1)
        #expect(manifest.settings.title == "Spring" && manifest.settings.subtitle == "April 2026")
        #expect(manifest.settings.canvas == .square && manifest.settings.quality == .hd1080)
        #expect(text.contains(#""quality" : 1080"#) && text.contains(#""canvas" : "square""#))
        #expect(!text.contains(#""settings""#))  // Settings are top-level fields beside the clips.
        #expect(manifest.clips.map(\.id) == ["B", "A"])
        #expect(manifest.clips.map(\.start) == [0.25, 0] && manifest.clips.map(\.end) == [0.75, 0.5])
        // Clips by Photos ID alone: no paths to the exported files, which the skill deletes.
        #expect(!text.contains("b.mov") && !text.contains(#""file""#))

        let json = try result.json()
        #expect(json.contains(#""status":"ok""#))
        #expect(json.contains(#""output":"\#(work.file("out.mp4").path)""#))
        #expect(json.contains(#""manifest":"\#(work.file("out.mp4.manifest.json").path)""#))
        #expect(json.contains(#""width":1080"#) && json.contains(#""height":1080"#))
        #expect(json.contains(#""used":2"#) && json.contains(#""notUsed":[]"#))
        #expect(json.contains(#""duration":1"#))
    }

    @Test func theManifestRecordsEachClipsDateLabel() async throws {
        let work = try ReelWork()
        try await work.clip("a.mov", seconds: 1, bands: [.red])
        try await work.clip("b.mov", seconds: 1, bands: [.blue])
        try work.write("clips.json", #"[{"id":"A","path":"a.mov"},{"id":"B","path":"b.mov"}]"#)
        try work.edit([("A", 0, 1), ("B", 0, 1)], labels: ["B": "Dec 24"], version: 2)
        let result = try await work.request("--output out.mp4 --edit-from edit.json --inputs clips.json").run()

        let manifest = try ReelManifest.read(from: result.manifest)
        #expect(manifest.clips.map(\.label) == [nil, "Dec 24"])
        // A clip without a label has no label field, not an empty one.
        let text = try String(contentsOf: result.manifest, encoding: .utf8)
        #expect(text.components(separatedBy: #""label""#).count == 2)
    }

    @Test func aVersion1EditFileRendersAsBeforeWithNoDateLabels() async throws {
        let work = try ReelWork()
        try await work.clip("a.mov", seconds: 1, bands: [.blue])
        try await work.clip("b.mov", seconds: 2.5, bands: [.red])
        try work.write("clips.json", #"[{"id":"A","path":"a.mov"},{"id":"B","path":"b.mov"}]"#)
        // Version 1 had no labels, so one written into it anyway is not drawn.
        try work.edit([("A", 0, 1), ("B", 0, 2.5)], labels: ["B": "Dec 24"], version: 1)
        let request = try work.request("--output reel.mp4 --edit-from edit.json --inputs clips.json")
        #expect(request.edit.clips.map(\.label) == [nil, nil])
        let result = try await request.run()
        let reel = ReelReader(result.output)

        #expect(try await reel.lettering(at: 0.3).count > 2_000)  // The title, as before.
        let corner = Self.labelCorner
        #expect(try await reel.lettering(at: 1.6, rows: corner.rows, columns: corner.columns).count == 0)
        #expect(try ReelManifest.read(from: result.manifest).clips.map(\.label) == [nil, nil])
    }

    @Test func theTitleAndSubtitleShowOverTheOpeningClipThenFadeOut() async throws {
        let work = try ReelWork()
        try await work.clip("a.mov", seconds: 2.5, bands: [.blue])
        try await work.clip("b.mov", seconds: 2.5, bands: [.red])
        try work.write("clips.json", #"[{"id":"A","path":"a.mov"},{"id":"B","path":"b.mov"}]"#)
        try work.edit([("A", 0, 2.5), ("B", 0, 2.5)])
        let reel = ReelReader(try await work.request("--output reel.mp4 --edit-from edit.json --inputs clips.json")
            .run().output)

        // Light lettering over the first clip, in the lower part of the frame, clear of its centre.
        let early = try await reel.lettering(at: 0.5)
        #expect(early.count > 2_000)
        #expect(early.top > 0.55 && early.bottom < 0.95)
        #expect(try await reel.color(at: 0.5).matches(.blue))
        // Faded out by three seconds in: only the clip.
        #expect(try await reel.lettering(at: 3.2).count == 0)
        #expect(try await reel.lettering(at: 4.5).count == 0)
    }

    @Test func theTitleIsGoneBeforeAShortOpeningClipEnds() async throws {
        let work = try ReelWork()
        try await work.clip("a.mov", seconds: 1, bands: [.blue])
        try await work.clip("b.mov", seconds: 2.5, bands: [.red])
        try work.write("clips.json", #"[{"id":"A","path":"a.mov"},{"id":"B","path":"b.mov"}]"#)
        try work.edit([("A", 0, 1), ("B", 0, 2.5)])
        let reel = ReelReader(try await work.request("--output reel.mp4 --edit-from edit.json --inputs clips.json")
            .run().output)

        // Over the one-second opening clip, then never over the second.
        #expect(try await reel.lettering(at: 0.3).count > 2_000)
        for time in [1.05, 1.5, 2.2] { #expect(try await reel.lettering(at: time).count == 0, "\(time)") }
    }

    @Test func overALongOpeningClipTheTitleHoldsForTwoSecondsThenFadesByTwoAndThreeQuarters() async throws {
        let work = try ReelWork()
        try await work.clip("a.mov", seconds: 4, bands: [.blue])
        try work.write("clips.json", #"[{"id":"A","path":"a.mov"}]"#)
        try work.edit([("A", 0, 4)])
        let reel = ReelReader(try await work.request("--output reel.mp4 --edit-from edit.json --inputs clips.json")
            .run().output)
        #expect(try await reel.lettering(at: 1.9).count > 2_000)
        #expect(try await reel.lettering(at: 2.8).count == 0)
    }

    @Test func theTitleAndItsBandFadeInOverTheFirstQuarterSecond() async throws {
        let work = try ReelWork()
        try await work.clip("snow.mov", width: 180, height: 320, seconds: 4, bands: [.white])
        try work.write("clips.json", #"[{"id":"A","path":"snow.mov"}]"#)
        try work.edit([("A", 0, 4)])
        let reel = ReelReader(try await work.request("--output reel.mp4 --edit-from edit.json --inputs clips.json")
            .run().output)
        // The first frame is the clip alone: no lettering, no band.
        for y in [0.5, 0.78, 0.95] {
            #expect(try await reel.color(at: 0, x: 0.03, y: y).matches(.white, tolerance: 6), "\(y)")
        }
        // Halfway in, the band is part shaded; a quarter second in, it is at its full shade.
        let halfway = try await reel.color(at: 0.1, x: 0.03, y: 0.78)
        let full = try await reel.color(at: 0.3, x: 0.03, y: 0.78)
        #expect(full.red <= 210 && halfway.red > full.red + 5 && halfway.red < 250, "\(halfway), \(full)")
    }

    @Test func overABrightClipTheTitleReadsOnASoftBandThatFadesWithIt() async throws {
        let work = try ReelWork()
        try await work.clip("snow.mov", width: 180, height: 320, seconds: 4, bands: [.white])
        try work.write("clips.json", #"[{"id":"A","path":"snow.mov"}]"#)
        try work.edit([("A", 0, 4)])
        let reel = ReelReader(try await work.request("--output reel.mp4 --edit-from edit.json --inputs clips.json")
            .run().output)
        let titleRows = 0.72...0.84

        // While the title shows, its lettering stands out: near-white strokes (above 215) over a
        // band shaded clearly below them, not a white frame where nothing can be told apart...
        let early = try await reel.lettering(at: 0.5, rows: titleRows)
        let rowPixels = Double(1080 * 1920) * (titleRows.upperBound - titleRows.lowerBound)
        #expect(early.count > 2_000)
        #expect(Double(early.count) < rowPixels * 0.3)
        let beside = try await reel.color(at: 0.5, x: 0.03, y: 0.78)
        #expect([beside.red, beside.green, beside.blue].allSatisfy { $0 <= 210 }, "\(beside)")
        // ...yet soft and low in contrast: a light shade over the clip, not a dark box on it.
        #expect([beside.red, beside.green, beside.blue].allSatisfy { $0 > 200 }, "\(beside)")
        // Away from the band the clip is untouched.
        for y in [0.1, 0.3, 0.5] { #expect(try await reel.color(at: 0.5, x: 0.5, y: y).matches(.white, tolerance: 6)) }

        // After the title's fade, and before the reel's own, the band is gone with the lettering.
        for y in [0.5, 0.78, 0.95] {
            #expect(try await reel.color(at: 2.9, x: 0.03, y: y).matches(.white, tolerance: 6), "\(y)")
        }
    }

    /// The lower-left corner of the frame, as fractions from the top left, where a date label sits.
    static let labelCorner = (rows: 0.9...1.0, columns: 0.0...0.5)

    @Test func aClipWithADateLabelShowsItInTheLowerLeftClearOfTheTitle() async throws {
        let work = try ReelWork()
        try await work.clip("a.mov", seconds: 2.5, bands: [.blue])
        try await work.clip("b.mov", seconds: 2.5, bands: [.red])
        try work.write("clips.json", #"[{"id":"A","path":"a.mov"},{"id":"B","path":"b.mov"}]"#)
        try work.edit([("A", 0, 2.5), ("B", 0, 2.5)], labels: ["B": "Dec 24"], version: 2)
        let reel = ReelReader(try await work.request("--output reel.mp4 --edit-from edit.json --inputs clips.json")
            .run().output)
        let corner = Self.labelCorner

        // Light lettering low in the left of the frame, a second into the labelled clip...
        let label = try await reel.lettering(at: 3.5, rows: corner.rows, columns: corner.columns)
        #expect(label.count > 40, "\(label)")
        #expect(label.top > 0.9)
        // ...and none anywhere else: not to its right, nor in the title's place above it.
        #expect(try await reel.lettering(at: 3.5, rows: corner.rows, columns: 0.5...1).count == 0)
        #expect(try await reel.lettering(at: 3.5, rows: 0...0.9).count == 0)
        // While the title shows over the opening clip, which has no label, the corner is clear.
        #expect(try await reel.lettering(at: 0.5, rows: corner.rows, columns: corner.columns).count == 0)
        #expect(try await reel.color(at: 3.5).matches(.red))
    }

    @Test func aDateLabelIsInTheSubtitlesLightGreyNotPureWhite() async throws {
        let work = try ReelWork()
        try await work.clip("a.mov", seconds: 1, bands: [.blue])
        try await work.clip("b.mov", seconds: 2.5, bands: [.blue])
        try work.write("clips.json", #"[{"id":"A","path":"a.mov"},{"id":"B","path":"b.mov"}]"#)
        try work.edit([("A", 0, 1), ("B", 0, 2.5)], labels: ["B": "Dec 24"], version: 2)
        let reel = ReelReader(try await work.request("--output reel.mp4 --edit-from edit.json --inputs clips.json")
            .run().output)
        let corner = Self.labelCorner

        // The subtitle's ink is 0.93 grey, about 237 of 255: the label's strokes are light...
        #expect(try await reel.lettering(at: 1.8, rows: corner.rows, columns: corner.columns).count > 40)
        // ...but none of them are pure white, as the title's are.
        let white = try await reel.pixels(at: 1.8, rows: corner.rows, columns: corner.columns) {
            $0 > 248 && $1 > 248 && $2 > 248
        }
        #expect(white.count == 0, "\(white)")
    }

    @Test func aDateLabelsCapitalsAreAbout8PixelsTallAt1080() async throws {
        let work = try ReelWork()
        try await work.clip("a.mov", seconds: 1, bands: [.blue])
        try await work.clip("b.mov", seconds: 2.5, bands: [.blue])
        try work.write("clips.json", #"[{"id":"A","path":"a.mov"},{"id":"B","path":"b.mov"}]"#)
        try work.edit([("A", 0, 1), ("B", 0, 2.5)], labels: ["B": "Dec 24"], version: 2)
        let reel = ReelReader(try await work.request("--output reel.mp4 --edit-from edit.json --inputs clips.json")
            .run().output)
        let corner = Self.labelCorner

        // "Dec 24" has no descenders, so its light strokes span the capitals' height: an 11.7 pt font,
        // 1.08% of the 1080 px short edge, has capitals about 8 px tall. The frame is 1920 px tall.
        let label = try await reel.lettering(at: 1.8, rows: corner.rows, columns: corner.columns)
        let tall = (label.bottom - label.top) * 1920
        #expect((7...10).contains(tall), "\(tall)")
    }

    @Test func aDateLabelHoldsThenIsGoneByOneAndThreeQuarterSecondsIntoItsClip() async throws {
        let work = try ReelWork()
        try await work.clip("a.mov", seconds: 1, bands: [.blue])
        try await work.clip("b.mov", seconds: 3, bands: [.red])
        try await work.clip("c.mov", seconds: 2, bands: [.green])
        try work.write("clips.json", #"[{"id":"A","path":"a.mov"},{"id":"B","path":"b.mov"},{"id":"C","path":"c.mov"}]"#)
        try work.edit([("A", 0, 1), ("B", 0, 3), ("C", 0, 2)], labels: ["B": "Dec 24"], version: 2)
        let reel = ReelReader(try await work.request("--output reel.mp4 --edit-from edit.json --inputs clips.json")
            .run().output)
        let corner = Self.labelCorner
        func label(at time: Double) async throws -> Int {
            try await reel.lettering(at: time, rows: corner.rows, columns: corner.columns).count
        }

        // B starts at 1 s: the label is in by a quarter second, still held at 1.2 s, gone by 1.8 s.
        #expect(try await label(at: 1.4) > 40)
        #expect(try await label(at: 2.2) > 40)
        for time in [2.8, 3.5] { #expect(try await label(at: time) == 0, "\(time)") }
        // C has no label.
        for time in [4.3, 4.8] { #expect(try await label(at: time) == 0, "\(time)") }
    }

    @Test func aDateLabelIsGoneBeforeAShortClipEnds() async throws {
        let work = try ReelWork()
        try await work.clip("a.mov", seconds: 1, bands: [.blue])
        try await work.clip("b.mov", seconds: 1, bands: [.red])
        try await work.clip("c.mov", seconds: 2, bands: [.green])
        try work.write("clips.json", #"[{"id":"A","path":"a.mov"},{"id":"B","path":"b.mov"},{"id":"C","path":"c.mov"}]"#)
        try work.edit([("A", 0, 1), ("B", 0, 0.8), ("C", 0, 2)], labels: ["B": "Dec 24"], version: 2)
        let reel = ReelReader(try await work.request("--output reel.mp4 --edit-from edit.json --inputs clips.json")
            .run().output)
        let corner = Self.labelCorner
        func label(at time: Double) async throws -> Int {
            try await reel.lettering(at: time, rows: corner.rows, columns: corner.columns).count
        }

        // Over B's 0.8 s segment, from 1 s, the label shows partway and is gone as C starts at 1.8 s.
        #expect(try await label(at: 1.3) > 40)
        for time in [1.8, 1.85, 2.2] { #expect(try await label(at: time) == 0, "\(time)") }
    }

    @Test func overABrightClipADateLabelReadsOnItsShadowWithNoBand() async throws {
        let work = try ReelWork()
        try await work.clip("a.mov", seconds: 1, bands: [.blue])
        try await work.clip("snow.mov", width: 180, height: 320, seconds: 3, bands: [.white])
        try work.write("clips.json", #"[{"id":"A","path":"a.mov"},{"id":"B","path":"snow.mov"}]"#)
        try work.edit([("A", 0, 1), ("B", 0, 3)], labels: ["B": "Dec 24"], version: 2)
        let reel = ReelReader(try await work.request("--output reel.mp4 --edit-from edit.json --inputs clips.json")
            .run().output)
        let corner = Self.labelCorner

        // The soft shadow sets the white strokes apart from the white clip, close around them...
        let shade = try await reel.shade(at: 1.6, rows: corner.rows, columns: corner.columns)
        #expect(shade.count > 40, "\(shade)")
        #expect(shade.top > 0.94, "\(shade)")
        // ...with no band: beside the lettering, and above it, the clip is untouched.
        for (x, y) in [(0.03, 0.97), (0.45, 0.97), (0.03, 0.9), (0.5, 0.78)] {
            #expect(try await reel.color(at: 1.6, x: x, y: y).matches(.white, tolerance: 6), "\(x), \(y)")
        }
        // Once the label is gone, and before the reel fades out, the corner is white again.
        #expect(try await reel.shade(at: 2.9, rows: corner.rows, columns: corner.columns).count == 0)
    }

    @Test func eachClipCarriesItsOwnOverlayTimedWithinItsSegment() async throws {
        let work = try ReelWork()
        try await work.clip("a.mov", seconds: 1, bands: [.red])
        try await work.clip("b.mov", seconds: 2, bands: [.blue])
        try work.write("clips.json", #"[{"id":"A","path":"a.mov"},{"id":"B","path":"b.mov"}]"#)
        try work.edit([("A", 0, 1), ("B", 0.25, 1.75)])
        var request = try work.request("--output reel.mp4 --edit-from edit.json --inputs clips.json")
        // The opening clip carries the title; the others carry none.
        #expect(request.clips[0].overlay != nil && request.clips[1].overlay == nil)

        // Green over the first half second of B's segment, told that segment's 1.5 s length.
        request.clips[1].overlay = { frame, time, length in
            guard time < 0.5, abs(length - 1.5) < 0.05 else { return frame }
            return CIImage(color: CIColor(red: 20 / 255, green: 200 / 255, blue: 20 / 255))
                .cropped(to: frame.extent)
        }
        let reel = ReelReader(try await request.run().output)
        #expect(try await reel.color(at: 0.5).matches(.red))
        #expect(try await reel.color(at: 1.2).matches(.green))
        #expect(try await reel.color(at: 2.0).matches(.blue))
    }

    @Test func aPlanWithoutASubtitleShowsTheTitleAlone() async throws {
        let work = try ReelWork()
        try await work.clip("a.mov", seconds: 1, bands: [.blue])
        try work.write("clips.json", #"[{"id":"A","path":"a.mov"}]"#)
        try work.edit([("A", 0, 1)])
        try work.write("untitled.json", #"{"title": "Spring", "clips": [{"id": "A", "start": 0, "end": 1}]}"#)
        let both = try await ReelReader(work.request("--output both.mp4 --edit-from edit.json --inputs clips.json")
            .run().output).lettering(at: 0.5)
        let alone = try await ReelReader(work.request("--output alone.mp4 --edit-from untitled.json --inputs clips.json")
            .run().output).lettering(at: 0.5)

        #expect(alone.count > 1_000)
        // One line of lettering instead of two: shorter, and fewer lit pixels.
        #expect(alone.bottom - alone.top < (both.bottom - both.top) * 0.75)
        #expect(alone.count < both.count)
    }

    @Test func theLastClipFadesToBlackOverItsFinalSecondAndEarlierClipsAreUntouched() async throws {
        let work = try ReelWork()
        try await work.clip("a.mov", seconds: 1, bands: [.red])
        try await work.clip("b.mov", seconds: 3, bands: [.blue])
        try work.write("clips.json", #"[{"id":"A","path":"a.mov"},{"id":"B","path":"b.mov"}]"#)
        try work.edit([("A", 0, 1), ("B", 0, 3)])
        let reel = ReelReader(try await work.request("--output reel.mp4 --edit-from edit.json --inputs clips.json")
            .run().output)

        // The length is still what the segments add up to.
        let duration = try await reel.duration
        #expect(abs(duration - 4) < 0.05, "\(duration)")
        // The opening clip, to its last frame, and the last clip before its final second: their own colours.
        #expect(try await reel.color(at: 0.95).matches(.red, tolerance: 20))
        #expect(try await reel.color(at: 2.9).matches(.blue, tolerance: 20))
        // Across the final second the frame darkens step by step, to about black at the last frame.
        var previous = 256
        for time in [3.2, 3.4, 3.6, 3.8] {
            let seen = try await reel.color(at: time).brightness
            #expect(seen < previous - 20, "\(time): \(seen) after \(previous)")
            previous = seen
        }
        #expect(try await reel.color(at: duration - 0.01).isAboutBlack)
    }

    @Test func theLastClipsSoundFadesOutWithThePictureWhileOtherCutsKeepTheirShortDips() async throws {
        let work = try ReelWork()
        try await work.clip("a.mov", seconds: 1, bands: [.red])
        try await work.clip("b.mov", seconds: 3, bands: [.blue])
        try work.write("clips.json", #"[{"id":"A","path":"a.mov"},{"id":"B","path":"b.mov"}]"#)
        try work.edit([("A", 0, 1), ("B", 0, 3)])
        let reel = ReelReader(try await work.request("--output reel.mp4 --edit-from edit.json --inputs clips.json")
            .run().output)

        // The tone is at half of full scale; 10 ms windows. B plays from 1 s to 4 s, fading over 3 s to 4 s.
        let loudness = try await reel.loudness(window: 0.01)
        #expect(loudness.count >= 395)
        // The cut between A and B still dips only briefly.
        #expect(loudness[99] < 0.1 && loudness[100] < 0.1)
        #expect(loudness[95] > 0.1 && loudness[105] > 0.1)
        // Full until the fade starts.
        #expect(loudness[250] > 0.35 && loudness[295] > 0.35)
        // Across the final second the sound falls step by step, toward silence by the end.
        var previous = 1.0
        for index in [320, 340, 360, 380] {
            #expect(loudness[index] < previous - 0.03, "\(index): \(loudness[index]) after \(previous)")
            previous = loudness[index]
        }
        #expect(loudness[350] > 0.15 && loudness[350] < 0.35, "\(loudness[350])")
        #expect(loudness[392] < 0.05, "\(loudness[392])")
    }

    @Test func aReelWhoseLastClipHasNoSoundStillRendersWithTheCutsShortDip() async throws {
        let work = try ReelWork()
        try await work.clip("a.mov", seconds: 2, bands: [.red])
        try await work.clip("b.mov", seconds: 3, bands: [.blue], tone: false)
        try work.write("clips.json", #"[{"id":"A","path":"a.mov"},{"id":"B","path":"b.mov"}]"#)
        try work.edit([("A", 0, 2), ("B", 0, 3)])
        let result = try await work.request("--output reel.mp4 --edit-from edit.json --inputs clips.json").run()
        #expect(result.failure == nil)
        let reel = ReelReader(result.output)
        #expect(abs(try await reel.duration - 5) < 0.05)

        // A keeps its full sound up to its short fade at the cut; B is silent.
        let loudness = try await reel.loudness(window: 0.01)
        #expect(loudness.count >= 199)
        #expect(loudness[150] > 0.35 && loudness[195] > 0.1)
        #expect(loudness[199] < 0.1)
        #expect(loudness.dropFirst(205).allSatisfy { $0 < 0.02 })
    }

    @Test func aShortLastClipFadesOnlyOverItsFinalThird() async throws {
        let work = try ReelWork()
        try await work.clip("a.mov", seconds: 1, bands: [.red])
        try await work.clip("b.mov", seconds: 2, bands: [.blue])
        try work.write("clips.json", #"[{"id":"A","path":"a.mov"},{"id":"B","path":"b.mov"}]"#)
        try work.edit([("A", 0, 1), ("B", 0, 2)])
        let reel = ReelReader(try await work.request("--output reel.mp4 --edit-from edit.json --inputs clips.json")
            .run().output)

        // B plays from 1 s to 3 s and fades over its final 0.67 s, from about 2.33 s.
        #expect(try await reel.color(at: 2.25).matches(.blue, tolerance: 20))
        let partway = try await reel.color(at: 2.65).brightness
        #expect(partway > 60 && partway < 190, "\(partway)")
        #expect(try await reel.color(at: 2.99).isAboutBlack)
    }

    @Test(arguments: [1.0, 1.01]) func aVeryShortLastClipStillEndsOnABlackFrame(first: Double) async throws {
        let work = try ReelWork()
        try await work.clip("a.mov", seconds: 1.5, bands: [.red])
        try await work.clip("b.mov", seconds: 1, bands: [.blue])
        try work.write("clips.json", #"[{"id":"A","path":"a.mov"},{"id":"B","path":"b.mov"}]"#)
        try work.edit([("A", 0, first), ("B", 0, 0.3)])
        let reel = ReelReader(try await work.request("--output reel.mp4 --edit-from edit.json --inputs clips.json")
            .run().output)

        // B fades over its final 0.1 s, about three frames; whichever frame the reel ends on is black, whether
        // the reel's end falls on a frame (1.3 s) or between two (1.31 s).
        let end = try await reel.duration
        let last = try await reel.color(at: end - 0.001)
        #expect(last.isAboutBlack, "\(first): \(last) at \(end)")
    }

    @Test func letteringOverTheLastClipFadesWithTheFrame() async throws {
        let work = try ReelWork()
        try await work.clip("a.mov", seconds: 2.75, bands: [.blue])
        try work.write("clips.json", #"[{"id":"A","path":"a.mov"}]"#)
        try work.edit([("A", 0, 2.75)])
        let reel = ReelReader(try await work.request("--output reel.mp4 --edit-from edit.json --inputs clips.json")
            .run().output)
        /// How many pixels of the frame at `time` have every channel above `floor`.
        func pixels(at time: Double, above floor: UInt8) async throws -> Int {
            try await reel.pixels(at: time, rows: 0...1, columns: 0...1) { $0 > floor && $1 > floor && $2 > floor }.count
        }

        // In a 2.75 s one-clip reel the title holds, full, until 2 s, while the fade starts at 1.75 s:
        // white strokes before the fade...
        let before = try await pixels(at: 1.6, above: 248)
        #expect(before > 500)
        // ...and, while the title still holds but the frame is darkening, the title dimmed with it: still
        // there, lighter than the clip, but its white gone (bar a few pixels of compression noise).
        #expect(try await pixels(at: 1.95, above: 120) > 500)
        #expect(try await pixels(at: 1.95, above: 248) < before / 100)
    }

    @Test func whenTheLastClipIsLeftOutTheClipThatEndsTheReelFades() async throws {
        let work = try ReelWork()
        try await work.clip("a.mov", seconds: 2, bands: [.red])
        try await work.clip("b.mov", seconds: 1, bands: [.blue])
        try work.write("clips.json", #"[{"id":"A","path":"a.mov"},{"id":"B","path":"b.mov"}]"#)
        try work.edit([("A", 0, 2), ("B", 0, 3)])
        let result = try await work.request("--output reel.mp4 --edit-from edit.json --inputs clips.json").run()
        #expect(result.notUsed.map(\.id) == ["B"])
        let reel = ReelReader(result.output)

        // A, 2 s long, ends the reel and fades over its final 0.67 s.
        #expect(try await reel.color(at: 1.25).matches(.red, tolerance: 20))
        #expect(try await reel.color(at: 1.99).isAboutBlack)
    }

    @Test func whenAnUnreadableLastClipIsLeftOutTheClipThatEndsTheReelFadesInPictureAndSound() async throws {
        let work = try ReelWork()
        try await work.clip("a.mov", seconds: 3, bands: [.red])
        try work.write("broken.mov", "not a video")
        try work.write("clips.json", #"[{"id":"A","path":"a.mov"},{"id":"B","path":"broken.mov"}]"#)
        try work.edit([("A", 0, 3), ("B", 0, 1)])
        let result = try await work.request("--output reel.mp4 --edit-from edit.json --inputs clips.json").run()
        #expect(result.notUsed.map(\.reason) == ["unreadable"])
        let reel = ReelReader(result.output)

        // A ends the reel: full until its final second, then black at its last frame...
        #expect(try await reel.color(at: 1.9).matches(.red, tolerance: 20))
        #expect(try await reel.color(at: try await reel.duration - 0.01).isAboutBlack)
        // ...and its sound fades with it, over 2 s to 3 s, rather than dipping only at its very end.
        let loudness = try await reel.loudness(window: 0.01)
        #expect(loudness.count >= 295)
        #expect(loudness[150] > 0.35 && loudness[195] > 0.35)
        #expect(loudness[250] > 0.15 && loudness[250] < 0.35, "\(loudness[250])")
        #expect(loudness[292] < 0.05, "\(loudness[292])")
    }

    @Test func aDateLabelOnAShortLastClipFadesWithTheFrame() async throws {
        let work = try ReelWork()
        try await work.clip("a.mov", seconds: 1, bands: [.blue])
        try await work.clip("b.mov", seconds: 1.75, bands: [.blue])
        try await work.clip("c.mov", seconds: 1, bands: [.blue])
        try work.write("two.json", #"[{"id":"A","path":"a.mov"},{"id":"B","path":"b.mov"}]"#)
        try work.write("three.json", #"[{"id":"A","path":"a.mov"},{"id":"B","path":"b.mov"},{"id":"C","path":"c.mov"}]"#)
        try work.edit([("A", 0, 1), ("B", 0, 1.75)], labels: ["B": "Dec 24"], version: 2, name: "ends.json")
        try work.edit([("A", 0, 1), ("B", 0, 1.75), ("C", 0, 1)], labels: ["B": "Dec 24"], version: 2,
                      name: "continues.json")
        let ends = ReelReader(try await work.request("--output ends.mp4 --edit-from ends.json --inputs two.json")
            .run().output)
        let continues = ReelReader(try await work.request(
            "--output continues.mp4 --edit-from continues.json --inputs three.json").run().output)
        let corner = Self.labelCorner

        // B's label holds, full, until 1.25 s into it, while B's end fade starts at 1.17 s. At 1.24 s into B
        // the label is as light as ever where B doesn't end the reel...
        let full = try await continues.lettering(at: 2.24, rows: corner.rows, columns: corner.columns).count
        #expect(full > 40, "\(full)")
        // ...and dimmed with the frame where it does: still there, but mostly no longer near white.
        let dimmed = try await ends.lettering(at: 2.24, rows: corner.rows, columns: corner.columns).count
        #expect(dimmed < full / 3, "\(dimmed) of \(full)")
        #expect(try await ends.pixels(at: 2.24, rows: corner.rows, columns: corner.columns) {
            $0 > 120 && $1 > 120 && $2 > 120
        }.count > 40)
        // At the reel's last frame the corner is as black as the rest.
        let last = try await ends.duration - 0.01
        #expect(try await ends.pixels(at: last, rows: corner.rows, columns: corner.columns) {
            $0 > 16 || $1 > 16 || $2 > 16
        }.count == 0)
    }

    @Test func aVersion1EditFileStillEndsWithTheFade() async throws {
        let work = try ReelWork()
        try await work.clip("a.mov", seconds: 1, bands: [.blue])
        try await work.clip("b.mov", seconds: 3, bands: [.red])
        try work.write("clips.json", #"[{"id":"A","path":"a.mov"},{"id":"B","path":"b.mov"}]"#)
        try work.edit([("A", 0, 1), ("B", 0, 3)], version: 1)
        let reel = ReelReader(try await work.request("--output reel.mp4 --edit-from edit.json --inputs clips.json")
            .run().output)

        #expect(try await reel.color(at: 2.9).matches(.red, tolerance: 20))
        let partway = try await reel.color(at: 3.5).brightness
        #expect(partway > 60 && partway < 190, "\(partway)")
        #expect(try await reel.color(at: try await reel.duration - 0.01).isAboutBlack)
    }

    @Test func aClipCloseToTheCanvasShapeIsCroppedToFillItAroundItsSubject() async throws {
        let work = try ReelWork()
        // A 3:4 clip, close to the portrait canvas, in quarters: red, green, green, blue.
        try await work.clip("a.mov", width: 240, height: 320, seconds: 1, bands: [.red, .green, .green, .blue])
        try work.write("clips.json", #"[{"id":"A","path":"a.mov"}]"#)
        try work.edit([("A", 0, 1)])
        let line = "--output reel.mp4 --edit-from edit.json --inputs clips.json"
        func reel(subject: CGRect?) async throws -> ReelReader {
            ReelReader(try await work.request(line, detectSubjects: { _ in SubjectBoxes(subject: subject) }).run().output)
        }

        // With nothing found, the crop keeps the centre: three quarters of the width, from 1/8 to 7/8.
        let centred = try await reel(subject: nil)
        #expect(try await centred.color(at: 0.5, x: 0.05, y: 0.5).matches(.red))
        #expect(try await centred.color(at: 0.5, x: 0.95, y: 0.5).matches(.blue))
        for y in [0.02, 0.98] { #expect(try await centred.color(at: 0.5, x: 0.5, y: y).matches(.green)) }

        // A subject at the left edge moves the crop as far left as the clip allows, dropping the blue.
        let left = try await reel(subject: CGRect(x: 0, y: 0.4, width: 0.2, height: 0.2))
        #expect(try await left.color(at: 0.5, x: 0.05, y: 0.5).matches(.red))
        #expect(try await left.color(at: 0.5, x: 0.95, y: 0.5).matches(.green))

        // One at the right edge drops the red instead.
        let right = try await reel(subject: CGRect(x: 0.85, y: 0.4, width: 0.15, height: 0.2))
        #expect(try await right.color(at: 0.5, x: 0.05, y: 0.5).matches(.green))
        #expect(try await right.color(at: 0.5, x: 0.95, y: 0.5).matches(.blue))
    }

    @Test func aClipFarFromTheCanvasShapeIsShownWholeOverABlurredFillWithNoBlackBars() async throws {
        let work = try ReelWork()
        // A wide clip in thirds: red, green, blue.
        try await work.clip("a.mov", width: 480, height: 160, seconds: 1, bands: [.red, .green, .blue])
        try work.write("clips.json", #"[{"id":"A","path":"a.mov"}]"#)
        try work.edit([("A", 0, 1)])
        // A subject is never asked for: nothing is cropped.
        let line = "--output p.mp4 --edit-from edit.json --inputs clips.json"
        let portrait = ReelReader(try await work.request(line, detectSubjects: { _ in
            Issue.record("a clip drawn whole needs no subject")
            return .none
        }).run().output)

        // The whole clip across the middle of the portrait canvas...
        #expect(try await portrait.color(at: 0.5, x: 0.05, y: 0.5).matches(.red))
        #expect(try await portrait.color(at: 0.5, x: 0.5, y: 0.5).matches(.green))
        #expect(try await portrait.color(at: 0.5, x: 0.95, y: 0.5).matches(.blue))
        // ...over an enlarged copy of its middle above and below it, where bars would be.
        for x in [0.05, 0.5, 0.95] {
            for y in [0.05, 0.3, 0.7, 0.95] { #expect(try await portrait.color(at: 0.5, x: x, y: y).matches(.green)) }
        }

        // A tall clip on a landscape canvas: whole in the middle, its enlarged copy at the sides.
        try await work.clip("b.mov", width: 160, height: 480, seconds: 1, bands: [.red, .green, .blue])
        try work.write("tall.json", #"[{"id":"A","path":"b.mov"}]"#)
        try work.edit([("A", 0, 1)], canvas: "landscape", name: "landscape.json")
        let landscape = ReelReader(try await work.request(
            "--output l.mp4 --edit-from landscape.json --inputs tall.json").run().output)
        #expect(try await landscape.color(at: 0.5, x: 0.45, y: 0.5).matches(.red))
        #expect(try await landscape.color(at: 0.5, x: 0.55, y: 0.5).matches(.blue))
        for (x, color) in [(0.05, RGB.red), (0.95, RGB.blue)] {
            for y in [0.05, 0.5, 0.95] { #expect(try await landscape.color(at: 0.5, x: x, y: y).matches(color)) }
        }
    }

    /// A clip stored 320 by 240 pixels, green with a blue left quarter and a red top quarter, that plays
    /// upright by `rotation`.
    private func sideways(_ work: ReelWork, _ rotation: Rotation, name: String = "a.mov") async throws {
        try await work.clip(name, width: 320, height: 240, seconds: 1, bands: [.blue, .green, .green, .green],
                            top: .red, rotation: rotation)
    }

    @Test func aClipShotSidewaysPlaysUprightAndIsCroppedByItsUprightShape() async throws {
        let work = try ReelWork()
        // Turned a quarter clockwise, the stored top is upright at the right and the stored left at the
        // top. Upright 3:4, close to the portrait canvas: cropped to fill, three quarters of its width.
        try await sideways(work, .quarter)
        try work.write("clips.json", #"[{"id":"A","path":"a.mov"}]"#)
        try work.edit([("A", 0, 1)])
        let reel = ReelReader(try await work.request("--output reel.mp4 --edit-from edit.json --inputs clips.json")
            .run().output)
        #expect(try await reel.color(at: 0.5, x: 0.95, y: 0.5).matches(.red))
        #expect(try await reel.color(at: 0.5, x: 0.5, y: 0.05).matches(.blue))
        #expect(try await reel.color(at: 0.5, x: 0.05, y: 0.5).matches(.green))
        #expect(try await reel.color(at: 0.5, x: 0.5, y: 0.95).matches(.green))
        #expect(try await reel.color(at: 0.5, x: 0.5, y: 0.5).matches(.green))
    }

    @Test func aClipShotUpsideDownPlaysUpright() async throws {
        let work = try ReelWork()
        // Turned half round, the stored top is upright at the bottom and the stored left at the right.
        // Upright 4:3, close to the landscape canvas: cropped to fill, three quarters of its height.
        try await sideways(work, .half)
        try work.write("clips.json", #"[{"id":"A","path":"a.mov"}]"#)
        try work.edit([("A", 0, 1)], canvas: "landscape")
        let reel = ReelReader(try await work.request("--output reel.mp4 --edit-from edit.json --inputs clips.json")
            .run().output)
        #expect(try await reel.color(at: 0.5, x: 0.5, y: 0.95).matches(.red))
        #expect(try await reel.color(at: 0.5, x: 0.95, y: 0.5).matches(.blue))
        #expect(try await reel.color(at: 0.5, x: 0.05, y: 0.5).matches(.green))
        #expect(try await reel.color(at: 0.5, x: 0.5, y: 0.05).matches(.green))
    }

    @Test func aClipShotSidewaysTheOtherWayPlaysUpright() async throws {
        let work = try ReelWork()
        // Turned three quarters clockwise, the stored top is upright at the left and the stored left at
        // the bottom.
        try await sideways(work, .threeQuarters)
        try work.write("clips.json", #"[{"id":"A","path":"a.mov"}]"#)
        try work.edit([("A", 0, 1)])
        let reel = ReelReader(try await work.request("--output reel.mp4 --edit-from edit.json --inputs clips.json")
            .run().output)
        #expect(try await reel.color(at: 0.5, x: 0.05, y: 0.5).matches(.red))
        #expect(try await reel.color(at: 0.5, x: 0.5, y: 0.95).matches(.blue))
        #expect(try await reel.color(at: 0.5, x: 0.95, y: 0.5).matches(.green))
        #expect(try await reel.color(at: 0.5, x: 0.5, y: 0.05).matches(.green))
    }

    @Test func aClipStoredTallButPlayedWideIsShownWholeOverABlurredFillOnAPortraitCanvas() async throws {
        let work = try ReelWork()
        // Stored 240 by 320, close to the portrait canvas, but a quarter turn plays it 320 by 240: too
        // far from the canvas's shape to crop, so drawn whole across the middle and no subject is asked for.
        try await work.clip("a.mov", width: 240, height: 320, seconds: 1, bands: [.blue, .green, .green, .green],
                            top: .red, rotation: .quarter)
        try work.write("clips.json", #"[{"id":"A","path":"a.mov"}]"#)
        try work.edit([("A", 0, 1)])
        let reel = ReelReader(try await work.request("--output reel.mp4 --edit-from edit.json --inputs clips.json",
                                                     detectSubjects: { _ in
            Issue.record("a clip drawn whole needs no subject")
            return .none
        }).run().output)
        // The whole upright clip, 1080 by 810, centred: red at its right, blue along its top.
        #expect(try await reel.color(at: 0.5, x: 0.95, y: 0.5).matches(.red))
        #expect(try await reel.color(at: 0.5, x: 0.05, y: 0.5).matches(.green))
        #expect(try await reel.color(at: 0.5, x: 0.5, y: 0.33).matches(.blue))
        #expect(try await reel.color(at: 0.5, x: 0.5, y: 0.6).matches(.green))
    }

    @Test func aSubjectAwareCropOnASidewaysClipAimsAtTheSubjectInItsUprightFrame() async throws {
        let work = try ReelWork()
        try await sideways(work, .quarter)
        try work.write("clips.json", #"[{"id":"A","path":"a.mov"}]"#)
        try work.edit([("A", 0, 1)])
        let line = "--output reel.mp4 --edit-from edit.json --inputs clips.json"
        func reel(subject: CGRect) async throws -> ReelReader {
            ReelReader(try await work.request(line, detectSubjects: { frame in
                // The detector is shown the upright frame: taller than wide.
                #expect(frame.height > frame.width, "\(frame.width)x\(frame.height)")
                return SubjectBoxes(subject: subject)
            }).run().output)
        }
        // Upright, red fills the right quarter. A subject at the left edge drops it from the crop...
        let left = try await reel(subject: CGRect(x: 0, y: 0.4, width: 0.2, height: 0.2))
        #expect(try await left.color(at: 0.5, x: 0.95, y: 0.5).matches(.green))
        #expect(try await left.color(at: 0.5, x: 0.05, y: 0.5).matches(.green))
        // ...and one at the right edge keeps all of it: a third of the canvas's width.
        let right = try await reel(subject: CGRect(x: 0.85, y: 0.4, width: 0.15, height: 0.2))
        #expect(try await right.color(at: 0.5, x: 0.7, y: 0.5).matches(.red))
        #expect(try await right.color(at: 0.5, x: 0.6, y: 0.5).matches(.green))
    }

    @Test func theFinalReelTakesItsCanvasAndQualityFromTheEditFile() async throws {
        let work = try ReelWork()
        try await work.clip("a.mov", seconds: 0.5, bands: [.red])
        try work.write("clips.json", #"[{"id":"A","path":"a.mov"}]"#)
        try work.edit([("A", 0, 0.5)], canvas: "square", quality: 2160)
        let result = try await work.request("--output r.mp4 --edit-from edit.json --inputs clips.json").run()
        #expect(result.width == 2160 && result.height == 2160)
        #expect(try await ReelReader(result.output).size() == CGSize(width: 2160, height: 2160))
        #expect(try ReelManifest.read(from: result.manifest).settings.quality == .uhd2160)

        // An edit file at 2160 doubles the portrait canvas; leaving out canvas and quality gives 1080 portrait.
        try work.edit([("A", 0, 0.5)], canvas: "portrait", quality: 2160, name: "uhd.json")
        let uhd = try work.request("--output r.mp4 --edit-from uhd.json --inputs clips.json").pixelSize
        #expect(uhd.width == 2160 && uhd.height == 3840)
        try work.write("plain.json", #"{"title": "T", "clips": [{"id": "A", "start": 0, "end": 0.5}]}"#)
        let plain = try work.request("--output r.mp4 --edit-from plain.json --inputs clips.json")
        #expect(plain.edit == ReelEdit(settings: ReelSettings(title: "T"), clips: [ReelEdit.Clip(id: "A", start: 0, end: 0.5)]))
        #expect(plain.pixelSize.width == 1080 && plain.pixelSize.height == 1920)
    }

    @Test func anEditFileWhoseClipsDoNotMatchTheInputsIsAUsageErrorSayingHowToFixIt() throws {
        let work = try ReelWork()
        try work.edit([("A", 0, 1), ("B", 0, 1), ("C", 0, 1)])
        // B failed to export, C is not listed at all, and X is not in the edit file.
        try work.write("clips.json", #"[{"id":"A","path":"a.mov"},{"id":"B","error":"timed_out","message":"..."},"#
                       + #"{"id":"X","path":"x.mov"}]"#)
        let line = "--output reel.mp4 --edit-from edit.json --inputs clips.json"
        #expect(message { _ = try work.parse(line) }
            == "The --inputs clips do not match the edit file edit.json. Missing: B, C. Not in the edit file: X. "
            + "Export exactly the edit file's clips, or take the missing ones out of the edit file.")
        #expect(throws: UsageError.self) { _ = try work.parse(line) }
    }

    @Test(arguments: [
        ("[]", "The edit file must be a JSON object: {\"version\": 2, \"title\": \"...\", \"subtitle\": \"...\", \"canvas\": "
            + "\"portrait\", \"quality\": 1080, \"clips\": [{\"id\": \"ID1\", \"start\": 0.0, \"end\": 3.0, "
            + "\"label\": \"Dec 24\"}, ...]}"),
        (#"{"clips": [{"id": "A", "start": 0, "end": 1}]}"#, "The edit file needs a title."),
        (#"{"title": "T", "clips": []}"#,
         "The edit file's clips must list at least one clip: {\"id\", \"start\", \"end\"}."),
        (#"{"title": "T", "clips": [{"start": 0, "end": 1}]}"#, "Clip 1 in the edit file needs an id: its Photos ID."),
        (#"{"title": "T", "clips": [{"id": "A", "start": 0}]}"#,
         "Clip A in the edit file needs a start and an end, in seconds."),
        (#"{"title": "T", "clips": [{"id": "A", "start": 2, "end": 1}]}"#,
         "Clip A in the edit file must start at 0 s or later and end after it starts; it runs from 2.0 to 1.0."),
        (#"{"title": "T", "clips": [{"id": "A", "start": 0, "end": 1}, {"id": "A", "start": 1, "end": 2}]}"#,
         "The edit file lists clip A more than once; a reel plays each clip once."),
        (#"{"title": "T", "canvas": "round", "clips": [{"id": "A", "start": 0, "end": 1}]}"#,
         "canvas must be one of: landscape, portrait, square."),
        (#"{"title": "T", "quality": 720, "clips": [{"id": "A", "start": 0, "end": 1}]}"#,
         "quality must be one of: 1080, 2160."),
        (#"{"version": 3, "title": "T", "clips": [{"id": "A", "start": 0, "end": 1}]}"#,
         "The edit file is version 3; this compose-reel reads versions 1 to 2. Draft the reel again."),
    ])
    func invalidEditFilesAreUsageErrors(edit: String, expected: String) throws {
        let work = try ReelWork()
        try work.write("clips.json", #"[{"id":"A","path":"a.mov"}]"#)
        try work.write("edit.json", edit)
        let line = "--output reel.mp4 --edit-from edit.json --inputs clips.json"
        #expect(message { _ = try work.parse(line) } == "Invalid --edit-from file edit.json: \(expected)")
        #expect(throws: UsageError.self) { _ = try work.parse(line) }
    }

    @Test(arguments: [
        ("--output reel.mp4 --edit-from edit.json --inputs clips.json --music song.mp3",
         "Unknown option --music for compose-reel. Run compose-reel --help for usage."),
        ("--edit-from edit.json --inputs clips.json", "Give an --output path ending in .mp4."),
        ("--output reel.mov --edit-from edit.json --inputs clips.json", "The --output path must end in .mp4."),
        ("--output reel.mp4 --edit-from", "Give a value after --edit-from."),
        ("--output reel.mp4 --output r.mp4", "Give --output only once."),
        ("--output reel.mp4 a.mov", "compose-reel takes its clips from --edit-from and --inputs, not as arguments: a.mov."),
        ("--output reel.mp4 --inputs clips.json", "Give an --edit-from file and the --inputs list of files for its clips."),
        ("--output reel.mp4 --edit-from edit.json", "Give an --edit-from file and the --inputs list of files for its clips."),
        ("--output reel.mp4 --edit-from missing.json --inputs clips.json", "Could not read the --edit-from file missing.json."),
        ("--output reel.mp4 --edit-from edit.json --inputs missing.json", "Could not read the --inputs file missing.json."),
        ("--output reel.mp4 --edit-from edit.json --inputs edit.json",
         "Invalid --inputs file edit.json: it must be the JSON printed by photos export-clips, [{id, path} | {id, error, message}]."),
        ("--output reel.mp4 --edit-from edit.json --inputs collage.json",
         "Invalid --inputs file collage.json: it must be the JSON printed by photos export-clips, [{id, path} | {id, error, message}]."),
        ("--output reel.mp4 --edit-from edit.json --inputs clips.json --canvas square",
         "--canvas is for a --draft; the final reel is rendered exactly as the edit file says. Set the canvas in the plan and draft again."),
        ("--output reel.mp4 --edit-from edit.json --inputs clips.json --quality 2160",
         "--quality is for a --draft; the final reel is rendered exactly as the edit file says. Set the quality in the plan and draft again."),
    ])
    func rejectsInvalidCommandLines(line: String, expected: String) throws {
        let work = try ReelWork()
        try work.write("clips.json", #"[{"id":"A","path":"a.mov"}]"#)
        // A collage's inputs shape, not an export report.
        try work.write("collage.json", #"[{"file":"a.mov","photoID":"A"}]"#)
        try work.edit([("A", 0, 1)])
        #expect(message { _ = try work.parse(line) } == expected)
        #expect(throws: UsageError.self) { _ = try work.parse(line) }
    }

    @Test func helpAndVersion() throws {
        let work = try ReelWork()
        guard case .help = try work.parse("--help") else { Issue.record("expected help"); return }
        guard case .help = try work.parse("-h") else { Issue.record("expected help"); return }
        guard case .version = try work.parse("--version") else { Issue.record("expected version"); return }
        #expect(ReelInvocation.versionText == "compose-reel \(PhotoCollage.version)")
        for option in ["--output", "--edit-from <edit.json>", "--inputs <clips.json>", "--canvas", "--quality 1080|2160",
                       "Exit status", "date label", #""label": "Dec 24""#, "version 1", "fades to black",
                       "its sound fades out with it"] {
            #expect(ReelInvocation.usage.contains(option), "\(option)")
        }
    }

    @Test func unreadableClipsAndSegmentsPastTheirClipAreLeftOutAndExitWithFour() async throws {
        let work = try ReelWork()
        try await work.clip("a.mov", seconds: 1, bands: [.red])
        try await work.clip("c.mov", seconds: 1, bands: [.blue])
        try work.write("broken.mov", "not a video")
        try work.write("clips.json", #"[{"id":"A","path":"a.mov"},{"id":"B","path":"broken.mov"},"#
                       + #"{"id":"C","path":"c.mov"},{"id":"D","path":"gone.mov"}]"#)
        try work.edit([("A", 0, 1), ("B", 0, 1), ("C", 0.5, 3), ("D", 0, 1)])
        let result = try await work.request("--output reel.mp4 --edit-from edit.json --inputs clips.json").run()

        #expect(result.used == 1)
        #expect(result.notUsed.map(\.id) == ["B", "C", "D"])
        #expect(result.notUsed.map(\.reason) == ["unreadable", "segment_out_of_range", "unreadable"])
        #expect(result.notUsed[1].message
            == "The segment ends at 3.00 s but the clip is only 1.00 s long. Give an end within the clip.")
        #expect(result.failure == PhotosFailure(
            "3 of 4 clips were left out of the reel; see notUsed in the JSON output.", exitCode: 4))
        #expect(try result.json().contains(#""notUsed":[{"id":"B","message":"The clip's file could not be read as a "#
            + #"video. Export the clip again.","reason":"unreadable"}"#))
        // The reel is still written, with what could be used.
        #expect(abs(try await ReelReader(result.output).duration - 1) < 0.1)
        #expect(try ReelManifest.read(from: result.manifest).clips.map(\.id) == ["A"])
    }

    @Test func aReelWithNoUsableClipFails() async throws {
        let work = try ReelWork()
        try work.write("broken.mov", "not a video")
        try work.write("clips.json", #"[{"id":"B","path":"broken.mov"}]"#)
        try work.edit([("B", 0, 1)])
        let request = try work.request("--output reel.mp4 --edit-from edit.json --inputs clips.json")
        await #expect(throws: ReelError.noClipsUsable(.editFile, [.init(id: "B", reason: "unreadable",
            message: "The clip's file could not be read as a video. Export the clip again.")])) {
            _ = try await request.run()
        }
        #expect(ReelError.noClipsUsable(.editFile, [.init(id: "B", reason: "unreadable", message: "")]).localizedDescription
            == "None of the edit file's clips could be used: B (unreadable). Export the clips again or choose others.")
        #expect(!FileManager.default.fileExists(atPath: work.file("reel.mp4.manifest.json").path))
    }

    @Test func anOutputFolderThatDoesNotExistFails() async throws {
        let work = try ReelWork()
        try await work.clip("a.mov", seconds: 0.5, bands: [.red])
        try work.write("clips.json", #"[{"id":"A","path":"a.mov"}]"#)
        try work.edit([("A", 0, 0.5)])
        let request = try work.request("--output nowhere/reel.mp4 --edit-from edit.json --inputs clips.json")
        await #expect(throws: CollageError.cannotWrite(work.file("nowhere/reel.mp4").path)) { _ = try await request.run() }
    }
}
