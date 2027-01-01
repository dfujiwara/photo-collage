import CollageCore
import Foundation
import Testing

private func exportClips(_ line: String, in directory: String = "/Users/me/work") throws -> ClipExportRequest {
    guard case .exportClips(let request) = try photos(line, in: directory) else {
        Issue.record("expected an export-clips command for \(line)")
        throw CancellationError()
    }
    return request
}

@Suite struct ClipExportTests {
    @Test func parsesIDsAndOutputFolderAtTheDefaultQuality() throws {
        let request = try exportClips("export-clips --ids V/L0/001,L/L0/001,V/L0/001 --output ./clips")
        #expect(request.ids == ["V/L0/001", "L/L0/001"])
        #expect(request.output.path == "/Users/me/work/clips")
        #expect(request.quality == .hd1080)
    }

    @Test func qualityChoosesTheResolution() throws {
        #expect(try exportClips("export-clips --ids V --quality 2160 --output out").quality == .uhd2160)
        #expect(try exportClips("export-clips --quality 1080 --ids V --output out").quality == .hd1080)
    }

    @Test(arguments: [
        ("export-clips --output out", "Give the clips to export with --ids ID1,ID2."),
        ("export-clips --ids V", "Give a folder to export into with --output DIR."),
        ("export-clips --ids V,,L --output out", "Separate photo IDs in --ids with single commas."),
        ("export-clips --ids V --quality 720 --output out", "--quality must be one of: 1080, 2160."),
        ("export-clips --ids V --quality 4k --output out", "--quality must be one of: 1080, 2160."),
        ("export-clips --ids V --quality --output out", "Give a value after --quality."),
        (
            "export-clips --ids V --output out --size 512",
            "Unknown option --size for photos export-clips. Run photos --help for usage."
        ),
        (
            "export --ids V --quality 1080 --output out",
            "Unknown option --quality for photos export. Run photos --help for usage."
        ),
    ])
    func rejectsInvalidArguments(line: String, expected: String) {
        #expect(throws: UsageError(expected)) { _ = try exportClips(line) }
    }

    @Test func clipsAreNamedAfterTheirOriginalAsMovieFiles() {
        #expect(ExportNaming.clipFileName(for: "IMG_0002.MP4") { _ in false } == "IMG_0002.mov")
        #expect(ExportNaming.clipFileName(for: "IMG_0001.MOV") { _ in false } == "IMG_0001.mov")
    }

    @Test func sharedClipNamesGetNumberedNames() {
        let folder: Set<String> = ["IMG_0001.mov", "IMG_0001-2.mov"]
        #expect(ExportNaming.clipFileName(for: "IMG_0001.MOV") { folder.contains($0) } == "IMG_0001-3.mov")
    }

    @Test(arguments: [
        ("../../etc/passwd", "passwd.mov"),
        ("a/b.mov", "b.mov"),
        ("", "clip.mov"),
        ("..", "clip.mov"),
        ("x:y.mp4", "x_y.mov"),
    ])
    func clipNamesStayInsideTheFolder(original: String, expected: String) {
        #expect(ExportNaming.clipFileName(for: original) { _ in false } == expected)
    }

    @Test func reportMapsEveryClipToAFileOrAReasonInRequestOrder() throws {
        let report = PhotoReport.export(
            [
                PhotoResult(id: "V/L0/001", outcome: .saved(URL(fileURLWithPath: "/tmp/clips/IMG_0002.mov"))),
                PhotoResult(id: "P/L0/001", outcome: .failed(.notAClip)),
                PhotoResult(id: "L/L0/001", outcome: .failed(.timedOut(.clip))),
            ], items: "clips")
        #expect(
            try report.json() == """
                [{"id":"V/L0/001","path":"/tmp/clips/IMG_0002.mov"},\
                {"error":"not_a_clip","id":"P/L0/001","message":"This item is a still photo with no motion to export. \
                Use a video or Live Photo ID printed by photos search --media video,live."},\
                {"error":"timed_out","id":"L/L0/001","message":"The download from iCloud made no progress for 60 seconds, \
                so it was stopped. Check the network and iCloud Photos, then try again or choose another photo."}]
                """)
    }

    @Test func someClipsFailingExitsWithFourAndCountsClips() {
        let ok = PhotoResult(id: "V", outcome: .saved(URL(fileURLWithPath: "/tmp/V.mov")))
        let bad = PhotoResult(id: "P", outcome: .failed(.notAClip))
        #expect(PhotoReport.export([ok, ok], items: "clips").failure == nil)
        #expect(
            PhotoReport.export([ok, bad, bad], items: "clips").failure
                == PhotosFailure(
                    "2 of 3 clips could not be exported; see the error for each in the JSON output.", exitCode: 4))
    }

    @Test func usageDocumentsClipExport() {
        #expect(PhotosInvocation.usage.contains("photos export-clips --ids ID1,ID2 [--quality 1080|2160] --output DIR"))
    }
}
