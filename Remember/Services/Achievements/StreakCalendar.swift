import Foundation

/// One month of the streak calendar, computed from stored study days. Pure: the view only draws it.
struct StreakCalendarMonth: Equatable {
    enum State: Equatable { case planDone, studied, none }

    struct Cell: Equatable {
        let day: Int
        let state: State
        let isToday: Bool
        let isFuture: Bool
    }

    let month: DayKey
    let leadingBlanks: Int
    let daysInMonth: Int
    let cells: [Cell]
    let isCurrentMonth: Bool
    let canGoBack: Bool
    let canGoForward: Bool
    /// No study day recorded at all.
    let isEmpty: Bool

    var planDoneCount: Int { cells.filter { $0.state == .planDone }.count }
    var markedDays: [Cell] { cells.filter { $0.state != .none } }
    var trailingBlanks: Int { (7 - (leadingBlanks + daysInMonth) % 7) % 7 }

    /// `month` is normalised to the first day of its month.
    static func make(month: DayKey, days: [DayKey: StudyDayValues], today: DayKey, firstDataMonth: DayKey?,
                     calendar: Calendar) -> StreakCalendarMonth {
        let first = month.firstOfMonth
        let count = first.daysInMonth
        let currentMonth = today.firstOfMonth
        let cells = (1...count).map { day -> Cell in
            let key = DayKey(year: first.year, month: first.month, day: day)
            let values = days[key]
            let state: State = values?.planDone == true ? .planDone : (values != nil ? .studied : .none)
            return Cell(day: day, state: state, isToday: key == today, isFuture: key > today)
        }
        return StreakCalendarMonth(
            month: first, leadingBlanks: (first.weekday - calendar.firstWeekday + 7) % 7, daysInMonth: count,
            cells: cells, isCurrentMonth: first == currentMonth,
            canGoBack: firstDataMonth.map { first > $0.firstOfMonth } ?? false,
            canGoForward: first < currentMonth, isEmpty: days.isEmpty)
    }
}
