import Foundation

public struct DateWindow {
    public let start: Date
    public let endExclusive: Date

    /// `fields` names the two options in error messages.
    public init(from: String, through: String, timeZone: TimeZone = .current,
                fields: (from: String, through: String) = ("--from", "--to")) throws {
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
                throw UsageError("Use a valid YYYY-MM-DD date for \(field).")
            }
            return date
        }

        start = try parse(from, field: fields.from)
        let end = try parse(through, field: fields.through)
        guard start <= end else { throw UsageError("The end date must not precede the start date.") }
        guard let lastDay = calendar.dateInterval(of: .day, for: end) else {
            throw UsageError("Use a valid YYYY-MM-DD date for \(fields.through).")
        }
        endExclusive = lastDay.end
    }

    /// The whole calendar year, January 1 through December 31.
    public init(year: String, timeZone: TimeZone = .current) throws {
        guard year.count == 4, year.allSatisfy(\.isASCII), year.allSatisfy(\.isNumber) else {
            throw UsageError("Use a four-digit year for --year.")
        }
        try self.init(from: "\(year)-01-01", through: "\(year)-12-31", timeZone: timeZone)
    }

    public func contains(_ date: Date) -> Bool { date >= start && date < endExclusive }
}

/// What a library item is used as: a still photo, or a clip (a video, or a Live Photo's motion).
/// A Live Photo is both a `photo` (its still) and a `live` clip (its motion).
public enum MediaKind: String, CaseIterable, Encodable, Sendable {
    case photo
    case video
    case live

    public var isClip: Bool { self != .photo }

    var order: Int { Self.allCases.firstIndex(of: self)! }
}

public struct Candidate: Encodable {
    public let id: String
    public let date: Date
    public let favorite: Bool
    public let width: Int
    public let height: Int
    public let kind: MediaKind
    /// A clip's length in seconds; nil for a photo.
    public let duration: Double?
    /// Whether a live clip's `duration` is the fixed estimate rather than its motion's measured length.
    public let durationEstimated: Bool
    /// A video recorded from a device's screen, never wanted in a reel, so search leaves it out.
    public let screenRecording: Bool

    public init(id: String, date: Date, favorite: Bool = false, width: Int = 0, height: Int = 0,
                kind: MediaKind = .photo, duration: Double? = nil, durationEstimated: Bool = false,
                screenRecording: Bool = false) {
        self.id = id
        self.date = date
        self.favorite = favorite
        self.width = width
        self.height = height
        self.kind = kind
        self.duration = duration
        self.durationEstimated = durationEstimated
        self.screenRecording = screenRecording
    }

    /// What names one candidate: a Live Photo's still and its motion share a Photos ID, so it takes
    /// the ID and the kind together.
    struct Key: Hashable {
        let id: String
        let kind: MediaKind
    }

    var key: Key { Key(id: id, kind: kind) }

    public static func byDate(_ lhs: Candidate, _ rhs: Candidate) -> Bool {
        if lhs.date != rhs.date { return lhs.date < rhs.date }
        return lhs.id != rhs.id ? lhs.id < rhs.id : lhs.kind.order < rhs.kind.order
    }
}

public enum CandidatePool {
    /// Sample across the requested window so a cap on metadata doesn't favor the first day.
    /// Returns the picks in date order.
    /// The range is split into `limit` equal time spans. Each span contributes its photo nearest
    /// the span's midpoint (favorites first) before any span contributes a second.
    public static func sample(_ candidates: [Candidate], in window: DateWindow, limit: Int) -> [Candidate] {
        guard limit > 0 else { return [] }
        let width = window.endExclusive.timeIntervalSince(window.start) / Double(limit)
        var buckets = Array(repeating: [Candidate](), count: limit)
        var seen = Set<Candidate.Key>()
        for candidate in candidates where window.contains(candidate.date) {
            guard seen.insert(candidate.key).inserted else { continue }
            let offset = candidate.date.timeIntervalSince(window.start)
            buckets[min(limit - 1, Int(offset / width))].append(candidate)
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
