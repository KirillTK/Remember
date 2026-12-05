import Foundation

/// A civil calendar date (proleptic Gregorian), the key of one study day. Built from a `Date` in
/// the device calendar's time zone; all arithmetic after that is integer math, so DST and
/// non-Gregorian display calendars cannot shift a stored day.
struct DayKey: Hashable, Comparable, Sendable {
    let year: Int
    let month: Int
    let day: Int

    init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    init(date: Date, calendar: Calendar) {
        let parts = Self.gregorian(in: calendar.timeZone).dateComponents([.year, .month, .day], from: date)
        self.init(year: parts.year ?? 1970, month: parts.month ?? 1, day: parts.day ?? 1)
    }

    /// `yyyy-MM-dd` of a real date, otherwise nil.
    init?(string: String) {
        let bytes = Array(string.utf8)
        guard bytes.count == 10, bytes[4] == UInt8(ascii: "-"), bytes[7] == UInt8(ascii: "-") else { return nil }
        func number(_ range: Range<Int>) -> Int? {
            var value = 0
            for byte in bytes[range] {
                guard (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte) else { return nil }
                value = value * 10 + Int(byte - UInt8(ascii: "0"))
            }
            return value
        }
        guard let year = number(0..<4), let month = number(5..<7), let day = number(8..<10) else { return nil }
        let key = DayKey(year: year, month: month, day: day)
        guard key == DayKey(ordinal: key.ordinal) else { return nil }
        self = key
    }

    /// `yyyy-MM-dd` from integers (never a DateFormatter).
    var string: String { String(format: "%04d-%02d-%02d", year, month, day) }

    /// Start of this day in `calendar`'s time zone.
    func date(in calendar: Calendar) -> Date {
        let gregorian = Self.gregorian(in: calendar.timeZone)
        let noon = gregorian.date(from: DateComponents(year: year, month: month, day: day, hour: 12)) ?? .distantPast
        return gregorian.startOfDay(for: noon)
    }

    static func < (lhs: DayKey, rhs: DayKey) -> Bool {
        (lhs.year, lhs.month, lhs.day) < (rhs.year, rhs.month, rhs.day)
    }

    private static func gregorian(in timeZone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }

    // MARK: Integer calendar math (days since 1970-01-01)

    var ordinal: Int {
        let y = month <= 2 ? year - 1 : year
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let doy = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146_097 + doe - 719_468
    }

    init(ordinal: Int) {
        let z = ordinal + 719_468
        let era = (z >= 0 ? z : z - 146_096) / 146_097
        let doe = z - era * 146_097
        let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let day = doy - (153 * mp + 2) / 5 + 1
        let month = mp < 10 ? mp + 3 : mp - 9
        self.init(year: yoe + era * 400 + (month <= 2 ? 1 : 0), month: month, day: day)
    }

    func adding(days: Int) -> DayKey { DayKey(ordinal: ordinal + days) }

    /// 1 = Sunday … 7 = Saturday, like `Calendar.component(.weekday)`.
    var weekday: Int {
        let value = (ordinal + 4) % 7
        return (value < 0 ? value + 7 : value) + 1
    }

    var firstOfMonth: DayKey { DayKey(year: year, month: month, day: 1) }

    func addingMonths(_ count: Int) -> DayKey {
        let index = year * 12 + (month - 1) + count
        return DayKey(year: index / 12, month: index % 12 + 1, day: 1)
    }

    var daysInMonth: Int { addingMonths(1).ordinal - firstOfMonth.ordinal }
}

/// What a study day records. Merging is monotonic: `planDone` OR, counters max.
struct StudyDayValues: Equatable, Sendable {
    var planDone = false
    var newWords = 0
    var reviewedWords = 0
    var gamesFinished = 0

    func merged(with other: StudyDayValues) -> StudyDayValues {
        StudyDayValues(planDone: planDone || other.planDone, newWords: max(newWords, other.newWords),
                       reviewedWords: max(reviewedWords, other.reviewedWords),
                       gamesFinished: max(gamesFinished, other.gamesFinished))
    }
}

/// Past days from the local FSRS review log. A log proves a day was studied, never that the plan
/// was done, and games write no log, so `planDone` is false and `gamesFinished` is 0.
enum StudyHistoryBackfill {
    static func days(from logs: [(wordID: UUID, reviewedAt: Date, stateBefore: Int)],
                     calendar: Calendar) -> [DayKey: StudyDayValues] {
        var firstState: [DayKey: [UUID: Bool]] = [:]
        for log in logs.sorted(by: { $0.reviewedAt < $1.reviewedAt }) {
            let key = DayKey(date: log.reviewedAt, calendar: calendar)
            if firstState[key]?[log.wordID] == nil { firstState[key, default: [:]][log.wordID] = log.stateBefore == 0 }
        }
        return firstState.mapValues { words in
            let new = words.values.filter { $0 }.count
            return StudyDayValues(planDone: false, newWords: new, reviewedWords: words.count - new,
                                  gamesFinished: 0)
        }
    }
}

/// Runs of consecutive studied days.
enum StreakRuns {
    static func runs(_ days: Set<DayKey>) -> (latestRunEnd: DayKey?, latestRun: Int, longest: Int) {
        let ordinals = days.map(\.ordinal).sorted()
        guard var previous = ordinals.first else { return (nil, 0, 0) }
        var run = 1
        var longest = 1
        for ordinal in ordinals.dropFirst() {
            run = ordinal == previous + 1 ? run + 1 : 1
            longest = max(longest, run)
            previous = ordinal
        }
        return (DayKey(ordinal: previous), run, longest)
    }
}
