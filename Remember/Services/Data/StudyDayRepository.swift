import Foundation
import SwiftData

/// Storage of the per-day study history. Live recording and the log backfill share `merge`.
@MainActor
protocol StudyDayRepository: AnyObject {
    /// Active (not soft-deleted) days.
    func loadAll() throws -> [DayKey: StudyDayValues]
    /// Merges values into the day rows (OR / max), creating missing rows. Only a row whose values
    /// changed (or a revived tombstone) becomes dirty. Returns how many rows were dirtied.
    func merge(_ values: [DayKey: StudyDayValues], now: Date) throws -> Int
    func reviewLogs() throws -> [(wordID: UUID, reviewedAt: Date, stateBefore: Int)]
}

@MainActor
final class SwiftDataStudyDayRepository: StudyDayRepository {
    private let container: ModelContainer
    private static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }()

    init(container: ModelContainer) {
        self.container = container
    }

    func loadAll() throws -> [DayKey: StudyDayValues] {
        var result: [DayKey: StudyDayValues] = [:]
        for row in try container.mainContext.fetch(FetchDescriptor<StudyDay>()) where row.isActive {
            if let key = DayKey(string: row.day) { result[key] = row.values }
        }
        return result
    }

    func merge(_ values: [DayKey: StudyDayValues], now: Date) throws -> Int {
        guard !values.isEmpty else { return 0 }
        let context = container.mainContext
        let names = values.keys.map(\.string)
        var rows: [String: StudyDay] = [:]
        for row in try context.fetch(FetchDescriptor<StudyDay>(predicate: #Predicate { names.contains($0.day) }))
        where rows[row.day] == nil { rows[row.day] = row }
        var dirtied = 0
        for (key, incoming) in values {
            let name = key.string
            if let row = rows[name] {
                let merged = row.values.merged(with: incoming)
                guard merged != row.values || !row.isActive else { continue }
                row.apply(merged)
                row.deletedAt = nil
                row.updatedAt = now
                dirtied += 1
            } else {
                // A backfilled past day is created on that day (UTC midnight); a live row, now.
                let created = StudyDay(day: name, values: incoming, createdAt: min(now, key.date(in: Self.utc)))
                created.updatedAt = now
                context.insert(created)
                dirtied += 1
            }
        }
        guard dirtied > 0 else { return 0 }
        do {
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
        return dirtied
    }

    func reviewLogs() throws -> [(wordID: UUID, reviewedAt: Date, stateBefore: Int)] {
        try container.mainContext.fetch(FetchDescriptor<ReviewLogEntry>())
            .map { ($0.wordID, $0.reviewedAt, $0.stateBefore) }
    }
}
