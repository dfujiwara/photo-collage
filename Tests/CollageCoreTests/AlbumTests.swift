import CollageCore
import Foundation
import Testing

@Suite struct AlbumTests {
    @Test func albumsTakesNoOptions() throws {
        guard case .albums = try photos("albums") else {
            Issue.record("expected an albums command")
            return
        }
        #expect(
            message { _ = try photos("albums --year 2026") }
                == "Unknown option --year for photos albums. Run photos --help for usage.")
    }

    @Test func listsEachAlbumsIdTitleAndPhotoCount() throws {
        let albums = [
            Album(id: "6A3F-11/L0/040", title: "Kyoto \"2026\"", photoCount: 42),
            Album(id: "B7", title: "Empty", photoCount: 0),
        ]
        #expect(
            try Album.json(albums) == #"[{"id":"6A3F-11/L0/040","photoCount":42,"title":"Kyoto \"2026\""},"#
                + #"{"id":"B7","photoCount":0,"title":"Empty"}]"#)
    }

    @Test func noAlbumsIsAnEmptyArray() throws {
        #expect(try Album.json([]) == "[]")
    }

    @Test func searchTakesAnAlbumAlongsideTheOtherFilters() throws {
        guard
            case .search(let request) = try photos(
                "search --album 6A3F-11/L0/040 --favorites --from 2026-04-01 --to 2026-04-30")
        else {
            Issue.record("expected a search command")
            return
        }
        #expect(request.album == "6A3F-11/L0/040")
        #expect(request.favoritesOnly)
        #expect(request.window.start == date("2026-04-01T00:00:00Z"))
        guard case .search(let byYear) = try photos("search --year 2026 --album B7") else {
            Issue.record("expected search")
            return
        }
        #expect(byYear.album == "B7")
        guard case .search(let plain) = try photos("search --year 2026") else {
            Issue.record("expected search")
            return
        }
        #expect(plain.album == nil)
    }

    @Test(arguments: [
        ("search --year 2026 --album", "Give a value after --album."),
        ("search --year 2026 --album B7 --album C8", "Give --album only once."),
        ("search --album B7", "Give a date range with --from and --to, or with --year."),
    ])
    func rejectsInvalidAlbumArguments(line: String, expected: String) {
        #expect(message { _ = try photos(line) } == expected)
    }

    @Test func albumMembersCombineWithTheDateAndFavoritesFilters() throws {
        let april = try DateWindow(from: "2026-04-01", through: "2026-04-30", timeZone: utc)
        let photos = [
            Candidate(id: "in-fave", date: date("2026-04-10T12:00:00Z"), favorite: true),
            Candidate(id: "in-plain", date: date("2026-04-11T12:00:00Z")),
            Candidate(id: "out-fave", date: date("2026-04-12T12:00:00Z"), favorite: true),
            Candidate(id: "in-may-fave", date: date("2026-05-02T12:00:00Z"), favorite: true),
        ]
        let members: Set = ["in-fave", "in-plain", "in-may-fave"]
        #expect(
            SearchRequest(window: april, album: "B7").results(photos, albumMembers: members).map(\.id)
                == ["in-fave", "in-plain"])
        #expect(
            SearchRequest(window: april, favoritesOnly: true, album: "B7").results(photos, albumMembers: members)
                .map(\.id) == ["in-fave"])
        #expect(SearchRequest(window: april, limit: 1, album: "B7").results(photos, albumMembers: members).count == 1)
    }

    @Test func unknownAlbumPointsAtTheAlbumList() {
        #expect(
            Album.unknown("Z9/L0/040").message
                == "No album has ID Z9/L0/040. Run photos albums to list album IDs.")
    }
}
