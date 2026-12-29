import AVFoundation
import CollageCore
import Foundation
import Testing

/// A temporary working folder for `compose-reel` runs.
private final class ReelWork {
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
              tone: Bool = true) async throws {
        try await SyntheticClip.write(to: file(name), width: width, height: height, seconds: seconds,
                                      bands: bands, tone: tone)
    }

    /// An edit file of clips `(id, start, end)` in order.
    @discardableResult
    func edit(_ clips: [(String, Double, Double)], canvas: String = "portrait", quality: Int = 1080,
              name: String = "edit.json") throws -> URL {
        let entries = clips.map { #"{"id": "\#($0.0)", "start": \#($0.1), "end": \#($0.2)}"# }
        return try write(name, """
            {"title": "Spring", "subtitle": "April 2026", "canvas": "\(canvas)", "quality": \(quality),
             "clips": [\(entries.joined(separator: ", "))]}
            """)
    }

    func parse(_ line: String) throws -> ReelInvocation {
        try ReelInvocation(line.split(separator: " ").map(String.init), workingDirectory: folder)
    }

    func request(_ line: String) throws -> ReelRequest {
        guard case .compose(let request) = try parse(line) else {
            Issue.record("expected a compose request for \(line)")
            throw CancellationError()
        }
        return request
    }
}

@Suite struct ComposeReelTests {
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
        #expect(manifest.title == "Spring" && manifest.subtitle == "April 2026")
        #expect(manifest.canvas == .square && manifest.quality == .hd)
        #expect(text.contains(#""quality" : 1080"#) && text.contains(#""canvas" : "square""#))
        #expect(manifest.clips.map(\.id) == ["B", "A"])
        #expect(manifest.clips.map(\.start) == [0.25, 0] && manifest.clips.map(\.end) == [0.75, 0.5])
        #expect(manifest.clips.map(\.file) == [work.file("b.mov").path, work.file("a.mov").path])

        let json = try result.json()
        #expect(json.contains(#""status":"ok""#))
        #expect(json.contains(#""output":"\#(work.file("out.mp4").path)""#))
        #expect(json.contains(#""manifest":"\#(work.file("out.mp4.manifest.json").path)""#))
        #expect(json.contains(#""width":1080"#) && json.contains(#""height":1080"#))
        #expect(json.contains(#""used":2"#) && json.contains(#""notUsed":[]"#))
        #expect(json.contains(#""duration":1"#))
    }

    @Test func eachClipIsScaledAndCroppedToFillTheCanvasAroundItsCentre() async throws {
        let work = try ReelWork()
        // A wide clip in thirds: red, green, blue.
        try await work.clip("a.mov", width: 480, height: 160, seconds: 1, bands: [.red, .green, .blue])
        try work.write("clips.json", #"[{"id":"A","path":"a.mov"}]"#)
        try work.edit([("A", 0, 1)])

        // On the portrait canvas only the middle of the clip shows, filling the frame.
        let portrait = ReelReader(try await work.request("--output p.mp4 --edit-from edit.json --inputs clips.json").run().output)
        for x in [0.05, 0.5, 0.95] {
            for y in [0.05, 0.5, 0.95] { #expect(try await portrait.color(at: 0.5, x: x, y: y).matches(.green)) }
        }

        // On a landscape canvas, more of the clip shows: still filling it, still centred.
        let landscape = ReelReader(try await work.request(
            "--output l.mp4 --edit-from edit.json --inputs clips.json --canvas landscape").run().output)
        #expect(try await landscape.size() == CGSize(width: 1920, height: 1080))
        #expect(try await landscape.color(at: 0.5, x: 0.02, y: 0.05).matches(.red))
        #expect(try await landscape.color(at: 0.5, x: 0.5, y: 0.95).matches(.green))
        #expect(try await landscape.color(at: 0.5, x: 0.98, y: 0.5).matches(.blue))
    }

    @Test func qualityAndCanvasOptionsOverrideTheEditFile() async throws {
        let work = try ReelWork()
        try await work.clip("a.mov", seconds: 0.5, bands: [.red])
        try work.write("clips.json", #"[{"id":"A","path":"a.mov"}]"#)
        try work.edit([("A", 0, 0.5)], canvas: "landscape", quality: 1080)
        let request = try work.request("--output r.mp4 --edit-from edit.json --inputs clips.json --canvas square --quality 2160")
        #expect(request.edit.canvas == .square && request.edit.quality == .uhd)
        let result = try await request.run()
        #expect(result.width == 2160 && result.height == 2160)
        #expect(try await ReelReader(result.output).size() == CGSize(width: 2160, height: 2160))
        #expect(try ReelManifest.read(from: result.manifest).quality == .uhd)

        // An edit file at 2160 doubles the portrait canvas; leaving out canvas and quality gives 1080 portrait.
        try work.edit([("A", 0, 0.5)], canvas: "portrait", quality: 2160, name: "uhd.json")
        let uhd = try work.request("--output r.mp4 --edit-from uhd.json --inputs clips.json").pixelSize
        #expect(uhd.width == 2160 && uhd.height == 3840)
        try work.write("plain.json", #"{"title": "T", "clips": [{"id": "A", "start": 0, "end": 0.5}]}"#)
        let plain = try work.request("--output r.mp4 --edit-from plain.json --inputs clips.json")
        #expect(plain.edit == ReelEdit(title: "T", clips: [ReelEdit.Clip(id: "A", start: 0, end: 0.5)]))
        #expect(plain.pixelSize.width == 1080 && plain.pixelSize.height == 1920)
    }
}
