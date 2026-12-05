import Foundation
import Observation

/// The per-day study history (a calendar of studied days), written from the same events as the
/// streak. All writes are non-throwing for callers: a failure is logged and never blocks practice.
@MainActor
@Observable
final class StudyHistoryStore {
    static let backfillKey = "studyHistory.backfill.v1"

    private(set) var days: [DayKey: StudyDayValues] = [:]

    @ObservationIgnored private let repository: any StudyDayRepository
    @ObservationIgnored private let calendar: Calendar
    @ObservationIgnored private let logger: any AppLogging
    @ObservationIgnored private let changeSignal: LocalChangeSignal?
    @ObservationIgnored private let defaults: UserDefaults

    init(repository: any StudyDayRepository, calendar: Calendar = .autoupdatingCurrent,
         logger: (any AppLogging)? = nil, changeSignal: LocalChangeSignal? = nil,
         defaults: UserDefaults = .standard) {
        self.repository = repository
        self.calendar = calendar
        self.logger = logger ?? NoopAppLogger()
        self.changeSignal = changeSignal
        self.defaults = defaults
        reload()
    }

    var studiedDays: Set<DayKey> { Set(days.keys) }

    var firstDataMonth: DayKey? { days.keys.min()?.firstOfMonth }

    func reload() {
        if let loaded = try? logger.logged("study_history.load", { try repository.loadAll() }) { days = loaded }
    }

    /// Merges today's counters into today's row (the day of `now`). `planDone` and the counters only grow;
    /// a game adds one to `gamesFinished`.
    func recordStudied(now: Date, counts: DailyStudyStore.DayCounts, planDone: Bool, gameFinished: Bool) {
        let key = DayKey(date: now, calendar: calendar)
        let before = days[key]
        let incoming = StudyDayValues(planDone: planDone, newWords: counts.newWords,
                                      reviewedWords: counts.reviewedWords,
                                      gamesFinished: (before?.gamesFinished ?? 0) + (gameFinished ? 1 : 0))
        guard let dirtied = write([key: incoming], now: now) else { return }
        days[key] = (before ?? StudyDayValues()).merged(with: incoming)
        if planDone, before?.planDone != true {
            logger.log(.studyDayPlanDone, [.count: .int(counts.newWords + counts.reviewedWords)])
        }
        if dirtied > 0 { changeSignal?.notify() }
    }

    /// Marks the days of the local review log as studied (never plan done). Runs once per install; safe
    /// to repeat because merging is max / OR. Returns true if it ran (the caller then reconciles the streak).
    @discardableResult
    func backfillIfNeeded(now: Date = .now) -> Bool {
        guard !defaults.bool(forKey: Self.backfillKey) else { return false }
        guard let logs = try? logger.logged("study_history.backfill", { try repository.reviewLogs() }) else {
            return false
        }
        let backfilled = StudyHistoryBackfill.days(from: logs, calendar: calendar)
        guard let dirtied = write(backfilled, now: now) else { return false }
        defaults.set(true, forKey: Self.backfillKey)
        reload()
        logger.log(.studyHistoryBackfilled, [.count: .int(backfilled.count)])
        if dirtied > 0 { changeSignal?.notify() }
        return true
    }

    func month(containing day: DayKey, now: Date) -> StreakCalendarMonth {
        StreakCalendarMonth.make(month: day, days: days, today: DayKey(date: now, calendar: calendar),
                                 firstDataMonth: firstDataMonth, calendar: calendar)
    }

    func today(now: Date) -> DayKey { DayKey(date: now, calendar: calendar) }

    #if DEBUG
    /// UI-test fixtures only: writes days through the same merge path as live recording.
    func seedForUITests(_ values: [DayKey: StudyDayValues], now: Date) {
        _ = write(values, now: now)
        reload()
    }
    #endif

    private func write(_ values: [DayKey: StudyDayValues], now: Date) -> Int? {
        try? logger.logged("study_history.save") { try repository.merge(values, now: now) }
    }
}
