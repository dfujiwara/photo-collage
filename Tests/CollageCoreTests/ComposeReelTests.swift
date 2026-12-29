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
}
