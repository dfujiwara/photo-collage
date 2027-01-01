import CollageCore
import Foundation
import Testing

private let photoA = LibraryFingerprint.Asset(
    id: "A/L0/001", modified: date("2026-08-15T10:00:00Z"),
    favorite: false, hidden: false)
private let photoB = LibraryFingerprint.Asset(
    id: "B/L0/001", modified: date("2026-08-16T10:00:00Z"),
    favorite: true, hidden: true)
private let trip = LibraryFingerprint.Album(id: "T/L0/040", title: "Trip", assetCount: 2)

@Suite struct LibraryFingerprintTests {
    @Test func summarizesCountsAndTheLatestChange() throws {
        let json = try LibraryFingerprint(assets: [photoA, photoB], albums: [trip]).json()
        #expect(json.hasPrefix(#"{"albums":1,"assets":2,"digest":""#))
        #expect(json.hasSuffix(#"","lastModified":"2026-08-16T10:00:00Z"}"#))
    }

    @Test func ignoresTheOrderPhotosReturnsItemsIn() throws {
        #expect(
            try LibraryFingerprint(assets: [photoA, photoB], albums: [trip]).json()
                == LibraryFingerprint(assets: [photoB, photoA], albums: [trip]).json())
    }

    @Test(arguments: [
        LibraryFingerprint(
            assets: [
                photoA,
                LibraryFingerprint.Asset(
                    id: "B/L0/001", modified: date("2026-08-16T10:00:01Z"),
                    favorite: true, hidden: true),
            ], albums: [trip]),
        LibraryFingerprint(
            assets: [
                photoA,
                LibraryFingerprint.Asset(
                    id: "B/L0/001", modified: date("2026-08-16T10:00:00Z"),
                    favorite: false, hidden: true),
            ], albums: [trip]),
        LibraryFingerprint(
            assets: [photoA, photoB],
            albums: [LibraryFingerprint.Album(id: "T/L0/040", title: "Trip 2026", assetCount: 2)]),
        LibraryFingerprint(
            assets: [photoA, photoB],
            albums: [LibraryFingerprint.Album(id: "T/L0/040", title: "Trip", assetCount: 1)]),
    ])
    func anyEditChangesTheDigest(edited: LibraryFingerprint) throws {
        let original = LibraryFingerprint(assets: [photoA, photoB], albums: [trip])
        #expect(try edited.json() != original.json())
    }

    @Test func anEmptyLibraryHasNoLatestChange() throws {
        #expect(try LibraryFingerprint(assets: [], albums: []).json().hasSuffix(#","lastModified":null}"#))
    }
}

@Suite struct FingerprintCommandTests {
    @Test func parsesTheFingerprintCommand() throws {
        guard case .fingerprint = try PhotosInvocation(["fingerprint"]) else {
            Issue.record("expected the fingerprint command")
            return
        }
    }

    @Test func fingerprintTakesNoOptions() {
        #expect(
            message { _ = try PhotosInvocation(["fingerprint", "--ids", "A"]) }
                == "Unknown option --ids for photos fingerprint. Run photos --help for usage.")
    }
}
