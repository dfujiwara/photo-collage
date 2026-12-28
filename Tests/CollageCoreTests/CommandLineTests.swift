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
        ("frobnicate --year 2026", "Unknown command frobnicate. Run photos --help for usage."),
    ])
    func rejectsInvalidArguments(line: String, expected: String) {
        #expect(message { _ = try parse(line) } == expected)
    }

    @Test(arguments: ["--help", "help", "search --help"]) func help(line: String) throws {
        guard case .help = try parse(line) else { Issue.record("expected help for \(line)"); return }
    }

    @Test func version() throws {
        guard case .version = try parse("--version") else { Issue.record("expected version"); return }
    }

    @Test func noArgumentsPointsAtHelp() {
        #expect(message { _ = try PhotosInvocation([], timeZone: utc) } == "Run photos --help for usage.")
    }

    @Test func collageKeepsItsOptions() throws {
        guard case .collage(let selection) = try parse("collage --from 2026-04-01 --through 2026-04-30 --count 4")
        else { Issue.record("expected a collage command"); return }
        #expect(selection.count == 4)
        #expect(selection.window.start == date("2026-04-01T00:00:00Z"))
        guard case .collage(let defaults) = try parse("collage --from 2026-04-01 --through 2026-04-30")
        else { Issue.record("expected a collage command"); return }
        #expect(defaults.count == 6)
    }
}
