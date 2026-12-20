import Foundation
import Supabase

// Rows of public.words / public.folders (supabase/migrations) as they arrive from the server.
// Server data is untrusted: decode into these DTOs, then validate before anything touches
// SwiftData. SyncEngine (via SupabaseSyncRemote) is the caller; the Upsert DTOs below are the
// outgoing rows, which are validated with the same rules before they are sent.

/// Decodes with PostgREST's own decoder (the one `execute().value` uses), so the DTOs are
/// tested against the server's real timestamp format.
enum RemoteRecordDecoder {
    static func workspaces(from data: Data) throws -> [RemoteWorkspaceRecord] {
        try PostgrestClient.Configuration.jsonDecoder.decode([RemoteWorkspaceRecord].self, from: data)
    }

    static func memberships(from data: Data) throws -> [RemoteMembershipRecord] {
        try PostgrestClient.Configuration.jsonDecoder.decode([RemoteMembershipRecord].self, from: data)
    }

    static func words(from data: Data) throws -> [RemoteWordRecord] {
        try PostgrestClient.Configuration.jsonDecoder.decode([RemoteWordRecord].self, from: data)
    }

    static func folders(from data: Data) throws -> [RemoteFolderRecord] {
        try PostgrestClient.Configuration.jsonDecoder.decode([RemoteFolderRecord].self, from: data)
    }

    static func studyDays(from data: Data) throws -> [RemoteStudyDayRecord] {
        try PostgrestClient.Configuration.jsonDecoder.decode([RemoteStudyDayRecord].self, from: data)
    }
}

/// The `shared-folder` function response (a snapshot of public.shared_folders, no user id).
struct RemoteSharedFolderRecord: Decodable, Equatable, Sendable {
    struct Word: Decodable, Equatable, Sendable {
        let term: String
        let translation: String
        var side: String? = nil
        var topic: String? = nil
    }

    let name: String
    let termLanguage: String
    let translationLanguage: String
    let words: [Word]

    enum CodingKeys: String, CodingKey {
        case name, words
        case termLanguage = "term_language"
        case translationLanguage = "translation_language"
    }

    static func decode(from data: Data) throws -> RemoteSharedFolderRecord {
        try JSONDecoder().decode(RemoteSharedFolderRecord.self, from: data)
    }
}

/// One study day (`public.study_days`). Its id is `StudyDayID.make(day:)`; `day` stays a string until validated.
struct RemoteStudyDayRecord: Decodable, Equatable, Sendable {
    let id: UUID
    let userID: UUID
    let day: String
    let planDone: Bool
    let newWords: Int
    let reviewedWords: Int
    let gamesFinished: Int
    let createdAt: Date
    let updatedAt: Date
    let deletedAt: Date?

    enum CodingKeys: String, CodingKey {
        case id
        case userID = "user_id"
        case day
        case planDone = "plan_done"
        case newWords = "new_words"
        case reviewedWords = "reviewed_words"
        case gamesFinished = "games_finished"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case deletedAt = "deleted_at"
    }
}

/// A study day that passed validation.
struct ValidatedRemoteStudyDay: Equatable, Sendable {
    let id: UUID
    let day: DayKey
    let values: StudyDayValues
    let createdAt: Date
    let updatedAt: Date
    let deletedAt: Date?
}

/// A workspace (language pair). Its id is the uuid v5 of `term_language>translation_language`.
struct RemoteWorkspaceRecord: Decodable, Equatable, Sendable {
    let id: UUID
    let userID: UUID
    let termLanguage: String
    let translationLanguage: String
    let sortOrder: Int
    let createdAt: Date
    let updatedAt: Date
    let deletedAt: Date?
    /// Daily new-word goal in minutes; a missing key or null = no plan.
    var dailyMinutes: Int? = nil
    /// Preferred catalog topics. Decoded as optional elements so one bad row (a NULL element) never
    /// fails the decode of the whole page; a missing key or null = no preference. Validated later.
    var catalogTopics: [String?]? = nil

    enum CodingKeys: String, CodingKey {
        case id
        case userID = "user_id"
        case termLanguage = "term_language"
        case translationLanguage = "translation_language"
        case sortOrder = "sort_order"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case deletedAt = "deleted_at"
        case dailyMinutes = "daily_minutes"
        case catalogTopics = "catalog_topics"
    }
}

/// A word: `term` in the studied language of its workspace and its `translation`. `enteredSide` is
/// the side the user typed (`term` or `translation`); the languages live in the workspace.
struct RemoteWordRecord: Decodable, Equatable, Sendable {
    let id: UUID
    let userID: UUID
    let workspaceID: UUID
    let term: String
    let translation: String
    let enteredSide: String
    /// Stable category id (`WordCategory.stableID`), not the localized title.
    let category: String
    let createdAt: Date
    let updatedAt: Date
    let deletedAt: Date?
    let easeFactor: Double
    let intervalDays: Double
    let repetitions: Int
    let dueDate: Date
    let lastReviewGrade: String?
    let knowledgeTier: Int?
    let consecutiveSoftMisses: Int
    /// Absent on rows from before the `lapse_count` column; read as 0.
    var lapseCount: Int? = nil
    /// Word-game quarter steps and their base tier; absent on rows from before the migration.
    var gameTierQuarters: Int? = nil
    var gameTierBase: Int? = nil
    /// FSRS memory; null until a device reviews the word after the FSRS migration.
    var fsrsState: Int? = nil
    var fsrsStability: Double? = nil
    var fsrsDifficulty: Double? = nil
    var fsrsLearningStep: Int? = nil
    var fsrsLastReview: Date? = nil
    /// Concept id of the catalog entry the word came from; null = a user word.
    var catalogEntryID: String? = nil

    enum CodingKeys: String, CodingKey {
        case id, term, translation, category, repetitions
        case userID = "user_id"
        case workspaceID = "workspace_id"
        case enteredSide = "entered_side"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case deletedAt = "deleted_at"
        case easeFactor = "ease_factor"
        case intervalDays = "interval_days"
        case dueDate = "due_date"
        case lastReviewGrade = "last_review_grade"
        case knowledgeTier = "knowledge_tier"
        case consecutiveSoftMisses = "consecutive_soft_misses"
        case lapseCount = "lapse_count"
        case gameTierQuarters = "game_tier_quarters"
        case gameTierBase = "game_tier_base"
        case fsrsState = "fsrs_state"
        case fsrsStability = "fsrs_stability"
        case fsrsDifficulty = "fsrs_difficulty"
        case fsrsLearningStep = "fsrs_learning_step"
        case fsrsLastReview = "fsrs_last_review"
        case catalogEntryID = "catalog_entry_id"
    }
}

/// A word <-> folder membership (`word_folders`); keyed by `(word_id, folder_id)`.
struct RemoteMembershipRecord: Decodable, Equatable, Sendable {
    let userID: UUID
    let workspaceID: UUID
    let wordID: UUID
    let folderID: UUID
    let createdAt: Date
    let updatedAt: Date
    let deletedAt: Date?

    enum CodingKeys: String, CodingKey {
        case userID = "user_id"
        case workspaceID = "workspace_id"
        case wordID = "word_id"
        case folderID = "folder_id"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case deletedAt = "deleted_at"
    }
}

struct RemoteFolderRecord: Decodable, Equatable, Sendable {
    let id: UUID
    let userID: UUID
    let workspaceID: UUID
    let name: String
    let sortOrder: Int
    let createdAt: Date
    let updatedAt: Date
    let deletedAt: Date?
    /// `<level>.<topic>` of an auto set folder; null = a user folder.
    var catalogSet: String? = nil

    enum CodingKeys: String, CodingKey {
        case id, name
        case userID = "user_id"
        case workspaceID = "workspace_id"
        case sortOrder = "sort_order"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case deletedAt = "deleted_at"
        case catalogSet = "catalog_set"
    }
}

/// A workspace that passed validation.
struct ValidatedRemoteWorkspace: Equatable, Sendable {
    let id: UUID
    let termLanguage: String
    let translationLanguage: String
    let sortOrder: Int
    let createdAt: Date
    let updatedAt: Date
    let deletedAt: Date?
    let dailyMinutes: Int?
    /// Valid, deduplicated topic ids in server order (unknown well-formed ids kept verbatim).
    var catalogTopicIDs: [String] = []
}

/// A word that passed validation; only this type may feed a merge into SwiftData.
struct ValidatedRemoteWord: Equatable, Sendable {
    let id: UUID
    let workspaceID: UUID
    let term: String
    let translation: String
    let enteredSide: WordSide
    let category: WordCategory
    let createdAt: Date
    let updatedAt: Date
    let deletedAt: Date?
    let easeFactor: Double
    let intervalDays: Double
    let repetitions: Int
    let dueDate: Date
    let lastReviewGrade: ReviewGrade?
    let knowledgeTier: Int?
    let consecutiveSoftMisses: Int
    var lapseCount: Int = 0
    var gameTierQuarters: Int = 0
    var gameTierBase: Int? = nil
    /// The FSRS memory when the row carries a complete, valid block; nil = derive from SM-2.
    var fsrs: FSRSMemory? = nil
    var catalogEntryID: String? = nil
}

struct ValidatedRemoteFolder: Equatable, Sendable {
    let id: UUID
    let workspaceID: UUID
    let name: String
    let sortOrder: Int
    let createdAt: Date
    let updatedAt: Date
    let deletedAt: Date?
    /// Raw `<level>.<topic>` of an auto set folder; nil for a user folder.
    var catalogSet: String? = nil
}

struct ValidatedRemoteMembership: Equatable, Sendable {
    let workspaceID: UUID
    let wordID: UUID
    let folderID: UUID
    let createdAt: Date
    let updatedAt: Date
    let deletedAt: Date?

    /// The client-only identity (`MembershipID`): held ids, acks, de-duplication.
    var id: UUID { MembershipID.make(wordID: wordID, folderID: folderID) }
}

/// What the device knows when a pulled row is validated: ids of the local rows in any state with
/// the workspace each belongs to. Rows skipped (held) this cycle are not in the sets.
struct KnownRemoteIDs: Equatable, Sendable {
    var workspaceIDs: Set<UUID> = []
    /// word uuid -> workspace id
    var words: [UUID: UUID] = [:]
    /// folder id -> workspace id
    var folders: [UUID: UUID] = [:]
}

enum RemoteRecordError: Error, Equatable {
    case invalidID
    case foreignOwner
    case invalidText
    case invalidLanguage
    /// Well-formed pair this app version cannot show yet (a future language): skip, keep locally.
    case unsupportedLanguage
    /// Not the server's category id shape.
    case invalidCategory
    /// Well-formed category id added by a newer app version: skip, keep locally. Mapping it to
    /// `.other` would let this client write `other` back over the newer client's category.
    case unsupportedCategory
    /// `daily_minutes` outside `DailyPlan.minuteOptions`: skip, keep locally. Mapping it to nil would let
    /// this client write null back over a newer client's plan.
    case invalidPlan
    /// The workspace is not known on this device (yet): held until it arrives.
    case unknownWorkspace
    /// `entered_side` is neither `term` nor `translation`.
    case invalidSide
    /// A membership whose word or folder is not known in that workspace.
    case unknownReference
    case invalidDate
    case invalidSchedule
    /// `catalog_entry_id` is not a concept id shape.
    case invalidCatalogEntry
}

/// Validates untrusted server rows. Mirrors the server CHECK constraints and adds the checks
/// only the client can do (owner, known folders, clock plausibility).
enum RemoteRecordValidator {
    static let maxTextLength = 500
    static let maxFolderNameLength = 200
    /// Tolerated device/server clock difference for "not in the future" checks. `updated_at` is
    /// often server time, so a slow device clock must not reject fresh rows; a day still stops
    /// far-future timestamps that would win last-write-wins forever (server time: Gap B).
    static let allowedClockSkew: TimeInterval = 24 * 60 * 60
    /// Earliest plausible timestamp (2020-01-01T00:00:00Z); the app did not exist before.
    static let earliestDate = Date(timeIntervalSince1970: 1_577_836_800)
    // Same bounds as SRSEngine, so every locally produced schedule passes.
    static let maxIntervalDays = SRSEngine.maxIntervalDays
    static let maxEaseFactor = SRSEngine.maxEaseFactor
    /// Plausibility bound for `lapse_count` (a counter that only grows by one per forgotten review).
    static let maxLapseCount = 10_000

    static func validate(_ record: RemoteWorkspaceRecord, ownerID: UUID, now: Date) throws -> ValidatedRemoteWorkspace {
        try validateIdentity(id: record.id, userID: record.userID, ownerID: ownerID)
        guard isLanguageCode(record.termLanguage), isLanguageCode(record.translationLanguage),
              record.termLanguage != record.translationLanguage else {
            throw RemoteRecordError.invalidLanguage
        }
        guard record.id == WorkspaceID.make(term: record.termLanguage, translation: record.translationLanguage) else {
            throw RemoteRecordError.invalidID
        }
        guard LanguageCodes.isSupported(record.termLanguage), LanguageCodes.isSupported(record.translationLanguage) else {
            throw RemoteRecordError.unsupportedLanguage
        }
        try validateTimestamps(createdAt: record.createdAt, updatedAt: record.updatedAt,
                               deletedAt: record.deletedAt, now: now)
        if let minutes = record.dailyMinutes, !DailyPlan.isAllowed(minutes) { throw RemoteRecordError.invalidPlan }
        return ValidatedRemoteWorkspace(id: record.id, termLanguage: record.termLanguage,
                                        translationLanguage: record.translationLanguage,
                                        sortOrder: record.sortOrder, createdAt: record.createdAt,
                                        updatedAt: record.updatedAt, deletedAt: record.deletedAt,
                                        dailyMinutes: record.dailyMinutes,
                                        catalogTopicIDs: try validTopicIDs(record.catalogTopics))
    }

    /// SQL CHECK ranges of `public.study_days` counters.
    static let maxStudyWords = 100_000
    static let maxStudyGames = 10_000
    /// `public.study_days.day >= '2020-01-01'`.
    static let earliestStudyDay = DayKey(year: 2020, month: 1, day: 1)

    static func validate(_ record: RemoteStudyDayRecord, ownerID: UUID, now: Date) throws -> ValidatedRemoteStudyDay {
        try validateIdentity(id: record.id, userID: record.userID, ownerID: ownerID)
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        // The device's local date is at most one day ahead of UTC; a day further ahead is a wrong clock.
        guard let day = DayKey(string: record.day), day >= earliestStudyDay,
              day <= DayKey(date: now, calendar: utc).adding(days: 2) else { throw RemoteRecordError.invalidDate }
        guard record.id == StudyDayID.make(day: record.day) else { throw RemoteRecordError.invalidID }
        guard (0...maxStudyWords).contains(record.newWords), (0...maxStudyWords).contains(record.reviewedWords),
              (0...maxStudyGames).contains(record.gamesFinished) else { throw RemoteRecordError.invalidPlan }
        try validateTimestamps(createdAt: record.createdAt, updatedAt: record.updatedAt,
                               deletedAt: record.deletedAt, now: now)
        return ValidatedRemoteStudyDay(
            id: record.id, day: day,
            values: StudyDayValues(planDone: record.planDone, newWords: record.newWords,
                                   reviewedWords: record.reviewedWords, gamesFinished: record.gamesFinished),
            createdAt: record.createdAt, updatedAt: record.updatedAt, deletedAt: record.deletedAt)
    }

    static let maxCatalogTopics = 16

    /// Missing or null = none. A NULL element, more than 16 items or a malformed id rejects the row
    /// (`.invalidPlan`: skipped, kept locally). Well-formed ids this build does not know are kept
    /// verbatim: mapping them away would write the loss back over a newer client's choice.
    static func validTopicIDs(_ topics: [String?]?) throws -> [String] {
        guard let topics else { return [] }
        guard topics.count <= maxCatalogTopics else { throw RemoteRecordError.invalidPlan }
        var result: [String] = []
        for topic in topics {
            guard let topic, isCategoryID(topic) else { throw RemoteRecordError.invalidPlan }
            if !result.contains(topic) { result.append(topic) }
        }
        return result
    }

    static func validate(_ record: RemoteWordRecord, ownerID: UUID, known: KnownRemoteIDs,
                         now: Date) throws -> ValidatedRemoteWord {
        try validateIdentity(id: record.id, userID: record.userID, ownerID: ownerID)
        let term = try validText(record.term, maxLength: maxTextLength)
        let translation = try validText(record.translation, maxLength: maxTextLength)
        guard known.workspaceIDs.contains(record.workspaceID) else { throw RemoteRecordError.unknownWorkspace }
        guard let enteredSide = WordSide(rawValue: record.enteredSide) else { throw RemoteRecordError.invalidSide }
        try validateTimestamps(createdAt: record.createdAt, updatedAt: record.updatedAt,
                               deletedAt: record.deletedAt, now: now)

        // A due date is set at review time, which is at or before `max(now, updatedAt)`
        // (+ allowed clock skew): `updated_at` is server time, so a slow device clock must not
        // reject fresh rows from other devices.
        let latestDueDate = max(now, record.updatedAt)
            .addingTimeInterval(maxIntervalDays * 86_400 + allowedClockSkew)
        guard record.easeFactor.isFinite, (SRSEngine.minEaseFactor...maxEaseFactor).contains(record.easeFactor),
              record.intervalDays.isFinite, (0...maxIntervalDays).contains(record.intervalDays),
              record.repetitions >= 0, record.consecutiveSoftMisses >= 0, (0...maxLapseCount).contains(record.lapseCount ?? 0),
              record.dueDate >= earliestDate, record.dueDate <= latestDueDate else {
            throw RemoteRecordError.invalidSchedule
        }
        let tierRange = KnowledgeProgressService.minimumTier...KnowledgeProgressService.maximumTier
        if let tier = record.knowledgeTier, !tierRange.contains(tier) {
            throw RemoteRecordError.invalidSchedule
        }
        var grade: ReviewGrade?
        if let rawGrade = record.lastReviewGrade {
            guard let parsed = ReviewGrade(rawValue: rawGrade) else { throw RemoteRecordError.invalidSchedule }
            grade = parsed
        }

        guard isCategoryID(record.category) else { throw RemoteRecordError.invalidCategory }
        guard let category = WordCategory(stableID: record.category) else {
            throw RemoteRecordError.unsupportedCategory
        }
        // An id this build does not know is accepted: the catalog may be newer than the app.
        if let catalogEntryID = record.catalogEntryID, !CatalogLoader.isValidID(catalogEntryID) {
            throw RemoteRecordError.invalidCatalogEntry
        }

        let gameTier = validGameTier(quarters: record.gameTierQuarters, base: record.gameTierBase)

        return ValidatedRemoteWord(
            id: record.id, workspaceID: record.workspaceID, term: term, translation: translation,
            enteredSide: enteredSide, category: category,
            createdAt: record.createdAt, updatedAt: record.updatedAt, deletedAt: record.deletedAt,
            easeFactor: record.easeFactor, intervalDays: record.intervalDays,
            repetitions: record.repetitions, dueDate: record.dueDate, lastReviewGrade: grade,
            knowledgeTier: record.knowledgeTier, consecutiveSoftMisses: record.consecutiveSoftMisses,
            lapseCount: record.lapseCount ?? 0, gameTierQuarters: gameTier.0, gameTierBase: gameTier.1,
            fsrs: validFSRS(record, now: now), catalogEntryID: record.catalogEntryID)
    }

    /// The word-game counter of a row. It never rejects a row: quarters in -3...3, a base in 0...3 (or nil)
    /// and no quarters without a base; anything else gives the defaults `(0, nil)`, so corrupt server data
    /// costs at most the fraction of a tier.
    static func validGameTier(quarters: Int?, base: Int?) -> (Int, Int?) {
        guard let quarters, (-3...3).contains(quarters), let base, (0...3).contains(base) else { return (0, nil) }
        return (quarters, base)
    }

    /// The FSRS block of a word row, or nil when it is absent, incomplete or out of range (the row
    /// is still accepted; the memory is then derived from the SM-2 fields). Only the last review
    /// is bounded by the clock: the word's due date does not affect the block.
    static func validFSRS(_ record: RemoteWordRecord, now: Date) -> FSRSMemory? {
        guard let state = record.fsrsState, let stability = record.fsrsStability,
              let difficulty = record.fsrsDifficulty, let step = record.fsrsLearningStep else { return nil }
        if let last = record.fsrsLastReview {
            guard last >= earliestDate, last <= now.addingTimeInterval(allowedClockSkew) else { return nil }
        }
        let memory = FSRSMemory(state: state, stability: stability, difficulty: difficulty,
                                learningStep: step, lastReviewedAt: record.fsrsLastReview)
        return FSRSMigration.isValid(memory) ? memory : nil
    }

    /// Outgoing review-log rows get the same checks as the server CHECK constraints.
    static func validate(_ row: RemoteReviewLogInsert, ownerID: UUID, now: Date) throws {
        guard row.userID == ownerID, row.id != nilUUID, row.wordID != nilUUID, row.workspaceID != nilUUID else {
            throw RemoteRecordError.invalidID
        }
        guard ReviewGrade(rawValue: row.rating) != nil, PracticeMode(rawValue: row.mode) != nil else {
            throw RemoteRecordError.invalidSchedule
        }
        guard row.reviewedAt >= earliestDate, row.reviewedAt <= now.addingTimeInterval(allowedClockSkew),
              row.dueBefore >= earliestDate, row.dueAfter >= earliestDate,
              row.lastReviewedBefore.map({ $0 >= earliestDate }) ?? true else {
            throw RemoteRecordError.invalidDate
        }
        let days = 0.0...maxIntervalDays
        guard row.elapsedDays.isFinite, days.contains(row.elapsedDays),
              row.intervalDaysBefore.isFinite, days.contains(row.intervalDaysBefore),
              row.intervalDaysAfter.isFinite, days.contains(row.intervalDaysAfter),
              row.stabilityBefore.isFinite, days.contains(row.stabilityBefore),
              row.stabilityAfter.isFinite, days.contains(row.stabilityAfter),
              row.difficultyBefore.isFinite, (0.0...10.0).contains(row.difficultyBefore),
              row.difficultyAfter.isFinite, (0.0...10.0).contains(row.difficultyAfter),
              (0...3).contains(row.stateBefore), (0...3).contains(row.stateAfter) else {
            throw RemoteRecordError.invalidSchedule
        }
    }

    static func validate(_ record: RemoteFolderRecord, ownerID: UUID, known: KnownRemoteIDs,
                         now: Date) throws -> ValidatedRemoteFolder {
        try validateIdentity(id: record.id, userID: record.userID, ownerID: ownerID)
        let name = try validText(record.name, maxLength: maxFolderNameLength)
        guard known.workspaceIDs.contains(record.workspaceID) else { throw RemoteRecordError.unknownWorkspace }
        try validateTimestamps(createdAt: record.createdAt, updatedAt: record.updatedAt,
                               deletedAt: record.deletedAt, now: now)
        if let catalogSet = record.catalogSet {
            guard matches(catalogSetPattern, catalogSet) else { throw RemoteRecordError.invalidText }
            // A set folder's id is derived, so two devices converge on one row.
            guard record.id == CatalogFolderID.make(workspaceID: record.workspaceID, setRawValue: catalogSet) else {
                throw RemoteRecordError.invalidID
            }
        }
        return ValidatedRemoteFolder(id: record.id, workspaceID: record.workspaceID, name: name,
                                     sortOrder: record.sortOrder, createdAt: record.createdAt,
                                     updatedAt: record.updatedAt, deletedAt: record.deletedAt,
                                     catalogSet: record.catalogSet)
    }

    /// The word and the folder must be known on this device, both in the membership's workspace.
    static func validate(_ record: RemoteMembershipRecord, ownerID: UUID, known: KnownRemoteIDs,
                         now: Date) throws -> ValidatedRemoteMembership {
        guard record.userID == ownerID else { throw RemoteRecordError.foreignOwner }
        guard record.wordID != nilUUID, record.folderID != nilUUID, record.workspaceID != nilUUID else {
            throw RemoteRecordError.invalidID
        }
        try validateTimestamps(createdAt: record.createdAt, updatedAt: record.updatedAt,
                               deletedAt: record.deletedAt, now: now)
        guard known.words[record.wordID] == record.workspaceID,
              known.folders[record.folderID] == record.workspaceID else {
            throw RemoteRecordError.unknownReference
        }
        return ValidatedRemoteMembership(workspaceID: record.workspaceID, wordID: record.wordID,
                                         folderID: record.folderID, createdAt: record.createdAt,
                                         updatedAt: record.updatedAt, deletedAt: record.deletedAt)
    }

    /// Same shape as the server CHECK: BCP 47 language with up to three subtags.
    static func isLanguageCode(_ code: String) -> Bool {
        matches(languageCodePattern, code)
    }

    /// Same shape as the server CHECK on words.category.
    static func isCategoryID(_ id: String) -> Bool {
        matches(categoryIDPattern, id)
    }

    // Compiled once: a sync validates three codes per row.
    private static let languageCodePattern = try! NSRegularExpression(pattern: #"^[a-z]{2,3}(-[A-Za-z0-9]{2,8}){0,3}\z"#)
    private static let categoryIDPattern = try! NSRegularExpression(pattern: #"^[a-z][a-z0-9_]{0,31}\z"#)
    /// Same shape as the server CHECK on folders.catalog_set.
    private static let catalogSetPattern = try! NSRegularExpression(
        pattern: #"^[a-z][a-z0-9]{0,3}\.[a-z][a-z0-9_]{0,31}\z"#)

    private static func matches(_ pattern: NSRegularExpression, _ value: String) -> Bool {
        pattern.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)) != nil
    }

    static let maxSharedWords = 2000

    /// Validates a shared folder snapshot: untrusted (anyone with a link can read, the owner wrote it).
    static func validate(_ record: RemoteSharedFolderRecord) throws -> SharedFolder {
        guard record.termLanguage != record.translationLanguage,
              LanguagePair(termCode: record.termLanguage, translationCode: record.translationLanguage) != nil else {
            throw RemoteRecordError.invalidLanguage
        }
        let name = try validText(record.name, maxLength: maxFolderNameLength)
            .split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        var words: [SharedWord] = []
        for word in record.words.prefix(maxSharedWords) {
            // Bad single words are skipped, the rest still imports.
            guard let term = try? validText(word.term, maxLength: maxTextLength),
                  let translation = try? validText(word.translation, maxLength: maxTextLength) else { continue }
            words.append(SharedWord(term: term, translation: translation,
                                    side: word.side == "translation" ? .translation : .term,
                                    topic: word.topic.flatMap { WordCategory(stableID: $0) }))
        }
        guard !words.isEmpty, record.words.count <= maxSharedWords else { throw RemoteRecordError.invalidText }
        return SharedFolder(name: name, termCode: record.termLanguage,
                            translationCode: record.translationLanguage, words: words)
    }

    private static let nilUUID = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))

    private static func validateIdentity(id: UUID, userID: UUID, ownerID: UUID) throws {
        guard id != nilUUID else { throw RemoteRecordError.invalidID }
        // RLS should make this impossible; a mismatch means the response is not trustworthy.
        guard userID == ownerID else { throw RemoteRecordError.foreignOwner }
    }

    private static func validText(_ text: String, maxLength: Int) throws -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Unicode scalars, like the server's char_length on a UTF-8 database (graphemes would
        // let combining-mark text through that the server CHECK rejects).
        guard !trimmed.isEmpty, trimmed.unicodeScalars.count <= maxLength,
              // Cc only: format characters (soft hyphen, ZWJ, RLM) are legitimate text, and
              // interior tab/newline are allowed because the add-word fields are multiline.
              !trimmed.unicodeScalars.contains(where: isDisallowedControl) else {
            throw RemoteRecordError.invalidText
        }
        return trimmed
    }

    private static func isDisallowedControl(_ scalar: Unicode.Scalar) -> Bool {
        guard scalar.properties.generalCategory == .control else { return false }
        return scalar != "\t" && scalar != "\n" && scalar != "\r"
    }

    private static func validateTimestamps(createdAt: Date, updatedAt: Date, deletedAt: Date?,
                                           now: Date) throws {
        // `updated_at` is server-assigned: only a lower bound, no device-clock upper bound (a
        // slow device clock would otherwise skip other devices' fresh rows forever). The
        // device-written timestamps are bounded relative to `max(now, updatedAt)`.
        let latest = max(now, updatedAt).addingTimeInterval(allowedClockSkew)
        let plausible = { (date: Date) in date >= earliestDate && date <= latest }
        guard updatedAt >= earliestDate, plausible(createdAt), deletedAt.map(plausible) ?? true else {
            throw RemoteRecordError.invalidDate
        }
    }
}

/// Outgoing `public.workspaces` row. Never contains `updated_at` (the server assigns it). Every key
/// is encoded, with an explicit `null` where empty: supabase-swift sends `columns=` as the union
/// of the rows' keys, and an omitted `deleted_at` would never clear a server tombstone.
struct RemoteWorkspaceUpsert: Encodable, Equatable, Sendable {
    let id: UUID
    let userID: UUID
    let termLanguage: String
    let translationLanguage: String
    let sortOrder: Int
    let createdAt: Date
    let deletedAt: Date?
    let dailyMinutes: Int?
    var catalogTopics: [String] = []

    static let selectColumns = "id,user_id,term_language,translation_language,sort_order,created_at,"
        + "updated_at,deleted_at,daily_minutes,catalog_topics"

    enum CodingKeys: String, CodingKey {
        case id
        case userID = "user_id"
        case termLanguage = "term_language"
        case translationLanguage = "translation_language"
        case sortOrder = "sort_order"
        case createdAt = "created_at"
        case deletedAt = "deleted_at"
        case dailyMinutes = "daily_minutes"
        case catalogTopics = "catalog_topics"
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(userID, forKey: .userID)
        try container.encode(termLanguage, forKey: .termLanguage)
        try container.encode(translationLanguage, forKey: .translationLanguage)
        try container.encode(sortOrder, forKey: .sortOrder)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encode(deletedAt, forKey: .deletedAt)
        try container.encode(dailyMinutes, forKey: .dailyMinutes)
        try container.encode(catalogTopics, forKey: .catalogTopics)
    }
}

/// Outgoing `public.words` row; same every-key rule as `RemoteWorkspaceUpsert`. No legacy columns.
struct RemoteWordUpsert: Encodable, Equatable, Sendable {
    let id: UUID
    let userID: UUID
    let workspaceID: UUID
    let term: String
    let translation: String
    let enteredSide: String
    let category: String
    let createdAt: Date
    let deletedAt: Date?
    let easeFactor: Double
    let intervalDays: Double
    let repetitions: Int
    let dueDate: Date
    let lastReviewGrade: String?
    let knowledgeTier: Int?
    let consecutiveSoftMisses: Int
    var lapseCount: Int = 0
    var gameTierQuarters: Int = 0
    var gameTierBase: Int? = nil
    var fsrsState: Int? = nil
    var fsrsStability: Double? = nil
    var fsrsDifficulty: Double? = nil
    var fsrsLearningStep: Int = 0
    var fsrsLastReview: Date? = nil
    var catalogEntryID: String? = nil

    static let selectColumns = "id,user_id,workspace_id,term,translation,entered_side,category,created_at,"
        + "updated_at,deleted_at,ease_factor,interval_days,repetitions,due_date,last_review_grade,"
        + "knowledge_tier,consecutive_soft_misses,lapse_count,game_tier_quarters,game_tier_base,fsrs_state,"
        + "fsrs_stability,fsrs_difficulty,fsrs_learning_step,fsrs_last_review,catalog_entry_id"

    enum CodingKeys: String, CodingKey {
        case id, term, translation, category, repetitions
        case userID = "user_id"
        case workspaceID = "workspace_id"
        case enteredSide = "entered_side"
        case createdAt = "created_at"
        case deletedAt = "deleted_at"
        case easeFactor = "ease_factor"
        case intervalDays = "interval_days"
        case dueDate = "due_date"
        case lastReviewGrade = "last_review_grade"
        case knowledgeTier = "knowledge_tier"
        case consecutiveSoftMisses = "consecutive_soft_misses"
        case lapseCount = "lapse_count"
        case gameTierQuarters = "game_tier_quarters"
        case gameTierBase = "game_tier_base"
        case fsrsState = "fsrs_state"
        case fsrsStability = "fsrs_stability"
        case fsrsDifficulty = "fsrs_difficulty"
        case fsrsLearningStep = "fsrs_learning_step"
        case fsrsLastReview = "fsrs_last_review"
        case catalogEntryID = "catalog_entry_id"
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(userID, forKey: .userID)
        try container.encode(workspaceID, forKey: .workspaceID)
        try container.encode(term, forKey: .term)
        try container.encode(translation, forKey: .translation)
        try container.encode(enteredSide, forKey: .enteredSide)
        try container.encode(category, forKey: .category)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encode(deletedAt, forKey: .deletedAt)
        try container.encode(easeFactor, forKey: .easeFactor)
        try container.encode(intervalDays, forKey: .intervalDays)
        try container.encode(repetitions, forKey: .repetitions)
        try container.encode(dueDate, forKey: .dueDate)
        try container.encode(lastReviewGrade, forKey: .lastReviewGrade)
        try container.encode(knowledgeTier, forKey: .knowledgeTier)
        try container.encode(consecutiveSoftMisses, forKey: .consecutiveSoftMisses)
        try container.encode(lapseCount, forKey: .lapseCount)
        try container.encode(gameTierQuarters, forKey: .gameTierQuarters)
        try container.encode(gameTierBase, forKey: .gameTierBase)
        try container.encode(fsrsState, forKey: .fsrsState)
        try container.encode(fsrsStability, forKey: .fsrsStability)
        try container.encode(fsrsDifficulty, forKey: .fsrsDifficulty)
        try container.encode(fsrsLearningStep, forKey: .fsrsLearningStep)
        try container.encode(fsrsLastReview, forKey: .fsrsLastReview)
        try container.encode(catalogEntryID, forKey: .catalogEntryID)
    }
}

/// Outgoing `public.review_logs` row (insert-only; never contains `updated_at`, the server assigns
/// it). Every key is encoded, with an explicit `null` for `last_reviewed_before`.
struct RemoteReviewLogInsert: Encodable, Equatable, Sendable {
    let id: UUID
    let userID: UUID
    let workspaceID: UUID
    let wordID: UUID
    let reviewedAt: Date
    let rating: String
    let mode: String
    let affectsSchedule: Bool
    let elapsedDays: Double
    let intervalDaysBefore: Double
    let intervalDaysAfter: Double
    let dueBefore: Date
    let dueAfter: Date
    let stateBefore: Int
    let stateAfter: Int
    let stabilityBefore: Double
    let stabilityAfter: Double
    let difficultyBefore: Double
    let difficultyAfter: Double
    let lastReviewedBefore: Date?

    enum CodingKeys: String, CodingKey {
        case id, rating, mode
        case userID = "user_id"
        case workspaceID = "workspace_id"
        case wordID = "word_id"
        case reviewedAt = "reviewed_at"
        case affectsSchedule = "affects_schedule"
        case elapsedDays = "elapsed_days"
        case intervalDaysBefore = "interval_days_before"
        case intervalDaysAfter = "interval_days_after"
        case dueBefore = "due_before"
        case dueAfter = "due_after"
        case stateBefore = "state_before"
        case stateAfter = "state_after"
        case stabilityBefore = "stability_before"
        case stabilityAfter = "stability_after"
        case difficultyBefore = "difficulty_before"
        case difficultyAfter = "difficulty_after"
        case lastReviewedBefore = "last_reviewed_before"
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(userID, forKey: .userID)
        try container.encode(workspaceID, forKey: .workspaceID)
        try container.encode(wordID, forKey: .wordID)
        try container.encode(reviewedAt, forKey: .reviewedAt)
        try container.encode(rating, forKey: .rating)
        try container.encode(mode, forKey: .mode)
        try container.encode(affectsSchedule, forKey: .affectsSchedule)
        try container.encode(elapsedDays, forKey: .elapsedDays)
        try container.encode(intervalDaysBefore, forKey: .intervalDaysBefore)
        try container.encode(intervalDaysAfter, forKey: .intervalDaysAfter)
        try container.encode(dueBefore, forKey: .dueBefore)
        try container.encode(dueAfter, forKey: .dueAfter)
        try container.encode(stateBefore, forKey: .stateBefore)
        try container.encode(stateAfter, forKey: .stateAfter)
        try container.encode(stabilityBefore, forKey: .stabilityBefore)
        try container.encode(stabilityAfter, forKey: .stabilityAfter)
        try container.encode(difficultyBefore, forKey: .difficultyBefore)
        try container.encode(difficultyAfter, forKey: .difficultyAfter)
        try container.encode(lastReviewedBefore, forKey: .lastReviewedBefore)
    }
}

/// Outgoing `public.folders` row; same every-key rule as `RemoteWorkspaceUpsert`.
struct RemoteFolderUpsert: Encodable, Equatable, Sendable {
    let id: UUID
    let userID: UUID
    let workspaceID: UUID
    let name: String
    let sortOrder: Int
    let createdAt: Date
    let deletedAt: Date?
    var catalogSet: String? = nil

    static let selectColumns = "id,user_id,workspace_id,name,sort_order,created_at,updated_at,deleted_at,catalog_set"

    enum CodingKeys: String, CodingKey {
        case id, name
        case userID = "user_id"
        case workspaceID = "workspace_id"
        case sortOrder = "sort_order"
        case createdAt = "created_at"
        case deletedAt = "deleted_at"
        case catalogSet = "catalog_set"
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(userID, forKey: .userID)
        try container.encode(workspaceID, forKey: .workspaceID)
        try container.encode(name, forKey: .name)
        try container.encode(sortOrder, forKey: .sortOrder)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encode(deletedAt, forKey: .deletedAt)
        try container.encode(catalogSet, forKey: .catalogSet)
    }
}

/// Outgoing `public.word_folders` row; same every-key rule as `RemoteWorkspaceUpsert`.
struct RemoteMembershipUpsert: Encodable, Equatable, Sendable {
    let userID: UUID
    let workspaceID: UUID
    let wordID: UUID
    let folderID: UUID
    let createdAt: Date
    let deletedAt: Date?

    static let selectColumns = "user_id,workspace_id,word_id,folder_id,created_at,updated_at,deleted_at"

    enum CodingKeys: String, CodingKey {
        case userID = "user_id"
        case workspaceID = "workspace_id"
        case wordID = "word_id"
        case folderID = "folder_id"
        case createdAt = "created_at"
        case deletedAt = "deleted_at"
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(userID, forKey: .userID)
        try container.encode(workspaceID, forKey: .workspaceID)
        try container.encode(wordID, forKey: .wordID)
        try container.encode(folderID, forKey: .folderID)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encode(deletedAt, forKey: .deletedAt)
    }
}

/// Outgoing `public.study_days` row; same every-key rule as `RemoteWorkspaceUpsert`. No `updated_at`.
struct RemoteStudyDayUpsert: Encodable, Equatable, Sendable {
    let id: UUID
    let userID: UUID
    let day: String
    let planDone: Bool
    let newWords: Int
    let reviewedWords: Int
    let gamesFinished: Int
    let createdAt: Date
    let deletedAt: Date?

    static let selectColumns = "id,user_id,day,plan_done,new_words,reviewed_words,games_finished,created_at,"
        + "updated_at,deleted_at"

    enum CodingKeys: String, CodingKey {
        case id
        case userID = "user_id"
        case day
        case planDone = "plan_done"
        case newWords = "new_words"
        case reviewedWords = "reviewed_words"
        case gamesFinished = "games_finished"
        case createdAt = "created_at"
        case deletedAt = "deleted_at"
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(userID, forKey: .userID)
        try container.encode(day, forKey: .day)
        try container.encode(planDone, forKey: .planDone)
        try container.encode(newWords, forKey: .newWords)
        try container.encode(reviewedWords, forKey: .reviewedWords)
        try container.encode(gamesFinished, forKey: .gamesFinished)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encode(deletedAt, forKey: .deletedAt)
    }
}
