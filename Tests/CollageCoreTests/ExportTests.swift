import CollageCore
import Foundation
import Testing

private func export(_ line: String, in directory: String = "/Users/me/work") throws -> ExportRequest {
    guard case .export(let request) = try photos(line, in: directory) else {
        Issue.record("expected an export command for \(line)")
        throw CancellationError()
    }
    return request
}

@Suite struct ExportTests {
    @Test func parsesIDsAndOutputFolder() throws {
        let request = try export("export --ids A/L0/001,B/L0/001 --output /tmp/selected")
        #expect(request.ids == ["A/L0/001", "B/L0/001"])
        #expect(request.output.path == "/tmp/selected")
    }

    @Test func relativeOutputIsResolvedAgainstTheWorkingDirectory() throws {
        let request = try export("export --output ./selected --ids A")
        #expect(request.output.path == "/Users/me/work/selected")
    }

    @Test func repeatedIDsAreExportedOnce() throws {
        #expect(try export("export --ids B,A,B --output out").ids == ["B", "A"])
    }

    @Test(arguments: [
        ("export --output out", "Give the photos to export with --ids ID1,ID2."),
        ("export --ids A", "Give a folder to export into with --output DIR."),
        ("export --ids A,,B --output out", "Separate photo IDs in --ids with single commas."),
        ("export --ids A, --output out", "Separate photo IDs in --ids with single commas."),
        ("export --ids A --output", "Give a value after --output."),
        (
            "export --ids A --output out --size 512",
            "Unknown option --size for photos export. Run photos --help for usage."
        ),
    ])
    func rejectsInvalidArguments(line: String, expected: String) {
        #expect(message { _ = try export(line) } == expected)
    }

    @Test func keepsTheOriginalFileNameWhenFree() {
        #expect(ExportNaming.fileName(for: "IMG_0001.HEIC") { _ in false } == "IMG_0001.HEIC")
    }

    @Test func sharedFileNamesGetDistinctNumberedNames() {
        var folder: Set<String> = ["IMG_0001.HEIC", "IMG_0001-2.HEIC"]
        let third = ExportNaming.fileName(for: "IMG_0001.HEIC") { folder.contains($0) }
        #expect(third == "IMG_0001-3.HEIC")
        folder.insert(third)
        #expect(ExportNaming.fileName(for: "IMG_0001.HEIC") { folder.contains($0) } == "IMG_0001-4.HEIC")
    }

    @Test func numbersFilesWithoutAnExtension() {
        #expect(ExportNaming.fileName(for: "scan") { $0 == "scan" } == "scan-2")
    }

    @Test(arguments: [
        ("../../etc/passwd", "passwd"),
        ("a/b.jpg", "b.jpg"),
        (".hidden.jpg", "hidden.jpg"),
        ("", "photo"),
        ("..", "photo"),
        ("x:y.jpg", "x_y.jpg"),
    ])
    func fileNamesStayInsideTheFolder(original: String, expected: String) {
        #expect(ExportNaming.fileName(for: original) { _ in false } == expected)
    }

    @Test func jsonMapsEveryIDToAFileOrAReasonInRequestOrder() throws {
        let report = PhotoReport.export([
            PhotoResult(id: "B/L0/001", outcome: .saved(URL(fileURLWithPath: "/tmp/out/IMG_0001.HEIC"))),
            PhotoResult(id: "A/L0/001", outcome: .failed(.timedOut(.original))),
            PhotoResult(id: "C/L0/001", outcome: .failed(.unavailable(detail: "The network is offline."))),
        ])
        #expect(
            try report.json() == """
                [{"id":"B/L0/001","path":"/tmp/out/IMG_0001.HEIC"},\
                {"error":"timed_out","id":"A/L0/001","message":"The download from iCloud made no progress for 60 seconds, \
                so it was stopped. Check the network and iCloud Photos, then try again or choose another photo."},\
                {"error":"unavailable","id":"C/L0/001","message":"The photo could not be loaded (The network is offline.). \
                Check iCloud Photos and the network connection, then try again."}]
                """)
    }

    @Test func failureMessageCountsFailedPhotos() {
        let ok = PhotoResult(id: "A", outcome: .saved(URL(fileURLWithPath: "/tmp/a.jpg")))
        let bad = PhotoResult(id: "B", outcome: .failed(.noOriginal))
        #expect(PhotoReport.export([ok, ok]).failureMessage == nil)
        #expect(
            PhotoReport.export([ok, bad, bad]).failureMessage
                == "2 of 3 photos could not be exported; see the error for each in the JSON output.")
        #expect(
            PhotoReport.export([bad]).failureMessage
                == "1 of 1 photos could not be exported; see the error for each in the JSON output.")
        #expect(PhotoReport.export([ok, bad]).failure?.exitCode == 4)
    }
}
