import CollageCore
import Foundation
import Testing

private func export(_ line: String, in directory: String = "/Users/me/work") throws -> ExportRequest {
    let tokens = line.split(separator: " ").map(String.init)
    guard case .export(let request) = try PhotosInvocation(tokens, workingDirectory: URL(fileURLWithPath: directory))
    else {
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
        ("export --ids A --output out --size 512", "Unknown option --size for photos export. Run photos --help for usage."),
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
        let results: [ExportResult] = [
            ExportResult(id: "B/L0/001", outcome: .exported(URL(fileURLWithPath: "/tmp/out/IMG_0001.HEIC"))),
            ExportResult(id: "A/L0/001", outcome: .failed("No photo with this ID is in the library.")),
        ]
        #expect(try ExportResult.json(results) == """
            [{"id":"B/L0/001","path":"/tmp/out/IMG_0001.HEIC"},\
            {"error":"No photo with this ID is in the library.","id":"A/L0/001"}]
            """)
    }

    @Test func failureSummaryCountsFailedPhotos() {
        let ok = ExportResult(id: "A", outcome: .exported(URL(fileURLWithPath: "/tmp/a.jpg")))
        let bad = ExportResult(id: "B", outcome: .failed("Could not download."))
        #expect(ExportResult.failureSummary([ok, ok]) == nil)
        #expect(ExportResult.failureSummary([ok, bad, bad])
            == "2 of 3 photos could not be exported; see the error for each in the JSON output.")
        #expect(ExportResult.failureSummary([bad])
            == "1 of 1 photos could not be exported; see the error for each in the JSON output.")
    }
}
