import CollageCore
import Foundation
import Testing

private let utc = TimeZone(identifier: "UTC")!

private func parse(_ line: String) throws -> PhotosInvocation {
    try PhotosInvocation(line.split(separator: " ").map(String.init), timeZone: utc)
}

@Suite struct MetadataTests {
    @Test func metadataTakesOnePhotoID() throws {
        guard case .metadata(let id) = try parse("metadata --id ABC-123/L0/001")
        else { Issue.record("expected a metadata command"); return }
        #expect(id == "ABC-123/L0/001")
    }

    @Test(arguments: [
        ("metadata", "Give a photo ID with --id, as printed by photos search."),
        ("metadata --id", "Give a value after --id."),
        ("metadata --id A --id B", "Give --id only once."),
        ("metadata --ids A,B", "Unknown option --ids for photos metadata. Run photos --help for usage."),
    ])
    func rejectsInvalidArguments(line: String, expected: String) {
        #expect(message { _ = try parse(line) } == expected)
    }

    @Test func jsonIncludesCoordinatesWhenThePhotoHasThem() throws {
        let photo = PhotoMetadata(id: "ABC-123", date: date("2026-08-15T05:03:09Z"), width: 4032, height: 3024,
                                  favorite: true, latitude: 35.6586, longitude: 139.7454)
        let tokyo = TimeZone(identifier: "Asia/Tokyo")!
        #expect(try photo.json(timeZone: tokyo) == """
            {"date":"2026-08-15T14:03:09+09:00","favorite":true,"height":3024,"id":"ABC-123",\
            "latitude":35.6586,"longitude":139.7454,"width":4032}
            """)
    }

    @Test func jsonHasNullCoordinatesWithoutALocation() throws {
        let photo = PhotoMetadata(id: "A/L0/001", date: date("2026-01-02T03:04:05Z"), width: 3024, height: 4032,
                                  favorite: false)
        #expect(try photo.json(timeZone: utc) == """
            {"date":"2026-01-02T03:04:05Z","favorite":false,"height":4032,"id":"A/L0/001",\
            "latitude":null,"longitude":null,"width":3024}
            """)
    }

    @Test func usageDocumentsMetadata() {
        #expect(PhotosInvocation.usage.contains("photos metadata --id ID"))
    }
}
