import CollageCore
import CoreGraphics
import Foundation
import Testing

/// A temporary working folder holding a readable JPEG `a.jpg` and an unreadable `broken.jpg`.
private final class Work {
    let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("compose-\(UUID().uuidString)", isDirectory: true)

    init() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let context = CGContext(data: nil, width: 40, height: 20, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 40, height: 20))
        try JPEG.encode(context.makeImage()!).write(to: file("a.jpg"))
        try Data("not an image".utf8).write(to: file("broken.jpg"))
    }

    deinit { try? FileManager.default.removeItem(at: folder) }

    func file(_ name: String) -> URL { folder.appendingPathComponent(name) }

    func parse(_ line: String) throws -> ComposeInvocation {
        try ComposeInvocation(line.split(separator: " ").map(String.init), workingDirectory: folder)
    }

    func request(_ line: String) throws -> ComposeRequest {
        guard case .compose(let request) = try parse(line) else {
            Issue.record("expected a compose request for \(line)")
            throw CancellationError()
        }
        return request
    }
}

@Suite struct ComposeTests {
    @Test func parsesOutputSettingsAndPhotosRelativeToTheWorkingFolder() throws {
        let work = try Work()
        let request = try work.request("--output out/collage.jpg --layout hero --canvas square a.jpg")
        #expect(request.output == work.file("out/collage.jpg").standardizedFileURL)
        #expect(request.format == .jpeg)
        #expect(request.settings == CollageSettings(layout: .hero, canvas: .square, printSize: .size12x8,
                                                    background: .white))
        #expect(request.photos == [CollagePhoto(file: work.file("a.jpg").standardizedFileURL.path)])
    }

    @Test(arguments: [
        ("--output collage.jpg --frame wide a.jpg", "Unknown option --frame for compose-collage. Run compose-collage --help for usage."),
        ("--output --layout a.jpg", "Give a value after --output."),
        ("--output collage.jpg --layout", "Give a value after --layout."),
        ("--output collage.jpg --layout hero --layout grid a.jpg", "Give --layout only once."),
        ("a.jpg", "Give an --output path ending in .jpg or .pdf."),
        ("--output collage.png a.jpg", "The --output path must end in .jpg, .jpeg, or .pdf."),
        ("--output collage.jpg --canvas round a.jpg", "--canvas must be one of: landscape, portrait, square."),
        ("--output collage.pdf --manifest m.json --layout hero",
         "--manifest already records the photos and settings; give only --output with it."),
        ("--output collage.jpg --inputs missing.json", "Could not read the --inputs file missing.json."),
    ])
    func rejectsInvalidCommandLines(line: String, expected: String) throws {
        let work = try Work()
        #expect(message { _ = try work.parse(line) } == expected)
        #expect(throws: UsageError.self) { _ = try work.parse(line) }
    }

    @Test func helpAndVersion() throws {
        let work = try Work()
        guard case .help = try work.parse("--help") else { Issue.record("expected help"); return }
        guard case .version = try work.parse("--version") else { Issue.record("expected version"); return }
        #expect(ComposeInvocation.versionText == "compose-collage \(PhotoCollage.version)")
        #expect(PhotosInvocation.versionText == "photos \(PhotoCollage.version)")
    }

    @Test func eachOutputGetsItsOwnManifestSoAPDFKeepsTheJPEGsManifest() throws {
        let work = try Work()
        let jpeg = try work.request("--output collage.jpg --layout hero a.jpg").run()
        #expect(jpeg.manifest == work.file("collage.jpg.manifest.json").standardizedFileURL)

        let pdf = try work.request("--output collage.pdf --manifest collage.jpg.manifest.json").run()
        #expect(pdf.manifest == work.file("collage.pdf.manifest.json").standardizedFileURL)

        #expect(try CollageManifest.read(from: jpeg.manifest).format == .jpeg)
        #expect(try CollageManifest.read(from: pdf.manifest).format == .pdf)
        #expect(try CollageManifest.read(from: pdf.manifest).settings.layout == .hero)
    }

    @Test func aCompleteCollageIsNoFailure() throws {
        let work = try Work()
        let result = try work.request("--output collage.jpg a.jpg").run()
        #expect(result.failure == nil)
        #expect(result.used == 1)
    }

    @Test func skippedPhotosExitWithFourAfterWritingTheCollage() throws {
        let work = try Work()
        let result = try work.request("--output collage.jpg a.jpg broken.jpg").run()
        #expect(FileManager.default.fileExists(atPath: result.output.path))
        #expect(result.skipped == [work.file("broken.jpg").standardizedFileURL.path])
        #expect(result.failure == PhotosFailure(
            "1 of 2 photos were left out of the collage; see skipped and notExported in the JSON output.",
            exitCode: 4))
    }

    @Test func photosThatWereNotExportedExitWithFour() throws {
        let work = try Work()
        try Data(#"[{"id":"A","path":"a.jpg"},{"id":"B","error":"timed_out","message":"..."}]"#.utf8)
            .write(to: work.file("inputs.json"))
        let request = try work.request("--output collage.jpg --inputs inputs.json")
        // Paths inside the list are relative to the working folder, like the command line's.
        #expect(request.photos == [CollagePhoto(file: work.file("a.jpg").standardizedFileURL.path, photoID: "A")])
        let result = try request.run()
        #expect(result.notExported == ["B"])
        #expect(result.failure?.exitCode == 4)
        let json = try result.json()
        #expect(json.contains(#""notExported":["B"]"#))
        #expect(json.contains(#""status":"ok""#))
    }
}
