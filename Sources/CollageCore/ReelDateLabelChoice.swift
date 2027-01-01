import Foundation

/// When a plan's clip was captured, as copied from `photos search`.
public enum ReelCaptureDate: Equatable, Sendable {
    /// A calendar day with no time, such as 2026-12-24, as `photos search` prints it: that day in the
    /// time zone the reel is drafted in.
    case day(year: Int, month: Int, day: Int)
    /// A moment with its offset from UTC, such as 2026-12-24T09:30:00-08:00.
    case moment(Date)

    /// Reads an ISO 8601 date (YYYY-MM-DD) or date-time with an offset; nil for anything else.
    init?(iso text: String) {
        let parts = text.split(separator: "-", omittingEmptySubsequences: false)
        if parts.count == 3, zip(parts, [4, 2, 2]).allSatisfy({ $0.count == $1 && $0.allSatisfy(\.isASCII) }),
           let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]) {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "UTC")!
            guard DateComponents(year: year, month: month, day: day).isValidDate(in: calendar) else { return nil }
            self = .day(year: year, month: month, day: day)
            return
        }
        for options: ISO8601DateFormatter.Options in [[.withInternetDateTime],
                                                      [.withInternetDateTime, .withFractionalSeconds]] {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = options
            if let date = formatter.date(from: text) {
                self = .moment(date)
                return
            }
        }
        return nil
    }

    /// The moment in `calendar`'s time zone: the start of the day for a day with no time.
    func date(in calendar: Calendar) -> Date {
        switch self {
        case .day(let year, let month, let day):
            return calendar.date(from: DateComponents(year: year, month: month, day: day))!
        case .moment(let date):
            return date
        }
    }
}

/// Chooses the draft's date labels from the played clips' dates. Labels apply only when every clip has
/// a date, the dates never go back, and they cover more than one local calendar day. Then a clip is
/// labelled when it is not the opening clip, its date (by day, or by month over a span of more than
/// about a month, with the year when the span crosses one) differs from the last label shown, or the
/// opening clip's when none has, and at least `gap` seconds of reel have passed since the last label
/// started, or the reel did.
enum ReelDateLabelChoice {
    /// The least reel time between the starts of two labels, and before the first.
    static let gap = 8.0
    /// Spans of more than this many days are labelled by month.
    static let longestDaySpan = 31

    /// The clips, in playing order, with the labels chosen for them. `dates` gives each clip's date by
    /// Photos ID.
    static func label(_ clips: [ReelEdit.Clip], dates: [String: ReelCaptureDate], locale: Locale,
                      timeZone: TimeZone) -> [ReelEdit.Clip] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        var unlabelled = clips
        for index in unlabelled.indices { unlabelled[index].label = nil }
        let moments = clips.compactMap { dates[$0.id]?.date(in: calendar) }
        guard moments.count == clips.count, let first = moments.first, let last = moments.last,
              zip(moments, moments.dropFirst()).allSatisfy({ $0 <= $1 }),
              !calendar.isDate(first, inSameDayAs: last) else { return unlabelled }

        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: first),
                                           to: calendar.startOfDay(for: last)).day!
        let byMonth = days > longestDaySpan
        let withYear = calendar.component(.year, from: first) != calendar.component(.year, from: last)
        let units: Set<Calendar.Component> = byMonth ? [.year, .month] : [.year, .month, .day]
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.calendar = calendar
        formatter.timeZone = timeZone
        formatter.setLocalizedDateFormatFromTemplate(byMonth ? (withYear ? "MMMyyyy" : "MMMM")
                                                             : (withYear ? "MMMdyyyy" : "MMMd"))

        var labelled = unlabelled
        var shown = calendar.dateComponents(units, from: first)
        var lastStart = 0.0
        var start = 0.0
        for (index, moment) in moments.enumerated() {
            defer { start += clips[index].duration }
            let unit = calendar.dateComponents(units, from: moment)
            guard index > 0, unit != shown, start - lastStart >= gap - 1e-6 else { continue }
            labelled[index].label = formatter.string(from: moment)
            shown = unit
            lastStart = start
        }
        return labelled
    }
}
