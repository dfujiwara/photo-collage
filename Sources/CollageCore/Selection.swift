import Foundation

public enum RequestError: LocalizedError {
    case invalidDate(String)
    case reversedDateRange
    case invalidCount
    case invalidYear

    public var errorDescription: String? {
        switch self {
        case .invalidDate(let field): return "Use a valid YYYY-MM-DD date for \(field)."
        case .reversedDateRange: return "The end date must not precede the start date."
        case .invalidCount: return "Use a --count from 1 to \(Selection.maxCount)."
        case .invalidYear: return "Use a four-digit year for --year."
        }
    }
}

/// A collage request: which days to draw from and how many photos to use.
public struct Selection {
    public static let maxCount = 12
    /// Extra candidates to try when a pick can't be downloaded or decoded.
    public static let fallbackCount = 12

    public let window: DateWindow
    public let count: Int

    public init(window: DateWindow, count: Int) throws {
        guard (1...Selection.maxCount).contains(count) else { throw RequestError.invalidCount }
        self.window = window
        self.count = count
    }

    /// Candidates in the order to try them: the date-spread picks first, then fallbacks.
    public func ranked(_ candidates: [Candidate]) -> [Candidate] {
        let picks = CandidatePool.sample(candidates, in: window, limit: count)
        let chosen = Set(picks.map(\.id))
        let fallbacks = CandidatePool.sample(candidates, in: window, limit: count + Selection.fallbackCount)
            .filter { !chosen.contains($0.id) }
        return Array((picks + fallbacks).prefix(count + Selection.fallbackCount))
    }
}

public struct DateWindow {
    public let start: Date
    public let endExclusive: Date

    /// `fields` names the two options in error messages.
    public init(from: String, through: String, timeZone: TimeZone = .current,
                fields: (from: String, through: String) = ("--from", "--through")) throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.isLenient = false

        func parse(_ value: String, field: String) throws -> Date {
            guard value.utf8.count == 10, let date = formatter.date(from: value),
                  formatter.string(from: date) == value else {
                throw RequestError.invalidDate(field)
            }
            return date
        }

        start = try parse(from, field: fields.from)
        let end = try parse(through, field: fields.through)
        guard start <= end else { throw RequestError.reversedDateRange }
        guard let lastDay = calendar.dateInterval(of: .day, for: end) else {
            throw RequestError.invalidDate(fields.through)
        }
        endExclusive = lastDay.end
    }

    /// The whole calendar year, January 1 through December 31.
    public init(year: String, timeZone: TimeZone = .current) throws {
        guard year.count == 4, year.allSatisfy(\.isASCII), year.allSatisfy(\.isNumber) else {
            throw RequestError.invalidYear
        }
        try self.init(from: "\(year)-01-01", through: "\(year)-12-31", timeZone: timeZone)
    }

    public func contains(_ date: Date) -> Bool { date >= start && date < endExclusive }
}

public struct Candidate: Encodable {
    public let id: String
    public let date: Date
    public let favorite: Bool
    public let width: Int
    public let height: Int

    public init(id: String, date: Date, favorite: Bool = false, width: Int = 0, height: Int = 0) {
        self.id = id
        self.date = date
        self.favorite = favorite
        self.width = width
        self.height = height
    }

    public static func byDate(_ lhs: Candidate, _ rhs: Candidate) -> Bool {
        lhs.date != rhs.date ? lhs.date < rhs.date : lhs.id < rhs.id
    }
}

public enum CandidatePool {
    /// By default the range is split into at most this many equal time spans.
    public static let maxSpans = 12

    /// Sample across the requested window so a cap on metadata doesn't favor the first day.
    /// Returns the picks in date order; `Selection.ranked` decides which to try first.
    /// Each span contributes its photo nearest the span's midpoint (favorites first) before any span
    /// contributes a second, so pass `maxSpans: limit` for one pick per equal slice of the range.
    public static func sample(_ candidates: [Candidate], in window: DateWindow, limit: Int,
                              maxSpans: Int = CandidatePool.maxSpans) -> [Candidate] {
        guard limit > 0, maxSpans > 0 else { return [] }
        let count = min(limit, maxSpans)
        let width = window.endExclusive.timeIntervalSince(window.start) / Double(count)
        var buckets = Array(repeating: [Candidate](), count: count)
        var seen = Set<String>()
        for candidate in candidates where window.contains(candidate.date) {
            guard seen.insert(candidate.id).inserted else { continue }
            let offset = candidate.date.timeIntervalSince(window.start)
            buckets[min(count - 1, Int(offset / width))].append(candidate)
        }
        for index in buckets.indices {
            let midpoint = window.start.addingTimeInterval((Double(index) + 0.5) * width)
            buckets[index].sort { lhs, rhs in
                if lhs.favorite != rhs.favorite { return lhs.favorite }
                let left = abs(lhs.date.timeIntervalSince(midpoint))
                let right = abs(rhs.date.timeIntervalSince(midpoint))
                return left != right ? left < right : Candidate.byDate(lhs, rhs)
            }
        }

        // Remove exhausted buckets so a sparse range still fills from available photos.
        var live = buckets.indices.filter { !buckets[$0].isEmpty }
        var ranked: [Candidate] = []
        var round = 0
        while !live.isEmpty && ranked.count < limit {
            for index in live.prefix(limit - ranked.count) { ranked.append(buckets[index][round]) }
            round += 1
            live.removeAll { buckets[$0].count <= round }
        }
        return ranked.sorted(by: Candidate.byDate)
    }
}
