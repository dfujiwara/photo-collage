import Foundation

public struct DateWindow {
    public let start: Date
    public let endExclusive: Date

    public init(from: String, through: String, timeZone: TimeZone = .current) throws {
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
                formatter.string(from: date) == value
            else {
                throw UsageError("Use a valid YYYY-MM-DD date for \(field).")
            }
            return date
        }

        start = try parse(from, field: "--from")
        let end = try parse(through, field: "--to")
        guard start <= end else { throw UsageError("The end date must not precede the start date.") }
        guard let lastDay = calendar.dateInterval(of: .day, for: end) else {
            throw UsageError("Use a valid YYYY-MM-DD date for --to.")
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

public struct Candidate {
    public let id: String
    public let date: Date
    public let favorite: Bool
    public let width: Int
    public let height: Int
    public let kind: MediaKind
    /// A clip's length; nil for a photo.
    public let length: ClipLength?
    /// A video recorded from a device's screen, never wanted in a reel, so search leaves it out.
    public let screenRecording: Bool

    public init(
        id: String, date: Date, favorite: Bool = false, width: Int = 0, height: Int = 0,
        kind: MediaKind = .photo, length: ClipLength? = nil,
        screenRecording: Bool = false
    ) {
        self.id = id
        self.date = date
        self.favorite = favorite
        self.width = width
        self.height = height
        self.kind = kind
        self.length = length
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

/// `photos search`: which photos to list from the library.
public struct SearchRequest {
    public let window: DateWindow
    public let favoritesOnly: Bool
    /// When set, at most this many results, sampled across the whole window.
    public let limit: Int?
    /// When set, only photos in the album with this local identifier.
    public let album: String?
    /// Which kinds of item to list: still photos, clips, or both.
    public let media: Set<MediaKind>

    public init(
        window: DateWindow, favoritesOnly: Bool = false, limit: Int? = nil, album: String? = nil,
        media: Set<MediaKind> = [.photo]
    ) {
        self.window = window
        self.favoritesOnly = favoritesOnly
        self.limit = limit
        self.album = album
        self.media = media
    }

    /// The matching photos in date order, never screen recordings. `albumMembers` holds the IDs of
    /// the photos in `album`, when set.
    public func results(_ candidates: [Candidate], albumMembers: Set<String>? = nil) -> [Candidate] {
        let matches = candidates.filter {
            media.contains($0.kind) && !$0.screenRecording && window.contains($0.date)
                && (!favoritesOnly || $0.favorite)
                && albumMembers?.contains($0.id) != false
        }
        guard let limit else { return matches.sorted(by: Candidate.byDate) }
        return CandidatePool.sample(matches, in: window, limit: limit)
    }

    /// The results as printed by `photos search`: `[{id, date, width, height, favorite}]`,
    /// with `date` as YYYY-MM-DD in the given (local) calendar. When `media` is anything but photos
    /// alone, every result also has `kind`, each clip its `duration` in seconds, and each live clip
    /// `durationEstimated`.
    public static func json(
        _ results: [Candidate], media: Set<MediaKind> = [.photo],
        timeZone: TimeZone = .current
    ) throws -> String {
        struct Result: Encodable {
            let id: String
            let date: String
            let width: Int
            let height: Int
            let favorite: Bool
            let kind: MediaKind?
            let duration: Double?
            let durationEstimated: Bool?
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        // Photos alone print exactly as before --media existed, which the collage skill relies on.
        let showKind = media != [.photo]
        return try JSONOutput.string(
            results.map {
                Result(
                    id: $0.id, date: formatter.string(from: $0.date), width: $0.width, height: $0.height,
                    favorite: $0.favorite, kind: showKind ? $0.kind : nil,
                    duration: showKind ? $0.length?.seconds : nil,
                    durationEstimated: showKind ? $0.length?.estimatedFlag(for: $0.kind) : nil)
            })
    }

    init(_ tokens: [String], timeZone: TimeZone) throws {
        let options = try Options(
            tokens, command: "search", flags: ["--favorites"],
            values: ["--from", "--to", "--year", "--limit", "--album", "--media"])
        let from = options.values["--from"]
        let to = options.values["--to"]
        let year = options.values["--year"]
        let window: DateWindow
        switch (year, from, to) {
        case (let year?, nil, nil):
            window = try DateWindow(year: year, timeZone: timeZone)
        case (nil, let from?, let to?):
            window = try DateWindow(from: from, through: to, timeZone: timeZone)
        case (.some, _, _):
            throw UsageError("Use either --year or --from and --to, not both.")
        default:
            throw UsageError("Give a date range with --from and --to, or with --year.")
        }
        var limit: Int?
        if let text = options.values["--limit"] {
            guard let value = Int(text), value >= 1 else {
                throw UsageError("Use a whole number of 1 or more for --limit.")
            }
            limit = value
        }
        var media: Set<MediaKind> = [.photo]
        if let list = options.values["--media"] {
            media = try Set(
                list.split(separator: ",", omittingEmptySubsequences: false).map { name in
                    guard let kind = MediaKind(rawValue: String(name)) else {
                        throw UsageError("Use photo, video or live, separated by commas, for --media.")
                    }
                    return kind
                })
        }
        self.init(
            window: window, favoritesOnly: options.flags.contains("--favorites"), limit: limit,
            album: options.values["--album"], media: media)
    }
}

/// A clip's length in seconds, and whether it is an estimated length: a Live Photo's motion given
/// the fixed guess of about 3 seconds rather than its measured length.
public struct ClipLength: Equatable, Sendable {
    public var seconds: Double
    public var estimated: Bool

    public init(seconds: Double, estimated: Bool = false) {
        self.seconds = seconds
        self.estimated = estimated
    }

    /// A Live Photo's motion lasts about this long.
    static let liveMotionSeconds = 3.0

    /// A clip's length as search gives it, from the `reported` seconds PhotoKit knows without loading
    /// anything, or nil for a photo. A video's is its reported length. A live clip's is always the
    /// estimate: PhotoKit has no length for the motion without loading it, which would be too slow
    /// for a search, so only `photos metadata` measures it.
    public static func withoutLoading(_ kind: MediaKind, reported: Double) -> ClipLength? {
        switch kind {
        case .photo: return nil
        case .video: return ClipLength(seconds: reported)
        case .live: return ClipLength(seconds: liveMotionSeconds, estimated: true)
        }
    }

    /// `durationEstimated` as clip JSON gives it: a live clip has it, a video does not, as its length
    /// is always measured.
    func estimatedFlag(for kind: MediaKind) -> Bool? { kind == .live ? estimated : nil }
}
