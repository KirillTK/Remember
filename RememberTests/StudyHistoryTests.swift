import XCTest
@testable import Remember

/// Pure study-history logic: day keys and boundaries, value merging, runs, the month grid and the
/// ledger's reconcile from history.
final class StudyHistoryTests: XCTestCase {
    private func calendar(_ zone: String, firstWeekday: Int = 1) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone)!
        calendar.firstWeekday = firstWeekday
        return calendar
    }

    private var warsaw: Calendar { calendar("Europe/Warsaw") }

    private func date(_ calendar: Calendar, _ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12,
                      _ minute: Int = 0, _ second: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute,
                                           second: second))!
    }

    private func key(_ year: Int, _ month: Int, _ day: Int) -> DayKey { DayKey(year: year, month: month, day: day) }

    // MARK: DayKey

    func testMidnightSeparatesDaysInTheDeviceTimeZone() {
        let before = DayKey(date: date(warsaw, 2026, 12, 4, 23, 59, 59), calendar: warsaw)
        let after = DayKey(date: date(warsaw, 2026, 12, 5, 0, 0, 0), calendar: warsaw)
        XCTAssertEqual(before, key(2026, 12, 4))
        XCTAssertEqual(after, key(2026, 12, 5))
        XCTAssertEqual(before.string, "2026-12-04")
    }

    func testDSTDaysMapToOneKeyEach() {
        // Europe/Warsaw: 23-hour day on 2026-03-29, 25-hour day on 2026-10-25.
        for (month, day) in [(3, 29), (10, 25)] {
            let start = warsaw.startOfDay(for: date(warsaw, 2026, month, day))
            let next = warsaw.startOfDay(for: date(warsaw, 2026, month, day + 1))
            let hours = Int(next.timeIntervalSince(start) / 3600)
            XCTAssertEqual(hours, month == 3 ? 23 : 25)
            let expected = key(2026, month, day)
            for offset in stride(from: 0.0, to: next.timeIntervalSince(start), by: 1800) {
                XCTAssertEqual(DayKey(date: start.addingTimeInterval(offset), calendar: warsaw), expected,
                               "\(month)/\(day) +\(offset)")
            }
            XCTAssertEqual(DayKey(date: next, calendar: warsaw), key(2026, month, day + 1))
            XCTAssertEqual(expected.date(in: warsaw), start)
        }
    }

    func testSameInstantIsDifferentDaysInDifferentZones() {
        let instant = Date(timeIntervalSince1970: 1_796_423_400) // 2026-12-04 22:30 UTC
        XCTAssertEqual(DayKey(date: instant, calendar: calendar("UTC")), key(2026, 12, 4))
        XCTAssertEqual(DayKey(date: instant, calendar: calendar("Asia/Tokyo")), key(2026, 12, 5))
    }

    func testNonGregorianDeviceCalendarStillKeysByGregorianDate() {
        var buddhist = Calendar(identifier: .buddhist)
        buddhist.timeZone = TimeZone(identifier: "Europe/Warsaw")!
        XCTAssertEqual(DayKey(date: date(warsaw, 2026, 12, 5), calendar: buddhist), key(2026, 12, 5))
        XCTAssertEqual(key(2026, 12, 5).date(in: buddhist), warsaw.startOfDay(for: date(warsaw, 2026, 12, 5)))
    }

    func testStringRoundTripAndValidation() {
        for text in ["2026-12-05", "2028-02-29", "2020-01-01", "2099-12-31"] {
            XCTAssertEqual(DayKey(string: text)?.string, text)
        }
        for text in ["2026-02-30", "2026-02-29", "x", "", "2026-13-01", "2026-00-10", "2026-1-01", "2026-12-5",
                     "2026/12/05", "2026-12-05 ", "20261205", "2026-12-0٥"] {
            XCTAssertNil(DayKey(string: text), text)
        }
    }

    func testIntegerCalendarMath() {
        XCTAssertEqual(key(1970, 1, 1).ordinal, 0)
        XCTAssertEqual(key(2026, 12, 31).adding(days: 1), key(2027, 1, 1))
        XCTAssertEqual(key(2028, 2, 28).adding(days: 1), key(2028, 2, 29))
        XCTAssertEqual(key(2027, 3, 1).adding(days: -1), key(2027, 2, 28))
        XCTAssertEqual(key(2026, 12, 5).weekday, 7)
        XCTAssertEqual(key(2026, 12, 6).weekday, 1)
        XCTAssertEqual(key(2026, 12, 5).addingMonths(1), key(2027, 1, 1))
        XCTAssertEqual(key(2026, 1, 20).addingMonths(-1), key(2025, 12, 1))
        XCTAssertEqual(key(2028, 2, 1).daysInMonth, 29)
        XCTAssertEqual(key(2027, 2, 1).daysInMonth, 28)
        XCTAssertLessThan(key(2026, 11, 30), key(2026, 12, 1))
    }

    // MARK: Values and runs

    func testValuesMergeIsOrMaxCommutativeAndIdempotent() {
        let a = StudyDayValues(planDone: true, newWords: 5, reviewedWords: 1, gamesFinished: 0)
        let b = StudyDayValues(planDone: false, newWords: 2, reviewedWords: 7, gamesFinished: 3)
        let merged = a.merged(with: b)
        XCTAssertEqual(merged, StudyDayValues(planDone: true, newWords: 5, reviewedWords: 7, gamesFinished: 3))
        XCTAssertEqual(b.merged(with: a), merged)
        XCTAssertEqual(merged.merged(with: a), merged)
        XCTAssertEqual(merged.merged(with: merged), merged)
    }

    func testRunsFindTheLatestAndLongestRun() {
        XCTAssertEqual(StreakRuns.runs([]).latestRun, 0)
        XCTAssertNil(StreakRuns.runs([]).latestRunEnd)
        let days: Set<DayKey> = [key(2026, 12, 28), key(2026, 12, 29), key(2026, 12, 30), key(2026, 12, 31),
                                 key(2027, 1, 1), key(2027, 1, 5), key(2027, 1, 6)]
        let runs = StreakRuns.runs(days)
        XCTAssertEqual(runs.latestRunEnd, key(2027, 1, 6))
        XCTAssertEqual(runs.latestRun, 2)
        XCTAssertEqual(runs.longest, 5)
    }

    // MARK: Month grid

    private func month(_ month: DayKey, days: [DayKey: StudyDayValues] = [:], today: DayKey,
                       first: DayKey? = nil, firstWeekday: Int = 1) -> StreakCalendarMonth {
        StreakCalendarMonth.make(month: month, days: days, today: today, firstDataMonth: first,
                                 calendar: calendar("Europe/Warsaw", firstWeekday: firstWeekday))
    }

    func testLeadingBlanksFollowTheFirstWeekday() {
        // 1 December 2026 is a Tuesday.
        let today = key(2026, 12, 5)
        XCTAssertEqual(month(key(2026, 12, 1), today: today, firstWeekday: 2).leadingBlanks, 1)
        XCTAssertEqual(month(key(2026, 12, 1), today: today, firstWeekday: 1).leadingBlanks, 2)
        XCTAssertEqual(month(key(2026, 12, 9), today: today).month, key(2026, 12, 1), "normalised to day 1")
        let grid = month(key(2026, 12, 1), today: today, firstWeekday: 2)
        XCTAssertEqual((grid.leadingBlanks + grid.daysInMonth + grid.trailingBlanks) % 7, 0)
    }

    func testFebruaryLengthsIncludingLeapYear() {
        let today = key(2030, 1, 1)
        XCTAssertEqual(month(key(2028, 2, 1), today: today).daysInMonth, 29)
        XCTAssertEqual(month(key(2028, 2, 1), today: today).cells.count, 29)
        XCTAssertEqual(month(key(2027, 2, 1), today: today).daysInMonth, 28)
    }

    func testTodayFutureAndStateFlags() {
        let today = key(2026, 12, 5)
        let days: [DayKey: StudyDayValues] = [
            key(2026, 12, 3): StudyDayValues(planDone: false, newWords: 1),
            key(2026, 12, 4): StudyDayValues(planDone: true, newWords: 4, reviewedWords: 2),
            key(2026, 12, 5): StudyDayValues(planDone: true)]
        let grid = month(key(2026, 12, 1), days: days, today: today, first: key(2026, 12, 1))
        XCTAssertEqual(grid.cells[2].state, .studied)
        XCTAssertEqual(grid.cells[3].state, .planDone, "plan done wins over studied")
        XCTAssertEqual(grid.cells[4].isToday, true)
        XCTAssertEqual(grid.cells.filter(\.isToday).count, 1)
        XCTAssertEqual(grid.cells[5].isFuture, true)
        XCTAssertEqual(grid.cells[3].isFuture, false)
        XCTAssertEqual(grid.cells[4].isFuture, false)
        XCTAssertEqual(grid.planDoneCount, 2)
        XCTAssertEqual(grid.markedDays.map(\.day), [3, 4, 5])
        XCTAssertTrue(grid.isCurrentMonth)
    }

    func testNavigationBounds() {
        let today = key(2026, 12, 5)
        let days = [key(2026, 10, 3): StudyDayValues(planDone: true)]
        let current = month(key(2026, 12, 1), days: days, today: today, first: key(2026, 10, 1))
        XCTAssertTrue(current.canGoBack)
        XCTAssertFalse(current.canGoForward)
        let november = month(key(2026, 11, 1), days: days, today: today, first: key(2026, 10, 1))
        XCTAssertTrue(november.canGoBack)
        XCTAssertTrue(november.canGoForward)
        XCTAssertFalse(november.isCurrentMonth)
        let first = month(key(2026, 10, 1), days: days, today: today, first: key(2026, 10, 1))
        XCTAssertFalse(first.canGoBack)
        XCTAssertTrue(first.canGoForward)
        XCTAssertEqual(first.planDoneCount, 1)
        let empty = month(key(2026, 12, 1), today: today)
        XCTAssertTrue(empty.isEmpty)
        XCTAssertFalse(empty.canGoBack)
        XCTAssertFalse(empty.canGoForward)
        XCTAssertTrue(empty.markedDays.isEmpty)
        XCTAssertTrue(empty.cells[4].isToday)
    }

    // MARK: Ledger reconcile

    private func ledger(current: Int, longest: Int, last: DayKey?, in calendar: Calendar) -> AchievementLedger {
        var ledger = AchievementLedger()
        ledger.currentStreakDays = current
        ledger.longestStreakDays = longest
        ledger.lastStudyDay = last?.date(in: calendar)
        return ledger
    }

    func testReconcileRaisesAnEmptyLedgerFromALiveRun() {
        var ledger = AchievementLedger()
        let days: Set<DayKey> = [key(2026, 12, 1), key(2026, 12, 2), key(2026, 12, 3), key(2026, 12, 4),
                                 key(2026, 11, 20), key(2026, 11, 21)]
        ledger.reconcile(studiedDays: days, now: date(warsaw, 2026, 12, 5), calendar: warsaw)
        XCTAssertEqual(ledger.currentStreakDays, 4)
        XCTAssertEqual(ledger.longestStreakDays, 4)
        XCTAssertEqual(ledger.lastStudyDay, key(2026, 12, 4).date(in: warsaw))
        XCTAssertEqual(ledger.currentStreak(now: date(warsaw, 2026, 12, 5), calendar: warsaw), 4)
    }

    func testReconcileKeepsAnEndedRunOutOfTheCurrentStreakButRaisesBest() {
        var ledger = AchievementLedger()
        ledger.reconcile(studiedDays: [key(2026, 11, 1), key(2026, 11, 2), key(2026, 11, 3)],
                         now: date(warsaw, 2026, 12, 5), calendar: warsaw)
        XCTAssertEqual(ledger.currentStreakDays, 0)
        XCTAssertNil(ledger.lastStudyDay)
        XCTAssertEqual(ledger.longestStreakDays, 3)
    }

    func testReconcileNeverLowersAndIsIdempotent() {
        let now = date(warsaw, 2026, 12, 5)
        var high = ledger(current: 9, longest: 20, last: key(2026, 12, 5), in: warsaw)
        let before = high
        high.reconcile(studiedDays: [key(2026, 12, 4), key(2026, 12, 5)], now: now, calendar: warsaw)
        XCTAssertEqual(high, before)
        var low = ledger(current: 1, longest: 1, last: key(2026, 12, 5), in: warsaw)
        let days: Set<DayKey> = [key(2026, 12, 3), key(2026, 12, 4), key(2026, 12, 5)]
        low.reconcile(studiedDays: days, now: now, calendar: warsaw)
        XCTAssertEqual(low.currentStreakDays, 3)
        let once = low
        low.reconcile(studiedDays: days, now: now, calendar: warsaw)
        XCTAssertEqual(low, once)
    }

    func testReconcileExtendsALedgerThatMissedTheLatestDay() {
        // Another device studied today: the local ledger ended yesterday with a streak of 5.
        var ledger = ledger(current: 5, longest: 5, last: key(2026, 12, 4), in: warsaw)
        ledger.reconcile(studiedDays: [key(2026, 12, 4), key(2026, 12, 5)], now: date(warsaw, 2026, 12, 5),
                         calendar: warsaw)
        XCTAssertEqual(ledger.currentStreakDays, 6)
        XCTAssertEqual(ledger.lastStudyDay, key(2026, 12, 5).date(in: warsaw))
    }
}
