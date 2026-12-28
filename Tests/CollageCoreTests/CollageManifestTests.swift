import CollageCore
import Foundation
import Testing

@Suite struct CollageManifestTests {
    @Test func writingAndReadingBackReproducesTheLayout() throws {
        let settings = CollageSettings(layout: .hero, canvas: .portrait, printSize: .size18x12, background: .charcoal)
        let photos = [
            CollagePhoto(file: "/tmp/exports/IMG_0001.HEIC", photoID: "9F2C1E4A-0000-4000-8000-000000000001/L0/001"),
            CollagePhoto(file: "/tmp/exports/IMG_0002.jpg"),
            CollagePhoto(file: "/tmp/exports/IMG_0003.jpg", photoID: "9F2C1E4A-0000-4000-8000-000000000003/L0/001"),
        ]
        let manifest = CollageManifest(photos: photos, settings: settings)
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("manifest-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }

        try manifest.write(to: file)
        let read = try CollageManifest.read(from: file)

        #expect(read == manifest)
        #expect(read.photos.map(\.file) == photos.map(\.file))
        #expect(read.photos.map(\.photoID) == photos.map(\.photoID))
        #expect(Collage.tiles(count: read.photos.count, settings: read.settings)
            == Collage.tiles(count: photos.count, settings: settings))
    }

    @Test func anUnwritableManifestSaysHowToFixIt() {
        let settings = CollageSettings(layout: .grid, canvas: .square, printSize: .size6x4, background: .white)
        let file = URL(fileURLWithPath: "/nonexistent-\(UUID().uuidString)/collage.jpg.manifest.json")
        #expect(message { try CollageManifest(photos: [], settings: settings).write(to: file) }
            == "Could not write \(file.path). Check that its folder exists and is writable.")
    }

    @Test func unreadableManifestHasAnActionableMessage() throws {
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("manifest-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        try Data("{\"photos\": 3}".utf8).write(to: file)
        #expect(message { _ = try CollageManifest.read(from: file) }
            == "\(file.path) is not a collage manifest.")
    }
}
