import CollageCore
import Foundation
import Testing

private func photo(_ id: String, _ iso: String, favorite: Bool = false) -> Candidate {
    Candidate(id: id, date: date(iso), favorite: favorite, width: 4032, height: 3024)
}

private func clip(
    _ id: String, _ iso: String, _ kind: MediaKind, seconds: Double = 3,
    favorite: Bool = false
) -> Candidate {
    Candidate(
        id: id, date: date(iso), favorite: favorite, width: 1920, height: 1080, kind: kind,
        length: ClipLength(seconds: seconds))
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

    @Test func mediaKeepsOnlyTheRequestedKinds() {
        let items = [
            photo("still", "2026-04-10T12:00:00Z"),
            clip("movie", "2026-04-11T12:00:00Z", .video, seconds: 12.5),
            clip("motion", "2026-04-12T12:00:00Z", .live),
        ]
        #expect(SearchRequest(window: april).results(items).map(\.id) == ["still"])
        #expect(SearchRequest(window: april, media: [.video]).results(items).map(\.id) == ["movie"])
        #expect(SearchRequest(window: april, media: [.video, .live]).results(items).map(\.id) == ["movie", "motion"])
    }

    @Test func screenRecordingsAreLeftOutOfVideos() {
        let items = [
            clip("movie", "2026-04-11T12:00:00Z", .video, seconds: 12.5),
            Candidate(
                id: "screen", date: date("2026-04-12T12:00:00Z"), width: 1170, height: 2532,
                kind: .video, length: ClipLength(seconds: 40), screenRecording: true),
            clip("motion", "2026-04-13T12:00:00Z", .live),
        ]
        #expect(SearchRequest(window: april, media: [.video]).results(items).map(\.id) == ["movie"])
        #expect(
            SearchRequest(window: april, limit: 10, media: [.video, .live]).results(items).map(\.id)
                == ["movie", "motion"])
    }

    @Test func aLivePhotoCanBeListedAsBothItsStillAndItsMotion() {
        let items = [photo("LP", "2026-04-10T12:00:00Z"), clip("LP", "2026-04-10T12:00:00Z", .live)]
        let results = SearchRequest(window: april, limit: 10, media: [.photo, .live]).results(items)
        #expect(results.map(\.kind) == [.photo, .live])
    }

    @Test func favoritesAlbumAndLimitApplyToClipsToo() {
        let items = (1...20).map { day in
            clip("v\(day)", String(format: "2026-04-%02dT12:00:00Z", day), .video, favorite: day.isMultiple(of: 2))
        }
        let album: Set<String> = ["v2", "v3", "v4", "v8", "v16"]
        let picks = SearchRequest(window: april, favoritesOnly: true, limit: 3, media: [.video])
            .results(items, albumMembers: album)
        #expect(picks.count == 3)
        #expect(picks.allSatisfy { album.contains($0.id) && $0.favorite })
        // Sampled across the month, not the first three days.
        #expect(picks.last?.id == "v16")
    }

    @Test func printsTheDocumentedShapeWithLocalCalendarDates() throws {
        let tokyo = TimeZone(identifier: "Asia/Tokyo")!
        // 16:00 UTC on Aug 14 is already Aug 15 in Tokyo.
        let photos = [photo("ABC-123", "2026-08-14T16:00:00Z", favorite: true)]
        #expect(
            try SearchRequest.json(photos, timeZone: tokyo)
                == #"[{"date":"2026-08-15","favorite":true,"height":3024,"id":"ABC-123","width":4032}]"#)
    }

    @Test func clipsCarryTheirKindAndDurationAndPhotosTheirKind() throws {
        let items = [
            photo("still", "2026-04-10T12:00:00Z"),
            clip("movie", "2026-04-11T12:00:00Z", .video, seconds: 12.5),
            clip("motion", "2026-04-12T12:00:00Z", .live, seconds: 2.8),
        ]
        #expect(
            try SearchRequest.json(items, media: [.photo, .video, .live], timeZone: utc) == """
                [{"date":"2026-04-10","favorite":false,"height":3024,"id":"still","kind":"photo","width":4032},\
                {"date":"2026-04-11","duration":12.5,"favorite":false,"height":1080,"id":"movie","kind":"video",\
                "width":1920},\
                {"date":"2026-04-12","duration":2.8,"durationEstimated":false,"favorite":false,"height":1080,\
                "id":"motion","kind":"live","width":1920}]
                """)
    }

    @Test func aLiveClipFlagsItsDurationAsEstimatedAndAVideoGainsNoFlag() throws {
        let items = [
            clip("movie", "2026-04-11T12:00:00Z", .video, seconds: 12.5),
            Candidate(
                id: "motion", date: date("2026-04-12T12:00:00Z"), width: 1440, height: 1920, kind: .live,
                length: ClipLength(seconds: 3, estimated: true)),
        ]
        #expect(
            try SearchRequest.json(items, media: [.video, .live], timeZone: utc) == """
                [{"date":"2026-04-11","duration":12.5,"favorite":false,"height":1080,"id":"movie","kind":"video",\
                "width":1920},\
                {"date":"2026-04-12","duration":3,"durationEstimated":true,"favorite":false,"height":1920,"id":"motion",\
                "kind":"live","width":1440}]
                """)
    }

    @Test func searchAlwaysGivesALiveClipTheEstimatedLengthWhateverPhotoKitReports() {
        // Only metadata measures a Live Photo's motion; search never loads it, so a length PhotoKit
        // reports for the asset is not trusted as the motion's.
        let estimate = ClipLength(seconds: 3, estimated: true)
        #expect(ClipLength.withoutLoading(.live, reported: 2.8) == estimate)
        #expect(ClipLength.withoutLoading(.live, reported: 0) == estimate)
        #expect(ClipLength.withoutLoading(.video, reported: 12.5) == ClipLength(seconds: 12.5, estimated: false))
        #expect(ClipLength.withoutLoading(.photo, reported: 0) == nil)
    }

    @Test func askingForPhotosByNamePrintsTheSameAsTheDefault() throws {
        let items = [photo("ABC-123", "2026-04-10T12:00:00Z")]
        #expect(
            try SearchRequest.json(items, media: [.photo], timeZone: utc)
                == SearchRequest.json(items, timeZone: utc))
    }

    @Test func noMatchesIsAnEmptyArray() throws {
        #expect(try SearchRequest.json([], timeZone: utc) == "[]")
    }
}
