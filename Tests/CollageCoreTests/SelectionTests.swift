import CollageCore
import Foundation
import Testing

/// One photo at noon UTC on each day of April 2026, ids "d01"…"d30".
private let april = (1...30).map { day in
    Candidate(id: String(format: "d%02d", day), date: date(String(format: "2026-04-%02dT12:00:00Z", day)))
}
private func aprilWindow() throws -> DateWindow {
    try DateWindow(from: "2026-04-01", through: "2026-04-30", timeZone: TimeZone(identifier: "UTC")!)
}

@Suite struct SelectionTests {
    @Test func firstPicksAreSpreadAcrossTheRange() throws {
        // Three 10-day spans with midpoints at noon on the 5th, 15th and 25th.
        let ranked = try Selection(window: aprilWindow(), count: 3).ranked(april)
        #expect(ranked.prefix(3).map(\.id) == ["d05", "d15", "d25"])
    }

    @Test func fallbacksFollowThePicksWithoutRepeats() throws {
        let ranked = try Selection(window: aprilWindow(), count: 3).ranked(april)
        #expect(ranked.count == 3 + 12)
        #expect(Set(ranked.map(\.id)).count == ranked.count)
    }

    @Test func fewerPhotosThanRequested() throws {
        let ranked = try Selection(window: aprilWindow(), count: 6).ranked(Array(april.prefix(2)))
        #expect(ranked.map(\.id) == ["d01", "d02"])
    }

    @Test(arguments: [1, 12]) func acceptsCountsFromOneToTwelve(count: Int) throws {
        #expect(try Selection(window: aprilWindow(), count: count).count == count)
    }

    @Test(arguments: [0, 13, -1]) func rejectsCountsOutsideOneToTwelve(count: Int) {
        #expect(message { _ = try Selection(window: aprilWindow(), count: count) } == "Use a --count from 1 to 12.")
    }
}
