import Foundation
import SwiftData

/// One local calendar day of study (account-wide, not per workspace). `id` is always
/// `StudyDayID.make(day:)`: one row per date on every device. Counters and `planDone` only grow.
@Model
final class StudyDay {
    var id: UUID = UUID()
    /// `yyyy-MM-dd`, the device calendar's local date at record time (never re-keyed).
    var day: String = ""
    var planDone: Bool = false
    var newWords: Int = 0
    var reviewedWords: Int = 0
    var gamesFinished: Int = 0
    var createdAt: Date = Date.now
    var updatedAt: Date? = nil
    var deletedAt: Date? = nil
    // server updated_at of the last synced version; nil = never synced to the linked account;
    // .distantPast = re-link sentinel
    var serverUpdatedAt: Date? = nil

    init(day: String, values: StudyDayValues = StudyDayValues(), createdAt: Date = .now) {
        self.id = StudyDayID.make(day: day)
        self.day = day
        self.planDone = values.planDone
        self.newWords = values.newWords
        self.reviewedWords = values.reviewedWords
        self.gamesFinished = values.gamesFinished
        self.createdAt = createdAt
        self.updatedAt = createdAt
    }
}

extension StudyDay {
    var isActive: Bool { deletedAt == nil }
    var lastModifiedAt: Date { updatedAt ?? createdAt }
    var isSyncDirty: Bool { serverUpdatedAt != lastModifiedAt }

    var values: StudyDayValues {
        StudyDayValues(planDone: planDone, newWords: newWords, reviewedWords: reviewedWords,
                       gamesFinished: gamesFinished)
    }

    func apply(_ values: StudyDayValues) {
        planDone = values.planDone
        newWords = values.newWords
        reviewedWords = values.reviewedWords
        gamesFinished = values.gamesFinished
    }
}
