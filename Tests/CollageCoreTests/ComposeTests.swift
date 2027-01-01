import CollageCore
import CoreGraphics
import Foundation
import ImageIO
import Testing

/// A temporary working folder holding a readable JPEG `a.jpg` and an unreadable `broken.jpg`.
private final class Work: TemporaryFolder {
    init() throws {
        try super.init("compose")
        try jpeg("a.jpg", width: 40, height: 20, red: 1)
        try write("broken.jpg", "not an image")
    }

    /// A plan for the given IDs, featuring `featured`, in the top-left corner.
    @discardableResult
    func plan(_ order: [String], featured: [String], name: String = "plan.json") throws -> URL {
        let quoted = { (ids: [String]) in ids.map { "\"\($0)\"" }.joined(separator: ",") }
        return try write(
            name,
            """
            {"title": "Spring", "subtitle": "April 2026", "canvas": "landscape", "printSize": "6x4",
             "order": [\(quoted(order))], "featured": [\(quoted(featured))], "titleCorner": "top-left"}
            """)
    }

    func parse(_ line: String) throws -> ComposeInvocation {
        try ComposeInvocation(line.split(separator: " ").map(String.init), workingDirectory: folder)
    }

    /// A final collage made the one way compose-collage draws one: a draft of plan.json from the
    /// `previews` list at `seed`, then the final at `output` from the draft's layout file with the
    /// `exported` list (the previews list unless given).
    func final(
        _ output: String, previews: String = "inputs.json", exported: String? = nil, seed: Int? = nil,
        detectSubjects: @escaping SubjectDetector = noSubjects
    ) throws -> ComposeResult {
        let draft = "draft-\(UUID().uuidString).jpg"
        var request = try request(
            "--output \(draft) --plan plan.json --inputs \(previews) --draft"
                + (seed.map { " --seed \($0)" } ?? ""))
        request.detectSubjects = detectSubjects
        _ = try request.run()
        return try self.request(
            "--output \(output) --layout-from \(draft).layout.json --inputs \(exported ?? previews)"
        ).run()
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
        try work.write(
            "previews.json", #"[{"id":"A","path":"a.jpg"},{"id":"X","path":"x.jpg"},{"id":"C","path":"c.jpg"}]"#)
        try work.plan(["C", "A"], featured: ["A"])
        let request = try work.request("--output out/collage.jpg --plan plan.json --inputs previews.json --draft")
        #expect(request.output == work.file("out/collage.jpg").standardizedFileURL)
        #expect(request.format == .jpeg)
        #expect(
            request.plan
                == LayoutPlan(
                    title: "Spring", subtitle: "April 2026", canvas: .landscape,
                    printSize: .size6x4, order: ["C", "A"], featured: ["A"],
                    titleCorner: .topLeft))
        // Paths inside the list are relative to the working folder, like the command line's.
        #expect(
            request.photos == [
                CollagePhoto(file: work.file("c.jpg").standardizedFileURL.path, photoID: "C"),
                CollagePhoto(file: work.file("a.jpg").standardizedFileURL.path, photoID: "A"),
            ])
        #expect(request.notExported.isEmpty)
    }

    @Test func canvasAndPrintSizeOptionsOverrideThePlan() throws {
        let work = try Work()
        try work.write("inputs.json", exportList)
        try work.plan(["A"], featured: ["A"])
        let request = try work.request(
            "--output c.jpg --plan plan.json --inputs inputs.json --draft --canvas square --print-size 18x12")
        #expect(request.settings == CollageSettings(canvas: .square, printSize: .size18x12))
    }

    @Test func aPlanMayLeaveOutItsSubtitleCanvasAndPrintSize() throws {
        let work = try Work()
        try work.write("inputs.json", exportList)
        try work.write(
            "plan.json", #"{"title": "T", "order": ["A"], "featured": ["A"], "titleCorner": "bottom-right"}"#)
        let plan = try work.request("--output c.jpg --plan plan.json --inputs inputs.json --draft").plan
        #expect(plan == LayoutPlan(title: "T", order: ["A"], featured: ["A"], titleCorner: .bottomRight))
        #expect(plan.settings == CollageSettings(canvas: .landscape, printSize: .size12x8))
    }

    @Test(arguments: [
        (
            #"{"title":"T","order":["A"],"featured":["A"],"titleCorner":"middle"}"#,
            "titleCorner must be one of: top-left, top-right, bottom-left, bottom-right."
        ),
        (
            #"{"title":"T","order":["A"],"featured":["B"],"titleCorner":"top-left"}"#,
            "Featured photo B is not in the plan's order."
        ),
        (
            #"{"title":"T","order":["A","B","C","D"],"featured":["A","B","C","D"],"titleCorner":"top-left"}"#,
            "The plan must feature 1 to 3 photos; it features 4."
        ),
        (
            #"{"title":"T","order":["A"],"featured":[],"titleCorner":"top-left"}"#,
            "The plan must feature 1 to 3 photos; it features 0."
        ),
        (
            #"{"title":"T","order":[],"featured":["A"],"titleCorner":"top-left"}"#,
            "The plan's order must list at least one photo ID."
        ),
        (
            "{\"title\":\"T\",\"order\":[\((1...21).map { "\"P\($0)\"" }.joined(separator: ","))],\"featured\":[\"P1\"],\"titleCorner\":\"top-left\"}",
            "The plan's order lists 21 photos; a collage holds at most 20."
        ),
        (
            #"{"title":"T","order":["A","A"],"featured":["A"],"titleCorner":"top-left"}"#,
            "The plan's order lists A more than once."
        ),
        (
            #"{"title":"T","order":["A"],"featured":["A"],"titleCorner":"top-left","canvas":"round"}"#,
            "canvas must be one of: landscape, portrait, square."
        ),
        (#"{"order":["A"],"featured":["A"],"titleCorner":"top-left"}"#, "The plan needs a title."),
        (
            "[]",
            "The plan must be a JSON object: {title, subtitle, canvas, printSize, order, featured, titleCorner}, "
                + "with order and featured as arrays of Photos IDs."
        ),
    ])
    func invalidPlansAreUsageErrors(plan: String, expected: String) throws {
        let work = try Work()
        try work.write("inputs.json", exportList)
        try work.write("plan.json", plan)
        let line = "--output c.jpg --plan plan.json --inputs inputs.json --draft"
        #expect(message { _ = try work.parse(line) } == "Invalid --plan file plan.json: \(expected)")
        #expect(throws: UsageError.self) { _ = try work.parse(line) }
    }

    @Test(arguments: [
        (
            "--output collage.jpg --frame wide",
            "Unknown option --frame for compose-collage. Run compose-collage --help for usage."
        ),
        ("--output --plan p.json", "Give a value after --output."),
        ("--output collage.jpg --plan", "Give a value after --plan."),
        ("--output collage.jpg --plan a --plan b", "Give --plan only once."),
        ("--plan plan.json", "Give an --output path ending in .jpg or .pdf."),
        ("--output collage.png", "The --output path must end in .jpg, .jpeg, or .pdf."),
        (
            "--output collage.jpg a.jpg",
            "compose-collage takes its photos from --plan and --inputs, not as arguments: a.jpg."
        ),
        (
            "--output collage.jpg --plan plan.json --inputs inputs.json",
            "A final collage is drawn from a draft: render a --draft from the --plan, then the final from the "
                + "draft's layout file with --layout-from."
        ),
        (
            "--output collage.jpg --inputs inputs.json --draft",
            "Give a --plan file and the --inputs list of files for its photos."
        ),
        (
            "--output collage.jpg --plan plan.json --draft",
            "Give a --plan file and the --inputs list of files for its photos."
        ),
        (
            "--output collage.jpg --plan missing.json --inputs inputs.json --draft",
            "Could not read the --plan file missing.json."
        ),
        (
            "--output collage.jpg --plan plan.json --inputs missing.json --draft",
            "Could not read the --inputs file missing.json."
        ),
        (
            "--output collage.jpg --plan plan.json --inputs inputs.json --draft --canvas round",
            "--canvas must be one of: landscape, portrait, square."
        ),
        (
            "--output collage.pdf --manifest m.json --plan plan.json",
            "--manifest already records the photos and plan; give only --output with it."
        ),
        (
            "--output collage.jpg --plan plan.json --inputs inputs.json --draft --seed two",
            "--seed must be a whole number, such as 1."
        ),
        (
            "--output collage.pdf --manifest m.json --seed 2",
            "--manifest already records the photos and plan; give only --output with it."
        ),
        (
            "--output draft.jpg --manifest m.json --draft",
            "--draft renders from a --plan and --inputs; it cannot re-render a --manifest."
        ),
        (
            "--output draft.pdf --plan plan.json --inputs inputs.json --draft",
            "A --draft is a JPEG; give an --output path ending in .jpg or .jpeg."
        ),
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
        guard case .help = try work.parse("--help") else {
            Issue.record("expected help")
            return
        }
        guard case .version = try work.parse("--version") else {
            Issue.record("expected version")
            return
        }
        #expect(ComposeInvocation.versionText == "compose-collage \(PhotoCollage.version)")
        #expect(PhotosInvocation.versionText == "photos \(PhotoCollage.version)")
        #expect(ComposeInvocation.usage.contains("--plan <plan.json>"))
        #expect(ComposeInvocation.usage.contains("--layout-from <file>"))
        let options = ComposeInvocation.usage.replacingOccurrences(of: "--layout-from", with: "")
        #expect(!options.contains("--layout") && !options.contains("--background"))
    }

    @Test func theManifestRecordsThePlanAndAPDFReRendersTheSameArrangement() throws {
        let work = try Work()
        // B's preview could be read; its original cannot.
        try work.write("inputs.json", #"[{"id":"A","path":"a.jpg"},{"id":"B","path":"a.jpg"}]"#)
        try work.write("exported.json", #"[{"id":"A","path":"a.jpg"},{"id":"B","path":"broken.jpg"}]"#)
        try work.plan(["B", "A"], featured: ["A"])
        let jpeg = try work.final("collage.jpg", exported: "exported.json")
        #expect(jpeg.manifest == work.file("collage.jpg.manifest.json").standardizedFileURL)

        let recorded = try CollageManifest.read(from: try #require(jpeg.manifest))
        #expect(recorded.version == 2)
        #expect(recorded.format == .jpeg)
        #expect(recorded.photos == [CollagePhoto(file: work.file("a.jpg").standardizedFileURL.path, photoID: "A")])
        #expect(
            recorded.plan.title == "Spring" && recorded.plan.featured == ["A"] && recorded.plan.order == ["B", "A"])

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
        let result = try work.final("collage.jpg")
        #expect(result.failure == nil)
        #expect(result.used == 1)
        #expect(result.width == 1800 && result.height == 1200)
    }

    @Test func skippedPhotosExitWithFourAfterWritingTheCollage() throws {
        let work = try Work()
        let ids = ["A", "B", "C", "D", "E", "F"]
        func list(broken: String?) -> String {
            "[" + ids.map { #"{"id":"\#($0)","path":"\#($0 == broken ? "broken" : "a").jpg"}"# }.joined(separator: ",")
                + "]"
        }
        // B's preview could be read, so the draft placed it as a small print; its original cannot.
        try work.write("inputs.json", list(broken: nil))
        try work.write("exported.json", list(broken: "B"))
        try work.plan(ids, featured: ["A"])
        let result = try work.final("collage.jpg", exported: "exported.json")
        #expect(FileManager.default.fileExists(atPath: result.output.path))
        #expect(result.skipped == [work.file("broken.jpg").standardizedFileURL.path])
        #expect(
            result.failure
                == PhotosFailure(
                    "1 of 6 photos were left out of the collage; see skipped and notExported in the JSON output.",
                    exitCode: 4))
    }

    @Test func planPhotosWithNoFileInTheInputsAreNotExportedAndExitWithFour() throws {
        let work = try Work()
        try work.write("inputs.json", exportList)
        // B failed to export; C is not in the list at all.
        try work.plan(["A", "B", "C"], featured: ["B"])
        let request = try work.request("--output draft.jpg --plan plan.json --inputs inputs.json --draft")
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
        #expect(try work.request("--output d.jpg --plan plan.json --inputs inputs.json --draft --seed 3").seed == 3)
        let first = try work.final("seeded.jpg", seed: 3)
        #expect(try CollageManifest.read(from: #require(first.manifest)).seed == 3)

        let again = try work.request("--output again.jpg --manifest seeded.jpg.manifest.json")
        #expect(again.seed == 3)
        _ = try again.run()
        #expect(try Data(contentsOf: work.file("again.jpg")) == Data(contentsOf: first.output))

        // Another seed scatters the smaller prints differently.
        let other = try work.final("other.jpg", seed: 4)
        #expect(try Data(contentsOf: other.output) != Data(contentsOf: first.output))

        // Without --seed the default seed is used, and recorded.
        let unseeded = try work.final("plain.jpg")
        #expect(try CollageManifest.read(from: #require(unseeded.manifest)).seed == Collage.defaultSeed)
    }

    @Test func aDraftFromTheThumbnailsListIsASmallJPEGWithNoManifest() throws {
        let work = try Work()
        // `photos thumbnails` output: previews, and an error entry for one that could not be made.
        try work.write("previews.json", #"[{"id":"A","path":"a.jpg"},{"id":"B","error":"timed_out","message":"..."}]"#)
        try work.write(
            "plan.json",
            #"{"title": "T", "canvas": "portrait", "printSize": "12x8", "order": ["A", "B"], "featured": ["A"], "titleCorner": "top-left"}"#
        )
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
        let context = CGContext(
            data: nil, width: 30, height: 30, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 30, height: 30))
        try JPEG.encode(context.makeImage()!).write(to: work.file("b.jpg"))
        try work.write("inputs.json", #"[{"id":"A","path":"a.jpg"},{"id":"B","path":"b.jpg"}]"#)
        try work.plan(["A", "B"], featured: ["A"])
        let draft = try work.request("--output draft.jpg --plan plan.json --inputs inputs.json --draft").run()
        let full = try work.request("--output full.jpg --layout-from draft.jpg.layout.json --inputs inputs.json").run()
        #expect(full.width == 1800 && draft.width == 1024)

        // Classifies each pixel of a 16x12 lattice, at the same fractions of the width and height.
        func lattice(_ url: URL) throws -> [String] {
            let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
            let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
            var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
            bytes.withUnsafeMutableBytes { raw in
                CGContext(
                    data: raw.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                    bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
                    .draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            }
            var colors: [String] = []
            for row in 0..<12 {
                for column in 0..<16 {
                    let x = (2 * column + 1) * image.width / 32
                    let y = (2 * row + 1) * image.height / 24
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
        let previews: [(Int, Int)] = [
            (512, 341), (384, 512), (512, 512), (512, 287), (341, 512),
            (512, 384), (288, 512), (512, 341), (512, 409),
        ]
        let originals: [(Int, Int)] = [
            (3000, 2000), (2250, 3000), (2000, 2000), (4032, 2268), (2000, 3000),
            (4032, 3024), (1688, 3000), (3000, 2000), (2500, 2000),
        ]
        for (index, id) in ids.enumerated() {
            let shade = CGFloat(index) / 10
            try work.jpeg(
                "\(id)-preview.jpg", width: previews[index].0, height: previews[index].1,
                red: shade, green: 0.4, blue: 0.6)
            try work.jpeg(
                "\(id).jpg", width: originals[index].0, height: originals[index].1,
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
        return SubjectBoxes(
            faces: [CGRect(x: x, y: 0.3, width: 0.2, height: 0.2)],
            subject: CGRect(x: x, y: 0.3, width: 0.2, height: 0.2))
    }

    @Test func theFinalFromADraftsLayoutFilePlacesEveryPhotoExactlyAsTheDraftDid() throws {
        let work = try Work()
        let ids = try previewsAndOriginals(work)
        var draftRequest = try work.request(
            "--output draft2.jpg --plan plan.json --inputs previews.json --draft --seed 2")
        draftRequest.detectSubjects = sizeSensitiveSubjects
        let draft = try draftRequest.run()
        #expect(draft.layout == work.file("draft2.jpg.layout.json").standardizedFileURL)
        #expect(
            try draft.json().contains(#""layout":"\#(work.file("draft2.jpg.layout.json").standardizedFileURL.path)""#))
        let drafted = try LayoutFile.read(from: #require(draft.layout))
        #expect(drafted.seed == 2 && drafted.plan.order == ids && drafted.plan.featured == ["P1", "P2"])
        #expect(drafted.layout.photos.map(\.id) == ids)
        // Enough photos for real scatter: tilted, bordered prints.
        #expect(drafted.layout.photos.filter { $0.rotation != 0 && $0.border > 0 }.count >= 5)

        var finalRequest = try work.request(
            "--output collage.jpg --layout-from draft2.jpg.layout.json --inputs exported.json")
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
        let originals = ids.map { CollagePhoto(file: work.file("\($0).jpg").path, photoID: $0) }
        let fresh = try Collage.render(originals, plan: drafted.plan, seed: 2, detectSubjects: sizeSensitiveSubjects)
        #expect(fresh.manifest.layout != drafted.layout)
    }

    @Test func aLayoutFileWhosePhotosDoNotMatchTheInputsIsAUsageError() throws {
        let work = try Work()
        _ = try previewsAndOriginals(work)
        _ = try work.request("--output draft1.jpg --plan plan.json --inputs previews.json --draft").run()
        try work.write(
            "fewer.json", #"[{"id":"P1","path":"P1.jpg"},{"id":"P2","path":"P2.jpg"},{"id":"X","path":"a.jpg"}]"#)
        let line = "--output collage.jpg --layout-from draft1.jpg.layout.json --inputs fewer.json"
        #expect(
            message { _ = try work.parse(line) }
                == "The --inputs photos do not match the layout file draft1.jpg.layout.json. Missing: P3, P4, P5, P6, "
                + "P7, P8, P9. Not in the layout: X. Render the drafts again from the photos you have.")
        #expect(throws: UsageError.self) { _ = try work.parse(line) }
    }

    @Test(arguments: [
        (
            "--output c.jpg --layout-from draft1.jpg.layout.json --inputs exported.json --plan plan.json",
            "--layout-from records the plan and seed; give only --output, --inputs and optionally --print-size with it."
        ),
        (
            "--output c.jpg --layout-from draft1.jpg.layout.json --inputs exported.json --seed 2",
            "--layout-from records the plan and seed; give only --output, --inputs and optionally --print-size with it."
        ),
        (
            "--output c.jpg --layout-from draft1.jpg.layout.json",
            "Give the --inputs list of files for the layout's photos."
        ),
        (
            "--output c.jpg --layout-from plan.json --inputs exported.json",
            "plan.json is not a layout file written by compose-collage --draft."
        ),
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
        let jpeg = try CollageManifest.read(
            from: #require(
                work.final(
                    "collage.jpg", previews: "previews.json", exported: "exported.json", seed: 3,
                    detectSubjects: sizeSensitiveSubjects
                ).manifest))
        #expect(jpeg.layout.photos.count == 9)

        var pdfRequest = try work.request("--output collage.pdf --manifest collage.jpg.manifest.json")
        pdfRequest.detectSubjects = { _ in
            Issue.record("the re-render ran subject detection")
            return .none
        }
        let pdf = try CollageManifest.read(from: #require(pdfRequest.run().manifest))
        #expect(pdf.layout == jpeg.layout && pdf.format == .pdf)
    }

    @Test(arguments: [#"{"id":"A"}"#, #"[{"id":"A"}]"#, #"[{"file":"a.jpg","photoID":"A"}]"#, "not json"])
    func aMalformedInputsListIsAUsageError(json: String) throws {
        let work = try Work()
        try work.write("inputs.json", json)
        try work.plan(["A"], featured: ["A"])
        let line = "--output c.jpg --plan plan.json --inputs inputs.json --draft"
        #expect(
            message { _ = try work.parse(line) } == "Invalid --inputs file inputs.json: it must be the JSON "
                + "printed by photos export or photos thumbnails, [{id, path} | {id, error, message}].")
        #expect(throws: UsageError.self) { _ = try work.parse(line) }
    }

    @Test func aStaleManifestIsAUsageError() throws {
        let work = try Work()
        let stale = try work.write("old.json", #"{"version": 1, "photos": [{"file": "a.jpg"}], "format": "jpeg"}"#)
        let line = "--output c.pdf --manifest old.json"
        #expect(
            message { _ = try work.parse(line) } == "\(stale.standardizedFileURL.path) is not a collage manifest. "
                + "Make the collage again from its plan; manifests from older versions of compose-collage cannot be re-rendered."
        )
        #expect(throws: UsageError.self) { _ = try work.parse(line) }
    }

    @Test func aFeaturedPhotoThatIsMissingOrUnreadableIsReportedAndTheManifestRecordsWhatWasFeatured() throws {
        let work = try Work()
        let ids = ["A", "B", "C", "D", "E", "F"]
        // B failed to export and C cannot be read; both were to be featured with D.
        try work.write(
            "inputs.json",
            #"[{"id":"A","path":"a.jpg"},{"id":"B","error":"timed_out","message":"..."},"#
                + #"{"id":"C","path":"broken.jpg"},{"id":"D","path":"a.jpg"},{"id":"E","path":"a.jpg"},{"id":"F","path":"a.jpg"}]"#
        )
        try work.plan(ids, featured: ["B", "C", "D"])
        let draft = try work.request("--output draft.jpg --plan plan.json --inputs inputs.json --draft").run()
        #expect(draft.featuredMissing == ["B", "C"])
        #expect(try draft.json().contains(#""featuredMissing":["B","C"]"#))
        #expect(draft.failure?.exitCode == 4)
        // The final is drawn from the photos the draft placed.
        try work.write(
            "exported.json",
            #"[{"id":"A","path":"a.jpg"},{"id":"D","path":"a.jpg"},"#
                + #"{"id":"E","path":"a.jpg"},{"id":"F","path":"a.jpg"}]"#)
        let final = try work.request("--output collage.jpg --layout-from draft.jpg.layout.json --inputs exported.json")
            .run()
        #expect(try CollageManifest.read(from: #require(final.manifest)).plan.featured == ["D"])
    }

    @Test func whenNoFeaturedPhotoIsLeftTheManifestRecordsTheOneDrawnLarge() throws {
        let work = try Work()
        try work.write(
            "inputs.json",
            #"[{"id":"A","path":"a.jpg"},{"id":"C","path":"a.jpg"},"#
                + #"{"id":"D","path":"a.jpg"},{"id":"E","path":"a.jpg"},{"id":"F","path":"a.jpg"}]"#)
        try work.plan(["A", "B", "C", "D", "E", "F"], featured: ["B"])
        let draft = try work.request("--output draft.jpg --plan plan.json --inputs inputs.json --draft").run()
        #expect(draft.featuredMissing == ["B"] && draft.notExported == ["B"])
        let final = try work.request("--output collage.jpg --layout-from draft.jpg.layout.json --inputs inputs.json")
            .run()
        #expect(try CollageManifest.read(from: #require(final.manifest)).plan.featured == ["A"])
    }

    @Test func aCollageWithAllItsPhotosReportsNoFeaturedMissing() throws {
        let work = try Work()
        try work.write("inputs.json", exportList)
        try work.plan(["A"], featured: ["A"])
        let result = try work.final("collage.jpg")
        #expect(result.featuredMissing.isEmpty)
        #expect(try result.json().contains(#""featuredMissing":[]"#))
    }
}
