import CollageCore
import Foundation
import Testing

func date(_ iso: String) -> Date { ISO8601DateFormatter().date(from: iso)! }

func message(of body: () throws -> Void) -> String? {
    do {
        try body()
        return nil
    } catch { return error.localizedDescription }
}

@Suite struct DateWindowTests {
    @Test func validRangeIncludesTheWholeEndDay() throws {
        let window = try DateWindow(from: "2026-08-15", through: "2026-08-16", timeZone: utc)
        #expect(window.contains(date("2026-08-15T00:00:00Z")))
        #expect(window.contains(date("2026-08-16T23:59:59Z")))
        #expect(!window.contains(date("2026-08-14T23:59:59Z")))
        #expect(!window.contains(date("2026-08-17T00:00:00Z")))
    }

    @Test func singleDayRange() throws {
        let window = try DateWindow(from: "2026-02-28", through: "2026-02-28", timeZone: utc)
        #expect(window.start == date("2026-02-28T00:00:00Z"))
        #expect(window.endExclusive == date("2026-03-01T00:00:00Z"))
    }

    @Test func daysFollowTheGivenTimeZone() throws {
        let tokyo = TimeZone(identifier: "Asia/Tokyo")!
        let window = try DateWindow(from: "2026-08-15", through: "2026-08-15", timeZone: tokyo)
        #expect(window.start == date("2026-08-14T15:00:00Z"))
        #expect(window.endExclusive == date("2026-08-15T15:00:00Z"))
    }

    @Test(arguments: ["2026-02-30", "2026-13-01", "2026-8-15", "15-08-2026", "2026-08-15T00:00", "", "yesterday"])
    func rejectsInvalidDates(bad: String) {
        #expect(
            message { _ = try DateWindow(from: bad, through: "2026-12-31", timeZone: utc) }
                == "Use a valid YYYY-MM-DD date for --from.")
        #expect(
            message { _ = try DateWindow(from: "2026-01-01", through: bad, timeZone: utc) }
                == "Use a valid YYYY-MM-DD date for --to.")
    }

    @Test func rejectsReversedRange() {
        #expect(
            message { _ = try DateWindow(from: "2026-08-16", through: "2026-08-15", timeZone: utc) }
                == "The end date must not precede the start date.")
    }
}
