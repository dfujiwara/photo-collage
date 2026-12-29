import CollageCore
import CoreGraphics
import Foundation
import Testing

/// A small JPEG in the temporary folder, for a render whose layout a manifest records.
private func fixture() throws -> String {
    let context = CGContext(data: nil, width: 30, height: 20, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("manifest-photo-\(UUID().uuidString).jpg")
    try JPEG.encode(context.makeImage()!).write(to: file)
    return file.path
}

@Suite struct CollageManifestTests {
    @Test func writingAndReadingBackReproducesThePlan() throws {
        let plan = LayoutPlan(title: "Paint, Pumpkins & Christmas", subtitle: "2026", canvas: .portrait,
                              printSize: .size18x12,
                              order: ["9F2C1E4A-0000-4000-8000-000000000001/L0/001", "MISSING",
                                      "9F2C1E4A-0000-4000-8000-000000000003/L0/001"],
                              featured: ["9F2C1E4A-0000-4000-8000-000000000003/L0/001"], titleCorner: .bottomRight)
        let photos = [
            CollagePhoto(file: "/tmp/exports/IMG_0001.HEIC", photoID: "9F2C1E4A-0000-4000-8000-000000000001/L0/001"),
            CollagePhoto(file: "/tmp/exports/IMG_0003.jpg", photoID: "9F2C1E4A-0000-4000-8000-000000000003/L0/001"),
        ]
        let render = try Collage.render([CollagePhoto(file: try fixture(), photoID: "A")],
                                        plan: LayoutPlan(title: "T", order: ["A"], featured: ["A"], titleCorner: .topLeft),
                                        detectSubjects: noSubjects)
        var layout = render.layout
        layout.photos[0].id = photos[0].photoID!
        layout.photos.append(layout.photos[0])
        layout.photos[1].id = photos[1].photoID!
        let manifest = CollageManifest(photos: photos, plan: plan, seed: 17, layout: layout, format: .pdf)
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("manifest-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }

        try manifest.write(to: file)
        let read = try CollageManifest.read(from: file)

        #expect(read == manifest)
        #expect(read.photos.map(\.file) == photos.map(\.file))
        #expect(read.photos.map(\.photoID) == photos.map(\.photoID))
        #expect(read.version == 2 && read.plan == plan && read.seed == 17 && read.format == .pdf)
        let json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        let recorded = try #require(json["plan"] as? [String: Any])
        #expect(recorded["titleCorner"] as? String == "bottom-right")
        #expect(recorded["title"] as? String == "Paint, Pumpkins & Christmas")
        #expect(json["seed"] as? Int == 17)
        #expect(read.layout == layout)
    }

    @Test func anUnwritableManifestSaysHowToFixIt() throws {
        let plan = LayoutPlan(title: "T", order: ["A"], featured: ["A"], titleCorner: .topLeft)
        let file = URL(fileURLWithPath: "/nonexistent-\(UUID().uuidString)/collage.jpg.manifest.json")
        let layout = try Collage.render([CollagePhoto(file: try fixture(), photoID: "A")], plan: plan,
                                        detectSubjects: noSubjects).layout
        #expect(message { try CollageManifest(photos: [], plan: plan, layout: layout).write(to: file) }
            == "Could not write \(file.path). Check that its folder exists and is writable.")
    }

    @Test(arguments: [
        #"{"photos": 3}"#,
        // A version-1 manifest, from before layout plans, is not read any more.
        // Nor is one from before placements were recorded.
        #"{"version": 2, "photos": [{"file": "/tmp/a.jpg", "photoID": "A"}], "format": "jpeg", "seed": 1, "plan": {"title": "T", "subtitle": "", "canvas": "landscape", "printSize": "12x8", "order": ["A"], "featured": ["A"], "titleCorner": "top-left"}}"#,
        #"{"version": 1, "photos": [{"file": "/tmp/a.jpg"}], "format": "jpeg", "settings": {"layout": "grid", "canvas": "square", "printSize": "6x4", "background": "white"}}"#,
    ])
    func unreadableManifestHasAnActionableMessage(json: String) throws {
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("manifest-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        try Data(json.utf8).write(to: file)
        #expect(message { _ = try CollageManifest.read(from: file) }
            == "\(file.path) is not a collage manifest.")
    }
}
