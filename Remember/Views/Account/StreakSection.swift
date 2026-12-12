import SwiftUI

/// Account "Streak" section: current / best streak cards and a month calendar of studied days.
/// All numbers come from `AchievementStore` and `StudyHistoryStore` (via `StreakCalendarMonth`).
struct StreakSection: View {
    @Environment(StudyHistoryStore.self) private var history
    @Environment(AchievementStore.self) private var achievements
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// nil = the current month.
    @State private var shownMonth: DayKey?
    @ScaledMetric(relativeTo: .body) private var cellDiameter: CGFloat = 32
    @ScaledMetric(relativeTo: .body) private var dotSize: CGFloat = 5

    /// Capped so seven cells fit a 375 pt phone at large text sizes.
    private var cellSize: CGFloat { min(cellDiameter, 40) }

    private let calendar = Calendar.autoupdatingCurrent
    private static let swipeDistance: CGFloat = 50

    var body: some View {
        let now = Date.now
        let month = history.month(containing: shownMonth ?? history.today(now: now), now: now)
        VStack(alignment: .leading, spacing: AppSpacing.xs) {
            Text("Streak")
                .font(.footnote.weight(.bold))
                .textCase(.uppercase)
                .tracking(0.6)
                .foregroundStyle(Color.subtleText)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
            statCards(now: now)
            monthCard(month)
        }
    }

    // MARK: Stat cards

    private func statCards(now: Date) -> some View {
        let current = achievements.currentStreak(now: now)
        let best = max(achievements.ledger.longestStreakDays, current)
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: AppSpacing.s))
            : AnyLayout(HStackLayout(spacing: AppSpacing.s))
        return layout {
            statCard(number: current, caption: Self.captionAfterNumber(String(localized: "\(current) days in a row"),
                                                                       number: current),
                     label: String(localized: "Current streak: \(current) days"), id: "streakCurrentCard")
            statCard(number: best, caption: String(localized: "best streak"),
                     label: String(localized: "Best streak: \(best) days"), id: "streakBestCard")
        }
    }

    private func statCard(number: Int, caption: String, label: String, id: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: String(number))
                .font(.title.weight(.bold).monospacedDigit())
                .foregroundStyle(Color.appInk)
            Text(verbatim: caption)
                .font(.footnote)
                .foregroundStyle(Color.subtleText)
        }
        .padding(AppSpacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }

    /// "4 days in a row" -> "days in a row": the plural form depends on the number, the number is drawn big.
    private static func captionAfterNumber(_ text: String, number: Int) -> String {
        let prefix = String(number)
        guard text.hasPrefix(prefix) else { return text }
        let rest = text.dropFirst(prefix.count).trimmingCharacters(in: .whitespacesAndNewlines)
        return rest.isEmpty ? text : rest
    }

    // MARK: Month card

    private func monthCard(_ month: StreakCalendarMonth) -> some View {
        VStack(alignment: .leading, spacing: AppSpacing.s) {
            monthHeader(month)
            VStack(alignment: .leading, spacing: AppSpacing.s) {
                if dynamicTypeSize.isAccessibilitySize {
                    dayList(month)
                } else {
                    weekdayRow
                    grid(month)
                        .contentShape(Rectangle())
                        .simultaneousGesture(swipe(month))
                    if !month.isEmpty { legend }
                }
                if month.isEmpty {
                    Text("Finish today’s plan to mark the day here.")
                        .font(.footnote)
                        .foregroundStyle(Color.subtleText)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                        .accessibilityIdentifier("streakEmptyHint")
                } else if !month.isCurrentMonth {
                    Text("Plan done \(month.planDoneCount) of \(String(localized: "\(month.daysInMonth) days"))")
                        .font(.footnote)
                        .foregroundStyle(Color.subtleText)
                        .accessibilityIdentifier("streakMonthSummary")
                }
            }
            .id(month.month)
            .transition(.opacity)
        }
        .padding(AppSpacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
    }

    private func monthHeader(_ month: StreakCalendarMonth) -> some View {
        HStack(spacing: 0) {
            Text(verbatim: monthTitle(month.month))
                .font(.headline)
                .foregroundStyle(Color.appInk)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("streakMonthTitle")
            navButton(systemName: "chevron.left", label: String(localized: "Previous month"),
                      id: "streakPrevMonth", enabled: month.canGoBack) { step(month, by: -1) }
            navButton(systemName: "chevron.right", label: String(localized: "Next month"),
                      id: "streakNextMonth", enabled: month.canGoForward) { step(month, by: 1) }
        }
    }

    private func navButton(systemName: String, label: String, id: String, enabled: Bool,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .fontWeight(.medium)
                .foregroundStyle(enabled ? Color.appInk : Color.subtleText)
                .frame(minWidth: 44, minHeight: 44)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }

    private func step(_ month: StreakCalendarMonth, by delta: Int) {
        guard delta < 0 ? month.canGoBack : month.canGoForward else { return }
        let target = month.month.addingMonths(delta)
        withAnimation(reduceMotion ? nil : .snappy) {
            let current = history.today(now: .now).firstOfMonth
            shownMonth = target == current ? nil : target
        }
    }

    private func swipe(_ month: StreakCalendarMonth) -> some Gesture {
        DragGesture(minimumDistance: 20).onEnded { value in
            let dx = value.translation.width
            guard abs(dx) > Self.swipeDistance, abs(dx) > abs(value.translation.height) else { return }
            step(month, by: dx > 0 ? -1 : 1)
        }
    }

    // MARK: Grid

    private var weekdayRow: some View {
        let symbols = weekdaySymbols
        return HStack(spacing: AppSpacing.xxs) {
            ForEach(Array(symbols.enumerated()), id: \.offset) { _, symbol in
                Text(verbatim: symbol)
                    .font(.caption2)
                    .foregroundStyle(Color.subtleText)
                    .frame(maxWidth: .infinity)
            }
        }
        .accessibilityHidden(true)
    }

    private var weekdaySymbols: [String] {
        var localized = calendar
        localized.locale = AppLocale.current
        let symbols = localized.veryShortStandaloneWeekdaySymbols
        let first = calendar.firstWeekday - 1
        return Array(symbols[first...] + symbols[..<first])
    }

    private func grid(_ month: StreakCalendarMonth) -> some View {
        var slots: [StreakCalendarMonth.Cell?] = Array(repeating: nil, count: month.leadingBlanks)
        slots += month.cells.map { Optional($0) }
        slots += Array(repeating: nil, count: month.trailingBlanks)
        let weeks = stride(from: 0, to: slots.count, by: 7).map { Array(slots[$0..<$0 + 7]) }
        return Grid(horizontalSpacing: AppSpacing.xxs, verticalSpacing: AppSpacing.xxs) {
            ForEach(Array(weeks.enumerated()), id: \.offset) { _, week in
                GridRow {
                    ForEach(Array(week.enumerated()), id: \.offset) { _, slot in
                        if let cell = slot {
                            dayCell(cell, in: month)
                        } else {
                            Color.clear.frame(height: cellSize)
                        }
                    }
                }
            }
        }
    }

    private func dayCell(_ cell: StreakCalendarMonth.Cell, in month: StreakCalendarMonth) -> some View {
        ZStack {
            if cell.state == .planDone {
                Circle().fill(Color.appAccent)
            }
            if cell.isToday {
                // Today's ring takes the "studied" color instead of the dot until the plan is done.
                Circle().strokeBorder(cell.state == .studied ? Color.appLearning : Color.appAccentStrong, lineWidth: 2)
            }
            Text(verbatim: String(cell.day))
                .font(.subheadline.monospacedDigit())
                .fontWeight(cell.state == .planDone ? .bold : .regular)
                .foregroundStyle(cell.state == .planDone ? Color.appOnAccent
                                 : (cell.isFuture ? Color.subtleText : Color.appInk))
                .opacity(cell.isFuture ? 0.6 : 1)
            if cell.state == .studied && !cell.isToday {
                Circle()
                    .fill(Color.appLearning)
                    .frame(width: dotSize, height: dotSize)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .padding(.bottom, 1)
            }
        }
        .frame(width: cellSize, height: cellSize)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label(for: cell, in: month))
        .accessibilityIdentifier(cell.isToday ? "streakToday" : "streakDay-\(cell.day)")
    }

    private var legend: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: AppSpacing.m) { legendItems }
            VStack(alignment: .leading, spacing: AppSpacing.xxs) { legendItems }
        }
        .font(.caption)
        .foregroundStyle(Color.subtleText)
        .accessibilityHidden(true)
    }

    @ViewBuilder private var legendItems: some View {
        HStack(spacing: AppSpacing.xxs) {
            Circle().fill(Color.appAccent).frame(width: 10, height: 10)
            Text("Plan done")
        }
        HStack(spacing: AppSpacing.xxs) {
            Circle().fill(Color.appLearning).frame(width: dotSize, height: dotSize)
            Text("Studied")
        }
        HStack(spacing: AppSpacing.xxs) {
            Circle().strokeBorder(Color.appAccentStrong, lineWidth: 2).frame(width: 10, height: 10)
            Text("Today")
        }
    }

    // MARK: Accessibility-size list

    @ViewBuilder private func dayList(_ month: StreakCalendarMonth) -> some View {
        if !month.markedDays.isEmpty {
            VStack(alignment: .leading, spacing: AppSpacing.xs) {
                ForEach(month.markedDays, id: \.day) { cell in
                    HStack(alignment: .firstTextBaseline, spacing: AppSpacing.xs) {
                        Text(verbatim: cell.state == .planDone ? "✓" : "•")
                            .accessibilityHidden(true)
                        Text(verbatim: listRow(cell, in: month))
                    }
                    .font(.body)
                    .foregroundStyle(Color.appInk)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(label(for: cell, in: month))
                }
            }
            .accessibilityIdentifier("streakDayList")
        }
    }

    private func listRow(_ cell: StreakCalendarMonth.Cell, in month: StreakCalendarMonth) -> String {
        let date = dateText(cell.day, in: month)
        return cell.state == .planDone ? String(localized: "\(date) — plan done")
            : String(localized: "\(date) — studied")
    }

    // MARK: Text

    private func label(for cell: StreakCalendarMonth.Cell, in month: StreakCalendarMonth) -> String {
        var text = dateText(cell.day, in: month)
        switch cell.state {
        case .planDone: text = String(localized: "\(text), plan done")
        case .studied: text = String(localized: "\(text), studied")
        case .none: break
        }
        if cell.isToday { text = String(localized: "\(text), today") }
        return text
    }

    private func dateText(_ day: Int, in month: StreakCalendarMonth) -> String {
        DayKey(year: month.month.year, month: month.month.month, day: day).date(in: calendar)
            .formatted(style.day().month(.wide))
    }

    private func monthTitle(_ month: DayKey) -> String {
        let text = month.date(in: calendar).formatted(style.month(.wide).year())
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    private var style: Date.FormatStyle {
        Date.FormatStyle(locale: AppLocale.current, calendar: calendar, timeZone: calendar.timeZone)
    }
}
