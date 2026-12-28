import CollageCore
import Foundation
import Testing

private let utc = TimeZone(identifier: "UTC")!

private func photo(_ id: String, _ iso: String, favorite: Bool = false) -> Candidate {
    Candidate(id: id, date: date(iso), favorite: favorite, width: 4032, height: 3024)
}

@Suite struct SearchTests {
    let april = try! DateWindow(from: "2026-04-01", through: "2026-04-30", timeZone: utc)

    @Test func returnsEveryPhotoInTheWindowInDateOrder() {
        let photos = [
            photo("late", "2026-04-30T23:59:59Z"),
            photo("before", "2026-03-31T23:59:59Z"),
            photo("early", "2026-04-01T00:00:00Z"),
            photo("after", "2026-05-01T00:00:00Z"),
        ]
        #expect(SearchRequest(window: april).results(photos).map(\.id) == ["early", "late"])
    }

    @Test func favoritesOnlyKeepsFavorites() {
        let photos = [photo("plain", "2026-04-10T12:00:00Z"), photo("fave", "2026-04-11T12:00:00Z", favorite: true)]
        #expect(SearchRequest(window: april, favoritesOnly: true).results(photos).map(\.id) == ["fave"])
    }

    @Test func limitSamplesAcrossTheWholeRange() throws {
        let year = try DateWindow(year: "2026", timeZone: utc)
        let noon = date("2026-01-01T12:00:00Z")
        let daily = (0..<365).map { day in
            Candidate(id: "day\(day)", date: noon.addingTimeInterval(Double(day) * 86_400))
        }
        let picks = SearchRequest(window: year, limit: 100).results(daily)
        #expect(picks.count == 100)
        #expect(Set(picks.map(\.id)).count == 100)
        #expect(picks.map(\.id) == picks.sorted(by: Candidate.byDate).map(\.id))
        // Evenly spread: no stretch of the year is skipped and none is crowded.
        let days = picks.map { Int($0.date.timeIntervalSince(noon) / 86_400) }
        #expect(days.first! <= 7 && days.last! >= 357)
        let gaps = zip(days, days.dropFirst()).map { $1 - $0 }
        #expect(gaps.allSatisfy { (2...6).contains($0) })
    }

    @Test func limitAboveTheMatchCountReturnsEverything() {
        let photos = [photo("a", "2026-04-02T12:00:00Z"), photo("b", "2026-04-03T12:00:00Z")]
        #expect(SearchRequest(window: april, limit: 100).results(photos).map(\.id) == ["a", "b"])
    }

    @Test func printsTheDocumentedShapeWithLocalCalendarDates() throws {
        let tokyo = TimeZone(identifier: "Asia/Tokyo")!
        // 16:00 UTC on Aug 14 is already Aug 15 in Tokyo.
        let photos = [photo("ABC-123", "2026-08-14T16:00:00Z", favorite: true)]
        #expect(try SearchRequest.json(photos, timeZone: tokyo)
            == #"[{"date":"2026-08-15","favorite":true,"height":3024,"id":"ABC-123","width":4032}]"#)
    }

    @Test func noMatchesIsAnEmptyArray() throws {
        #expect(try SearchRequest.json([], timeZone: utc) == "[]")
    }
}
