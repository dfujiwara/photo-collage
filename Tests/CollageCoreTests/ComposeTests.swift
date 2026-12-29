import CollageCore
import CoreGraphics
import Foundation
import ImageIO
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

    /// Writes `name` with the given text and returns its URL.
    @discardableResult
    func write(_ name: String, _ text: String) throws -> URL {
        let url = file(name)
        try Data(text.utf8).write(to: url)
        return url
    }

    /// A plan for the given IDs, featuring `featured`, in the top-left corner.
    @discardableResult
    func plan(_ order: [String], featured: [String], name: String = "plan.json") throws -> URL {
        let quoted = { (ids: [String]) in ids.map { "\"\($0)\"" }.joined(separator: ",") }
        return try write(name, """
            {"title": "Spring", "subtitle": "April 2026", "canvas": "landscape", "printSize": "6x4",
             "order": [\(quoted(order))], "featured": [\(quoted(featured))], "titleCorner": "top-left"}
            """)
    }

    /// Writes a solid-coloured JPEG of the given size.
    func jpeg(_ name: String, width: Int, height: Int, red: CGFloat, green: CGFloat, blue: CGFloat) throws {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(red: red, green: green, blue: blue, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        try JPEG.encode(context.makeImage()!).write(to: file(name))
    }

    func parse(_ line: String) throws -> ComposeInvocation {
        try ComposeInvocation(line.split(separator: " ").map(String.init), workingDirectory: folder)
    }

    func request(_ line: String) throws -> ComposeRequest {
        guard case .compose(var request) = try parse(line) else {
            Issue.record("expected a compose request for \(line)")
            throw CancellationError()
        }
        request.detectSubjects = noSubjects
        return request
    }
}

private let exportList = #"[{"id":"A","path":"a.jpg"},{"id":"B","error":"timed_out","message":"..."}]"#

@Suite struct ComposeTests {
    @Test func aPlanPicksItsPhotosFromTheInputsInThePlansOrder() throws {
        let work = try Work()
        try work.write("c.jpg", "")
        // A thumbnails list holds more previews than the plan uses.
        try work.write("previews.json", #"[{"id":"A","path":"a.jpg"},{"id":"X","path":"x.jpg"},{"id":"C","path":"c.jpg"}]"#)
        try work.plan(["C", "A"], featured: ["A"])
        let request = try work.request("--output out/collage.jpg --plan plan.json --inputs previews.json")
        #expect(request.output == work.file("out/collage.jpg").standardizedFileURL)
        #expect(request.format == .jpeg)
        #expect(request.plan == LayoutPlan(title: "Spring", subtitle: "April 2026", canvas: .landscape,
                                           printSize: .size6x4, order: ["C", "A"], featured: ["A"],
                                           titleCorner: .topLeft))
        // Paths inside the list are relative to the working folder, like the command line's.
        #expect(request.photos == [CollagePhoto(file: work.file("c.jpg").standardizedFileURL.path, photoID: "C"),
                                   CollagePhoto(file: work.file("a.jpg").standardizedFileURL.path, photoID: "A")])
        #expect(request.notExported.isEmpty)
    }

    @Test func canvasAndPrintSizeOptionsOverrideThePlan() throws {
        let work = try Work()
        try work.write("inputs.json", exportList)
        try work.plan(["A"], featured: ["A"])
        let request = try work.request("--output c.jpg --plan plan.json --inputs inputs.json --canvas square --print-size 18x12")
        #expect(request.settings == CollageSettings(canvas: .square, printSize: .size18x12))
    }

    @Test func aPlanMayLeaveOutItsSubtitleCanvasAndPrintSize() throws {
        let work = try Work()
        try work.write("inputs.json", exportList)
        try work.write("plan.json", #"{"title": "T", "order": ["A"], "featured": ["A"], "titleCorner": "bottom-right"}"#)
        let plan = try work.request("--output c.jpg --plan plan.json --inputs inputs.json").plan
        #expect(plan == LayoutPlan(title: "T", order: ["A"], featured: ["A"], titleCorner: .bottomRight))
        #expect(plan.settings == CollageSettings(canvas: .landscape, printSize: .size12x8))
    }

    @Test(arguments: [
        (#"{"title":"T","order":["A"],"featured":["A"],"titleCorner":"middle"}"#,
         "titleCorner must be one of: top-left, top-right, bottom-left, bottom-right."),
        (#"{"title":"T","order":["A"],"featured":["B"],"titleCorner":"top-left"}"#,
         "Featured photo B is not in the plan's order."),
        (#"{"title":"T","order":["A","B","C","D"],"featured":["A","B","C","D"],"titleCorner":"top-left"}"#,
         "The plan must feature 1 to 3 photos; it features 4."),
        (#"{"title":"T","order":["A"],"featured":[],"titleCorner":"top-left"}"#,
         "The plan must feature 1 to 3 photos; it features 0."),
        (#"{"title":"T","order":[],"featured":["A"],"titleCorner":"top-left"}"#,
         "The plan's order must list at least one photo ID."),
        ("{\"title\":\"T\",\"order\":[\((1...21).map { "\"P\($0)\"" }.joined(separator: ","))],\"featured\":[\"P1\"],\"titleCorner\":\"top-left\"}",
         "The plan's order lists 21 photos; a collage holds at most 20."),
        (#"{"title":"T","order":["A","A"],"featured":["A"],"titleCorner":"top-left"}"#,
         "The plan's order lists A more than once."),
        (#"{"title":"T","order":["A"],"featured":["A"],"titleCorner":"top-left","canvas":"round"}"#,
         "canvas must be one of: landscape, portrait, square."),
        (#"{"order":["A"],"featured":["A"],"titleCorner":"top-left"}"#, "The plan needs a title."),
        ("[]", "The plan must be a JSON object: {title, subtitle, canvas, printSize, order, featured, titleCorner}, "
            + "with order and featured as arrays of Photos IDs."),
    ])
    func invalidPlansAreUsageErrors(plan: String, expected: String) throws {
        let work = try Work()
        try work.write("inputs.json", exportList)
        try work.write("plan.json", plan)
        let line = "--output c.jpg --plan plan.json --inputs inputs.json"
        #expect(message { _ = try work.parse(line) } == "Invalid --plan file plan.json: \(expected)")
        #expect(throws: UsageError.self) { _ = try work.parse(line) }
    }

    @Test(arguments: [
        ("--output collage.jpg --frame wide", "Unknown option --frame for compose-collage. Run compose-collage --help for usage."),
        ("--output --plan p.json", "Give a value after --output."),
        ("--output collage.jpg --plan", "Give a value after --plan."),
        ("--output collage.jpg --plan a --plan b", "Give --plan only once."),
        ("--plan plan.json", "Give an --output path ending in .jpg or .pdf."),
        ("--output collage.png", "The --output path must end in .jpg, .jpeg, or .pdf."),
        ("--output collage.jpg --layout hero --plan plan.json",
         "--layout was removed: compose-collage has one layout, arranged by the --plan file."),
        ("--output collage.jpg --background white",
         "--background was removed: every collage is drawn on a warm off-white background."),
        ("--output collage.jpg a.jpg",
         "compose-collage takes its photos from --plan and --inputs, not as arguments: a.jpg."),
        ("--output collage.jpg --inputs inputs.json", "Give a --plan file and the --inputs list of files for its photos."),
        ("--output collage.jpg --plan plan.json", "Give a --plan file and the --inputs list of files for its photos."),
        ("--output collage.jpg --plan missing.json --inputs inputs.json", "Could not read the --plan file missing.json."),
        ("--output collage.jpg --plan plan.json --inputs missing.json", "Could not read the --inputs file missing.json."),
        ("--output collage.jpg --plan plan.json --inputs inputs.json --canvas round",
         "--canvas must be one of: landscape, portrait, square."),
        ("--output collage.pdf --manifest m.json --plan plan.json",
         "--manifest already records the photos and plan; give only --output with it."),
        ("--output collage.jpg --plan plan.json --inputs inputs.json --seed two",
         "--seed must be a whole number, such as 1."),
        ("--output collage.pdf --manifest m.json --seed 2",
         "--manifest already records the photos and plan; give only --output with it."),
        ("--output draft.jpg --manifest m.json --draft",
         "--draft renders from a --plan and --inputs; it cannot re-render a --manifest."),
        ("--output draft.pdf --plan plan.json --inputs inputs.json --draft",
         "A --draft is a JPEG; give an --output path ending in .jpg or .jpeg."),
    ])
    func rejectsInvalidCommandLines(line: String, expected: String) throws {
        let work = try Work()
        try work.write("inputs.json", exportList)
        try work.plan(["A"], featured: ["A"])
        #expect(message { _ = try work.parse(line) } == expected)
        #expect(throws: UsageError.self) { _ = try work.parse(line) }
    }

    @Test func helpAndVersion() throws {
        let work = try Work()
        guard case .help = try work.parse("--help") else { Issue.record("expected help"); return }
        guard case .version = try work.parse("--version") else { Issue.record("expected version"); return }
        #expect(ComposeInvocation.versionText == "compose-collage \(PhotoCollage.version)")
        #expect(PhotosInvocation.versionText == "photos \(PhotoCollage.version)")
        #expect(ComposeInvocation.usage.contains("--plan <plan.json>"))
        #expect(ComposeInvocation.usage.contains("--layout-from <file>"))
        let options = ComposeInvocation.usage.replacingOccurrences(of: "--layout-from", with: "")
        #expect(!options.contains("--layout") && !options.contains("--background"))
    }

    @Test func theManifestRecordsThePlanAndAPDFReRendersTheSameArrangement() throws {
        let work = try Work()
        try work.write("inputs.json", #"[{"id":"A","path":"a.jpg"},{"id":"B","path":"broken.jpg"}]"#)
        try work.plan(["B", "A"], featured: ["A"])
        let jpeg = try work.request("--output collage.jpg --plan plan.json --inputs inputs.json").run()
        #expect(jpeg.manifest == work.file("collage.jpg.manifest.json").standardizedFileURL)

        let recorded = try CollageManifest.read(from: try #require(jpeg.manifest))
        #expect(recorded.version == 2)
        #expect(recorded.format == .jpeg)
        #expect(recorded.photos == [CollagePhoto(file: work.file("a.jpg").standardizedFileURL.path, photoID: "A")])
        #expect(recorded.plan.title == "Spring" && recorded.plan.featured == ["A"] && recorded.plan.order == ["B", "A"])

        let request = try work.request("--output collage.pdf --manifest collage.jpg.manifest.json")
        #expect(request.photos == recorded.photos && request.plan == recorded.plan)
        let pdf = try request.run()
        #expect(pdf.manifest == work.file("collage.pdf.manifest.json").standardizedFileURL)
        // Re-rendering lays out only the photos the first render used, so nothing is missing.
        #expect(pdf.failure == nil)
        let reread = try CollageManifest.read(from: try #require(pdf.manifest))
        #expect(reread.format == .pdf)
        #expect(reread.photos == recorded.photos && reread.plan == recorded.plan)
    }

    @Test func aCompleteCollageIsNoFailure() throws {
        let work = try Work()
        try work.write("inputs.json", exportList)
        try work.plan(["A"], featured: ["A"])
        let result = try work.request("--output collage.jpg --plan plan.json --inputs inputs.json").run()
        #expect(result.failure == nil)
        #expect(result.used == 1)
        #expect(result.width == 1800 && result.height == 1200)
    }

    @Test func skippedPhotosExitWithFourAfterWritingTheCollage() throws {
        let work = try Work()
        try work.write("inputs.json", #"[{"id":"A","path":"a.jpg"},{"id":"B","path":"broken.jpg"}]"#)
        try work.plan(["A", "B"], featured: ["A"])
        let result = try work.request("--output collage.jpg --plan plan.json --inputs inputs.json").run()
        #expect(FileManager.default.fileExists(atPath: result.output.path))
        #expect(result.skipped == [work.file("broken.jpg").standardizedFileURL.path])
        #expect(result.failure == PhotosFailure(
            "1 of 2 photos were left out of the collage; see skipped and notExported in the JSON output.",
            exitCode: 4))
    }

    @Test func planPhotosWithNoFileInTheInputsAreNotExportedAndExitWithFour() throws {
        let work = try Work()
        try work.write("inputs.json", exportList)
        // B failed to export; C is not in the list at all.
        try work.plan(["A", "B", "C"], featured: ["B"])
        let request = try work.request("--output collage.jpg --plan plan.json --inputs inputs.json")
        #expect(request.photos == [CollagePhoto(file: work.file("a.jpg").standardizedFileURL.path, photoID: "A")])
        let result = try request.run()
        #expect(result.notExported == ["B", "C"])
        #expect(result.failure?.exitCode == 4)
        let json = try result.json()
        #expect(json.contains(#""notExported":["B","C"]"#))
        #expect(json.contains(#""status":"ok""#))
    }

    @Test func theSeedIsRecordedInTheManifestAndReRenderingReproducesTheCollage() throws {
        let work = try Work()
        let ids = ["A", "B", "C", "D", "E", "F"]
        try work.write("inputs.json", "[" + ids.map { #"{"id":"\#($0)","path":"a.jpg"}"# }.joined(separator: ",") + "]")
        try work.plan(ids, featured: ["A"])
        let line = "--plan plan.json --inputs inputs.json"

        let seeded = try work.request("--output seeded.jpg \(line) --seed 3")
        #expect(seeded.seed == 3)
        let first = try seeded.run()
        #expect(try CollageManifest.read(from: #require(first.manifest)).seed == 3)

        let again = try work.request("--output again.jpg --manifest seeded.jpg.manifest.json")
        #expect(again.seed == 3)
        _ = try again.run()
        #expect(try Data(contentsOf: work.file("again.jpg")) == Data(contentsOf: first.output))

        // Another seed scatters the smaller prints differently.
        _ = try work.request("--output other.jpg \(line) --seed 4").run()
        #expect(try Data(contentsOf: work.file("other.jpg")) != Data(contentsOf: first.output))

        // Without --seed the default seed is used, and recorded.
        let unseeded = try work.request("--output plain.jpg \(line)")
        #expect(unseeded.seed == Collage.defaultSeed)
        #expect(try CollageManifest.read(from: #require(unseeded.run().manifest)).seed == Collage.defaultSeed)
    }

    @Test func aDraftFromTheThumbnailsListIsASmallJPEGWithNoManifest() throws {
        let work = try Work()
        // `photos thumbnails` output: previews, and an error entry for one that could not be made.
        try work.write("previews.json", #"[{"id":"A","path":"a.jpg"},{"id":"B","error":"timed_out","message":"..."}]"#)
        try work.write("plan.json", #"{"title": "T", "canvas": "portrait", "printSize": "12x8", "order": ["A", "B"], "featured": ["A"], "titleCorner": "top-left"}"#)
        let result = try work.request("--output draft.jpg --plan plan.json --inputs previews.json --draft").run()
        // 1024 on the long edge, keeping the 8x12 portrait canvas's 2:3 shape.
        #expect(result.width == 683 && result.height == 1024)
        let source = try #require(CGImageSourceCreateWithURL(result.output as CFURL, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(image.width == 683 && image.height == 1024)
        #expect(result.manifest == nil)
        #expect(!FileManager.default.fileExists(atPath: work.file("draft.jpg.manifest.json").path))
        #expect(try result.json().contains(#""manifest":null"#))
        #expect(result.used == 1 && result.notExported == ["B"])
    }

    @Test func aDraftPlacesThePhotosWhereTheFullRenderDoes() throws {
        let work = try Work()
        let context = CGContext(data: nil, width: 30, height: 30, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 30, height: 30))
        try JPEG.encode(context.makeImage()!).write(to: work.file("b.jpg"))
        try work.write("inputs.json", #"[{"id":"A","path":"a.jpg"},{"id":"B","path":"b.jpg"}]"#)
        try work.plan(["A", "B"], featured: ["A"])
        let full = try work.request("--output full.jpg --plan plan.json --inputs inputs.json").run()
        let draft = try work.request("--output draft.jpg --plan plan.json --inputs inputs.json --draft").run()
        #expect(full.width == 1800 && draft.width == 1024)

        // Classifies each pixel of a 16x12 lattice, at the same fractions of the width and height.
        func lattice(_ url: URL) throws -> [String] {
            let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
            let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
            var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
            bytes.withUnsafeMutableBytes { raw in
                CGContext(data: raw.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                          bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
                    .draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            }
            var colors: [String] = []
            for row in 0..<12 {
                for column in 0..<16 {
                    let x = (2 * column + 1) * image.width / 32, y = (2 * row + 1) * image.height / 24
                    let i = (y * image.width + x) * 4
                    let (r, g, b) = (bytes[i], bytes[i + 1], bytes[i + 2])
                    colors.append(r > 200 && g < 60 && b < 60 ? "red" : b > 200 && r < 60 && g < 60 ? "blue" : "other")
                }
            }
            return colors
        }
        let drafted = try lattice(draft.output)
        #expect(drafted.contains("red") && drafted.contains("blue") && drafted.contains("other"))
        #expect(drafted == (try lattice(full.output)))
    }

    /// Nine photos, each as a preview about 512 px on its long edge and as a larger original whose
    /// shape rounds slightly differently and whose colour differs a little; previews.json and
    /// exported.json list them, and plan.json features P1 and P2.
    private func previewsAndOriginals(_ work: Work) throws -> [String] {
        let ids = (1...9).map { "P\($0)" }
        let previews: [(Int, Int)] = [(512, 341), (384, 512), (512, 512), (512, 287), (341, 512),
                                      (512, 384), (288, 512), (512, 341), (512, 409)]
        let originals: [(Int, Int)] = [(3000, 2000), (2250, 3000), (2000, 2000), (4032, 2268), (2000, 3000),
                                       (4032, 3024), (1688, 3000), (3000, 2000), (2500, 2000)]
        for (index, id) in ids.enumerated() {
            let shade = CGFloat(index) / 10
            try work.jpeg("\(id)-preview.jpg", width: previews[index].0, height: previews[index].1,
                          red: shade, green: 0.4, blue: 0.6)
            try work.jpeg("\(id).jpg", width: originals[index].0, height: originals[index].1,
                          red: shade + 0.03, green: 0.42, blue: 0.58)
        }
        func list(_ suffix: String) -> String {
            "[" + ids.map { #"{"id":"\#($0)","path":"\#($0)\#(suffix).jpg"}"# }.joined(separator: ",") + "]"
        }
        try work.write("previews.json", list("-preview"))
        try work.write("exported.json", list(""))
        try work.plan(ids, featured: ["P1", "P2"])
        return ids
    }

    /// Finds a face whose place depends on the image's exact size, as Vision's answers can.
    private let sizeSensitiveSubjects: SubjectDetector = { image in
        let x = CGFloat(image.width % 5) * 0.1
        return SubjectBoxes(faces: [CGRect(x: x, y: 0.3, width: 0.2, height: 0.2)],
                            subject: CGRect(x: x, y: 0.3, width: 0.2, height: 0.2))
    }

    @Test func theFinalFromADraftsLayoutFilePlacesEveryPhotoExactlyAsTheDraftDid() throws {
        let work = try Work()
        let ids = try previewsAndOriginals(work)
        var draftRequest = try work.request("--output draft2.jpg --plan plan.json --inputs previews.json --draft --seed 2")
        draftRequest.detectSubjects = sizeSensitiveSubjects
        let draft = try draftRequest.run()
        #expect(draft.layout == work.file("draft2.jpg.layout.json").standardizedFileURL)
        #expect(try draft.json().contains(#""layout":"\#(work.file("draft2.jpg.layout.json").standardizedFileURL.path)""#))
        let drafted = try LayoutFile.read(from: #require(draft.layout))
        #expect(drafted.seed == 2 && drafted.plan.order == ids && drafted.plan.featured == ["P1", "P2"])
        #expect(drafted.layout.photos.map(\.id) == ids)
        // Enough photos for real scatter: tilted, bordered prints.
        #expect(drafted.layout.photos.filter { $0.rotation != 0 && $0.border > 0 }.count >= 5)

        var finalRequest = try work.request("--output collage.jpg --layout-from draft2.jpg.layout.json --inputs exported.json")
        finalRequest.detectSubjects = { _ in
            Issue.record("the final ran subject detection")
            return .none
        }
        let final = try finalRequest.run()
        #expect(final.failure == nil && final.width == 1800 && final.layout == nil)
        let manifest = try CollageManifest.read(from: #require(final.manifest))
        #expect(manifest.layout == drafted.layout)
        #expect(manifest.plan == drafted.plan && manifest.seed == 2)
        #expect(manifest.photos.map(\.file) == ids.map { work.file("\($0).jpg").standardizedFileURL.path })

        // Laying the originals out afresh with the same plan and seed would not match the draft.
        var fresh = try work.request("--output fresh.jpg --plan plan.json --inputs exported.json --seed 2")
        fresh.detectSubjects = sizeSensitiveSubjects
        let freshManifest = try CollageManifest.read(from: #require(fresh.run().manifest))
        #expect(freshManifest.layout != drafted.layout)
    }

    @Test func aLayoutFileWhosePhotosDoNotMatchTheInputsIsAUsageError() throws {
        let work = try Work()
        _ = try previewsAndOriginals(work)
        _ = try work.request("--output draft1.jpg --plan plan.json --inputs previews.json --draft").run()
        try work.write("fewer.json", #"[{"id":"P1","path":"P1.jpg"},{"id":"P2","path":"P2.jpg"},{"id":"X","path":"a.jpg"}]"#)
        let line = "--output collage.jpg --layout-from draft1.jpg.layout.json --inputs fewer.json"
        #expect(message { _ = try work.parse(line) }
            == "The --inputs photos do not match the layout file draft1.jpg.layout.json. Missing: P3, P4, P5, P6, "
            + "P7, P8, P9. Not in the layout: X. Render the drafts again from the photos you have.")
        #expect(throws: UsageError.self) { _ = try work.parse(line) }
    }

    @Test(arguments: [
        ("--output c.jpg --layout-from draft1.jpg.layout.json --inputs exported.json --plan plan.json",
         "--layout-from records the plan and seed; give only --output, --inputs and optionally --print-size with it."),
        ("--output c.jpg --layout-from draft1.jpg.layout.json --inputs exported.json --seed 2",
         "--layout-from records the plan and seed; give only --output, --inputs and optionally --print-size with it."),
        ("--output c.jpg --layout-from draft1.jpg.layout.json", "Give the --inputs list of files for the layout's photos."),
        ("--output c.jpg --layout-from plan.json --inputs exported.json",
         "plan.json is not a layout file written by compose-collage --draft."),
    ])
    func invalidLayoutFromLinesAreUsageErrors(line: String, expected: String) throws {
        let work = try Work()
        _ = try previewsAndOriginals(work)
        _ = try work.request("--output draft1.jpg --plan plan.json --inputs previews.json --draft").run()
        #expect(message { _ = try work.parse(line) } == expected)
        #expect(throws: UsageError.self) { _ = try work.parse(line) }
    }

    @Test func aPDFFromTheManifestReusesTheRecordedPlacementsWithoutDetection() throws {
        let work = try Work()
        _ = try previewsAndOriginals(work)
        var jpegRequest = try work.request("--output collage.jpg --plan plan.json --inputs exported.json --seed 3")
        jpegRequest.detectSubjects = sizeSensitiveSubjects
        let jpeg = try CollageManifest.read(from: #require(jpegRequest.run().manifest))
        #expect(jpeg.layout.photos.count == 9)

        var pdfRequest = try work.request("--output collage.pdf --manifest collage.jpg.manifest.json")
        pdfRequest.detectSubjects = { _ in
            Issue.record("the re-render ran subject detection")
            return .none
        }
        let pdf = try CollageManifest.read(from: #require(pdfRequest.run().manifest))
        #expect(pdf.layout == jpeg.layout && pdf.format == .pdf)
    }

    @Test func aMalformedInputsListIsAUsageError() throws {
        let work = try Work()
        try work.write("inputs.json", #"{"id":"A"}"#)
        try work.plan(["A"], featured: ["A"])
        let line = "--output c.jpg --plan plan.json --inputs inputs.json"
        #expect(message { _ = try work.parse(line) } == "Invalid --inputs file inputs.json: "
            + (CollageError.notAnInputList.errorDescription ?? ""))
        #expect(throws: UsageError.self) { _ = try work.parse(line) }
    }

    @Test func aStaleManifestIsAUsageError() throws {
        let work = try Work()
        let stale = try work.write("old.json", #"{"version": 1, "photos": [{"file": "a.jpg"}], "format": "jpeg"}"#)
        let line = "--output c.pdf --manifest old.json"
        #expect(message { _ = try work.parse(line) } == "\(stale.standardizedFileURL.path) is not a collage manifest. "
            + "Make the collage again from its plan; manifests from older versions of compose-collage cannot be re-rendered.")
        #expect(throws: UsageError.self) { _ = try work.parse(line) }
    }

    @Test func aFeaturedPhotoThatIsMissingOrUnreadableIsReportedAndTheManifestRecordsWhatWasFeatured() throws {
        let work = try Work()
        let ids = ["A", "B", "C", "D", "E", "F"]
        // B failed to export and C cannot be read; both were to be featured with D.
        try work.write("inputs.json", #"[{"id":"A","path":"a.jpg"},{"id":"B","error":"timed_out","message":"..."},"#
                       + #"{"id":"C","path":"broken.jpg"},{"id":"D","path":"a.jpg"},{"id":"E","path":"a.jpg"},{"id":"F","path":"a.jpg"}]"#)
        try work.plan(ids, featured: ["B", "C", "D"])
        let result = try work.request("--output collage.jpg --plan plan.json --inputs inputs.json").run()
        #expect(result.featuredMissing == ["B", "C"])
        #expect(try result.json().contains(#""featuredMissing":["B","C"]"#))
        #expect(result.failure?.exitCode == 4)
        #expect(try CollageManifest.read(from: #require(result.manifest)).plan.featured == ["D"])
    }

    @Test func whenNoFeaturedPhotoIsLeftTheManifestRecordsTheOneDrawnLarge() throws {
        let work = try Work()
        try work.write("inputs.json", #"[{"id":"A","path":"a.jpg"},{"id":"C","path":"a.jpg"},"#
                       + #"{"id":"D","path":"a.jpg"},{"id":"E","path":"a.jpg"},{"id":"F","path":"a.jpg"}]"#)
        try work.plan(["A", "B", "C", "D", "E", "F"], featured: ["B"])
        let result = try work.request("--output collage.jpg --plan plan.json --inputs inputs.json").run()
        #expect(result.featuredMissing == ["B"] && result.notExported == ["B"])
        #expect(try CollageManifest.read(from: #require(result.manifest)).plan.featured == ["A"])
    }

    @Test func aCollageWithAllItsPhotosReportsNoFeaturedMissing() throws {
        let work = try Work()
        try work.write("inputs.json", exportList)
        try work.plan(["A"], featured: ["A"])
        let result = try work.request("--output collage.jpg --plan plan.json --inputs inputs.json").run()
        #expect(result.featuredMissing.isEmpty)
        #expect(try result.json().contains(#""featuredMissing":[]"#))
    }

    @Test func manyRunsFromAsyncCodeWithVisionAllFinish() async throws {
        let work = try Work()
        try work.write("inputs.json", exportList)
        try work.plan(["A"], featured: ["A"])
        // More concurrent runs than the concurrency pool has threads, each with real Vision: had a run
        // blocked a pool thread, the pool would starve and the test would hang.
        let count = ProcessInfo.processInfo.activeProcessorCount * 2
        let used = try await withThrowingTaskGroup(of: Int.self) { group in
            for index in 0..<count {
                guard case .compose(let request) = try work.parse(
                    "--output async\(index).jpg --plan plan.json --inputs inputs.json") else { return [Int]() }
                group.addTask { try await request.run().used }
            }
            return try await group.reduce(into: []) { $0.append($1) }
        }
        #expect(used == Array(repeating: 1, count: count))
    }
}
