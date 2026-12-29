import CollageCore
import Foundation
import Testing

private let utc = TimeZone(identifier: "UTC")!

/// Photos at noon UTC on the given April 2026 days, ids "dNN".
private func april(_ days: some Sequence<Int>, favorite: Bool = false) -> [Candidate] {
    days.map { day in
        Candidate(id: String(format: "d%02d", day), date: date(String(format: "2026-04-%02dT12:00:00Z", day)),
                  favorite: favorite)
    }
}

@Suite struct CandidatePoolTests {
    let window = try! DateWindow(from: "2026-04-01", through: "2026-04-30", timeZone: utc)

    @Test func spreadsPicksAcrossTheRangeInDateOrder() {
        let picks = CandidatePool.sample(april(1...30).reversed(), in: window, limit: 3)
        #expect(picks.map(\.id) == ["d05", "d15", "d25"])
    }

    @Test func sparseRangeStillFillsTheLimit() {
        let picks = CandidatePool.sample(april(1...3), in: window, limit: 6)
        #expect(picks.map(\.id) == ["d01", "d02", "d03"])
        let clustered = CandidatePool.sample(april(1...8), in: window, limit: 6)
        #expect(clustered.count == 6)
    }

    @Test func favoritesWinWithinASpan() {
        let plain = april([15])
        let favorite = april([11], favorite: true)
        let picks = CandidatePool.sample(plain + favorite, in: window, limit: 1)
        #expect(picks.map(\.id) == ["d11"])
    }

    @Test func dropsDuplicatesAndPhotosOutsideTheWindow() {
        let outside = Candidate(id: "may", date: date("2026-05-01T00:00:00Z"))
        let picks = CandidatePool.sample(april([10, 10, 20]) + [outside], in: window, limit: 12)
        #expect(picks.map(\.id) == ["d10", "d20"])
    }

    @Test func nonPositiveLimitReturnsNothing() {
        #expect(CandidatePool.sample(april(1...30), in: window, limit: 0).isEmpty)
        #expect(CandidatePool.sample(april(1...30), in: window, limit: -1).isEmpty)
    }

    @Test func largeLimitsStillPickDistinctPhotos() {
        let picks = CandidatePool.sample(april(1...30), in: window, limit: 20)
        #expect(picks.count == 20)
        #expect(Set(picks.map(\.id)).count == 20)
    }
}
