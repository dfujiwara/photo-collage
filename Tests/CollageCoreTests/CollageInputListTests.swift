import CollageCore
import Foundation
import Testing

@Suite struct CollageInputListTests {
    @Test func photosExportOutputBecomesCollagePhotosWithTheirIDs() throws {
        let export = #"""
            [{"id":"A1/L0/001","path":"/work/selected/IMG_0001.HEIC"},
             {"id":"B2/L0/001","path":"/work/selected/IMG_0002.jpg"}]
            """#
        let list = try CollageInputList(json: Data(export.utf8))
        #expect(list.photos == [
            CollagePhoto(file: "/work/selected/IMG_0001.HEIC", photoID: "A1/L0/001"),
            CollagePhoto(file: "/work/selected/IMG_0002.jpg", photoID: "B2/L0/001"),
        ])
        #expect(list.notExported.isEmpty)
    }

    @Test func photosThatFailedToExportAreListedNotDropped() throws {
        let export = #"""
            [{"id":"A1/L0/001","path":"/work/selected/IMG_0001.HEIC"},
             {"id":"B2/L0/001","error":"unavailable","message":"The photo could not be loaded."}]
            """#
        let list = try CollageInputList(json: Data(export.utf8))
        #expect(list.photos.map(\.photoID) == ["A1/L0/001"])
        #expect(list.notExported == ["B2/L0/001"])
    }

    @Test func filesWithOptionalPhotoIDsAreStillAccepted() throws {
        let list = try CollageInputList(json: Data(#"[{"file":"/a.jpg","photoID":"X"},{"file":"/b.jpg"}]"#.utf8))
        #expect(list.photos == [CollagePhoto(file: "/a.jpg", photoID: "X"), CollagePhoto(file: "/b.jpg")])
    }

    @Test(arguments: [#"{"id":"X"}"#, #"[{"photoID":"X"}]"#, "not json"])
    func otherJSONHasAnActionableMessage(json: String) {
        #expect(message { _ = try CollageInputList(json: Data(json.utf8)) } == CollageError.notAnInputList.errorDescription)
    }
}
