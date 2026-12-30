import CollageCore
import Foundation
import Testing

private let utc = TimeZone(identifier: "UTC")!

private func parse(_ line: String) throws -> PhotosInvocation {
    try PhotosInvocation(line.split(separator: " ").map(String.init), timeZone: utc)
}

private func search(_ line: String) throws -> SearchRequest {
    guard case .search(let request) = try parse(line) else {
        Issue.record("expected a search command for \(line)")
        throw CancellationError()
    }
    return request
}

@Suite struct CommandLineTests {
    @Test func searchWithInclusiveDateRange() throws {
        let request = try search("search --from 2026-01-01 --to 2026-12-31")
        #expect(request.window.start == date("2026-01-01T00:00:00Z"))
        #expect(request.window.endExclusive == date("2027-01-01T00:00:00Z"))
        #expect(request.favoritesOnly == false)
        #expect(request.limit == nil)
        #expect(request.media == [.photo])
    }

    @Test func mediaTakesCommaSeparatedKindsInAnyOrder() throws {
        #expect(try search("search --year 2026 --media video,live").media == [.video, .live])
        #expect(try search("search --media live,photo,video --year 2026").media == [.photo, .video, .live])
        #expect(try search("search --year 2026 --media video").media == [.video])
    }

    @Test func yearCoversTheWholeCalendarYear() throws {
        let request = try search("search --year 2026")
        #expect(request.window.start == date("2026-01-01T00:00:00Z"))
        #expect(request.window.endExclusive == date("2027-01-01T00:00:00Z"))
    }

    @Test func favoritesAndLimitInAnyOrder() throws {
        let request = try search("search --limit 100 --favorites --year 2026")
        #expect(request.favoritesOnly)
        #expect(request.limit == 100)
    }

    @Test(arguments: [
        ("search --from 2026-02-30 --to 2026-12-31", "Use a valid YYYY-MM-DD date for --from."),
        ("search --from 2026-01-01 --to 2026-13-01", "Use a valid YYYY-MM-DD date for --to."),
        ("search --from 2026-12-31 --to 2026-01-01", "The end date must not precede the start date."),
        ("search --year 26", "Use a four-digit year for --year."),
        ("search --year 2026-01-01", "Use a four-digit year for --year."),
        ("search --year 2026 --from 2026-01-01 --to 2026-02-01", "Use either --year or --from and --to, not both."),
        ("search --from 2026-01-01", "Give a date range with --from and --to, or with --year."),
        ("search --favorites", "Give a date range with --from and --to, or with --year."),
        ("search --year 2026 --limit 0", "Use a whole number of 1 or more for --limit."),
        ("search --year 2026 --limit ten", "Use a whole number of 1 or more for --limit."),
        ("search --year 2026 --limit", "Give a value after --limit."),
        ("search --year 2026 --year 2025", "Give --year only once."),
        ("search --year 2026 --bogus", "Unknown option --bogus for photos search. Run photos --help for usage."),
        ("search 2026", "Unknown option 2026 for photos search. Run photos --help for usage."),
        ("search --year 2026 --media movie", "Use photo, video or live, separated by commas, for --media."),
        ("search --year 2026 --media video,,live", "Use photo, video or live, separated by commas, for --media."),
        ("search --year 2026 --media video,", "Use photo, video or live, separated by commas, for --media."),
        ("search --year 2026 --media Video", "Use photo, video or live, separated by commas, for --media."),
        ("search --year 2026 --media", "Give a value after --media."),
        ("frobnicate --year 2026", "Unknown command frobnicate. Run photos --help for usage."),
    ])
    func rejectsInvalidArguments(line: String, expected: String) {
        // A UsageError is what makes photos exit 2, so every invalid line must throw one.
        #expect(throws: UsageError(expected)) { _ = try parse(line) }
    }

    @Test(arguments: ["--help", "help", "search --help"]) func help(line: String) throws {
        guard case .help = try parse(line) else { Issue.record("expected help for \(line)"); return }
    }

    @Test func usageDocumentsClips() {
        let usage = PhotosInvocation.usage
        #expect(usage.contains("[--media photo|video|live]"))
        #expect(usage.contains("{id, date, width, height, favorite, kind, duration}"))
        #expect(usage.contains("frame from the middle of each clip"))
        #expect(usage.contains("Screen recordings are never listed as videos."))
        #expect(usage.contains("photos thumbnails --ids ID1,ID2 [--size 512] [--media photo|live] --output DIR"))
        #expect(usage.contains("an estimate"))
        #expect(usage.contains("A clip also has kind and duration"))
        #expect(usage.contains("durationEstimated true"))
        #expect(usage.contains("durationEstimated false"))
    }

    @Test func version() throws {
        guard case .version = try parse("--version") else { Issue.record("expected version"); return }
    }

    @Test func noArgumentsPointsAtHelp() {
        #expect(message { _ = try PhotosInvocation([], timeZone: utc) } == "Run photos --help for usage.")
    }

    @Test func collageIsNotACommandTheAgentPicksAndComposeCollageRenders() {
        #expect(message { _ = try parse("collage --from 2026-04-01 --through 2026-04-30") }
            == "Unknown command collage. Run photos --help for usage.")
    }
}
