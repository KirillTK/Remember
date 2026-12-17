#if DEBUG
import Foundation
import SwiftData

/// Named SwiftData fixtures for UI-test mode. Dates are relative to `now` (launch time).
enum UITestFixture: String, CaseIterable, Sendable {
    case empty, basicVocabulary, dueForReview, foldersOrdered
    /// Nothing at all, not even a workspace: the first-launch wizard (or the pull gate when signed in).
    case freshInstall
    /// pl ← ru (`basicVocabulary` words, folder "Lesson 1" with kot and dom) and de ← ru
    /// («das Haus», «lernen», folder «Lektion 1» with «das Haus»); pl sorts first and is active.
    case multiWorkspace
    /// en ← pl active and empty: both sides use Latin letters, so the "I’m typing in" control appears (ASCII typing works for both).
    case sameScriptWorkspace
    /// `basicVocabulary` with fixed uuids and rows already synced (clean): pairs with the
    /// `syncedThenRemoteChanges` server state.
    case syncedVocabulary
    /// pl ← ru, folders "Lesson 1" (kot, dom, chleb) and "Lesson 2" (4 new words): 3 learned, 3 learning
    /// (one hard word), 4 new; 5 due now, forecast tomorrow 1 / week 2.
    case studyProgress
    /// pl ← ru with a daily goal of 5: 6 never-reviewed words and 1 due review. Goal 5: the hero shows
    /// 0 of 5 (1 review + 4 new words); after the plan, "Learn more" serves the 2 remaining new words.
    case dailyPlan
    /// pl ← ru with a daily goal of 5, no words and no folders: day 1. Launch it with
    /// `UITEST_CATALOG=sample` so Today shows the catalog plan ("0 of 5", intro cards on Start).
    case catalogStart
    /// pl ← ru with goal 5 and topic travel selected, for `UITEST_CATALOG=sample`: the food set folder with
    /// woda (learned) and chleb (learning), kot (a learned manual word that matches the nature entry by
    /// term) and two never-reviewed manual words (książka, mleko). Plan 3 catalog + 2 own; food 2 of 3 met
    /// (1 known, 1 learning), nature done, carousel order travel, food, nature, home, people.
    case catalogSets
    /// pl ← ru with a daily goal of 5 for the guided Today session: one never-reviewed word (kot) and
    /// three learned ones (dom, woda, chleb). The plan is exactly kot and the quiz pool is 4.
    case guidedSession
    /// pl ← ru with goal 5 for `UITEST_CATALOG=sample`: learned own words dom, chleb and kot (they block
    /// house, bread and cat by term) and soft-deleted words carrying the mother, train and apple entry
    /// ids (blocked by id). Only water (woda) is left: the plan is exactly one intro, the quiz pool is
    /// 3 before the cards and 4 after "Learn".
    case guidedCatalog
    /// pl ← ru with a daily load of 10: 12 never-reviewed own words and 2 due reviews (jabłko, gruszka).
    /// The day is 0 of 10 (2 review slots + 8 new slots): the first batch is 2 reviews + 8 new words; the
    /// remaining 4 new words are "Learn more".
    case todayBatches
    /// pl ← ru with a daily load of 5 and the folder "Lesson 4" with 3 never-reviewed words (ser, ryba,
    /// okno), plus 5 further never-reviewed words that `seedActivity` grades as reviewed today. Launch it
    /// with `UITEST_CATALOG=sample`. The workspace plan is done (5 of 5) and the folder holds 3 new words
    /// beyond the plan.
    case folderPlanDone
    /// pl ← ru with a daily load of 5: three words, one plan review (jabłko, due before the pin) that
    /// `seedActivity` grades, and one review (kot) that fell due after the pin (the day's first minute),
    /// so the plan is done (1 of 1) with an off-plan due review left. The quiz pool is 3, so a guided
    /// session is cards, listening and spelling only.
    case offPlanDue
    /// pl ← ru with a daily goal of 5 and 8 words (kot, dom, woda, chleb, książka, mleko, ser, ryba): seven
    /// are learned and not due (+30 d, derived tier 2); ryba, the oldest, is the one due review with
    /// `knowledgeTier` 2, `gameTierQuarters` 3 and `gameTierBase` 2, so one counted correct game answer
    /// turns it green. Oldest first (the stable game order): ryba, ser, mleko, książka, chleb, woda, dom,
    /// kot; the lesson folder holds kot and dom. The plan is 1 review slot (0 of 1, hero "Start"). Launch it with `UITEST_GAMES=quick`.
    case wordGames
    /// `basicVocabulary` plus a study history: today is plan done (current month), and the previous month
    /// (always fully past) has days 3, 4, 5, 10 plan done and 6, 12, 20 studied (the `streakPrevious*`
    /// statics). Ledger: current streak 1, best 5, last study day today. Not date-branching: UI tests
    /// mirror the statics.
    case streakHistory
    /// pl ← ru with one not-due word at derived tier 2 (kot): a one-question Build the word session (tiles d g k o ó t).
    case buildWord

    static let streakPreviousPlanDoneDays = [3, 4, 5, 10]
    static let streakPreviousStudiedDays = [6, 12, 20]
    static let streakPreviousPlanDoneCells = streakPreviousPlanDoneDays.map { "streakDay-\($0)" }
    static let streakPreviousStudiedCells = streakPreviousStudiedDays.map { "streakDay-\($0)" }
    static let streakPreviousPlanDoneCount = streakPreviousPlanDoneDays.count
    static let streakLedgerCurrent = 1
    static let streakLedgerLongest = 5

    static let lesson1ID = UUID(uuidString: "00000000-0000-0000-0000-0000000000F1")!
    static let lesson2ID = UUID(uuidString: "00000000-0000-0000-0000-0000000000F2")!
    static let lesson3ID = UUID(uuidString: "00000000-0000-0000-0000-0000000000F3")!
    static let lektion1ID = UUID(uuidString: "00000000-0000-0000-0000-0000000000F4")!
    static let lesson4ID = UUID(uuidString: "00000000-0000-0000-0000-0000000000F5")!

    /// Fixed ids of the `syncedVocabulary` words, in `basicVocabulary` order (kot = a1, dom = a2).
    static let syncedWordIDs: [UUID] = (1...5).map { UUID(uuidString: "00000000-0000-0000-0000-0000000000A\($0)")! }

    struct SyncedWord: Equatable, Sendable {
        let id: UUID
        let russian: String
        let polish: String
        let source: WordSide
        let createdAt: Date
        let dueDate: Date

        /// The server's (and the clean local row's) version time: createdAt cut to milliseconds.
        var syncedAt: Date { UITestFixture.truncatedToMillis(createdAt) }
    }

    static func syncedWords(now: Date) -> [SyncedWord] {
        let pairs: [(String, String, WordSide)] = [("кот", "kot", .translation), ("дом", "dom", .term), // l10n:data
                                                      ("вода", "woda", .term), ("хлеб", "chleb", .translation), // l10n:data
                                                      ("книга", "książka", .translation)] // l10n:data
        return pairs.enumerated().map { index, pair in
            SyncedWord(id: syncedWordIDs[index], russian: pair.0, polish: pair.1, source: pair.2,
                       createdAt: now.addingTimeInterval(-Double(index + 1) * 3600),
                       dueDate: now.addingTimeInterval(30 * 86_400))
        }
    }

    /// Version time of the clean pl ← ru workspace of `syncedVocabulary` (and of the server's copy).
    static func syncedWorkspaceStamp(now: Date) -> Date {
        truncatedToMillis(now.addingTimeInterval(-7_200))
    }

    static func truncatedToMillis(_ date: Date) -> Date {
        Date(timeIntervalSince1970: (date.timeIntervalSince1970 * 1000).rounded(.down) / 1000)
    }

    @MainActor
    func seed(into context: ModelContext, now: Date) throws {
        if self == .freshInstall { return }
        if self == .sameScriptWorkspace {
            try WorkspaceCatalog.ensure(term: "en", translation: "pl", context: context, now: now)
            return
        }
        let workspace = try WorkspaceCatalog.ensure(term: "pl", translation: "ru", context: context, now: now)
        let workspaceID = workspace.id
        if self == .syncedVocabulary {
            // Clean, like the server's copy (the `syncedThenRemoteChanges` state mirrors it).
            let stamp = Self.syncedWorkspaceStamp(now: now)
            workspace.updatedAt = stamp
            workspace.serverUpdatedAt = stamp
        }
        var memberships: [(word: Word, folderID: UUID, workspaceID: UUID)] = []
        var index = 0
        func word(_ russian: String, _ polish: String, _ source: WordSide,
                  due: Bool = false, learned: Bool = false, folders: [UUID] = [],
                  pair: LanguagePair = .polishRussian, in owner: UUID? = nil) -> Word {
            let word = Word(entry: WordEntry(term: polish, translation: russian, enteredSide: source),
                            pair: pair, workspaceID: owner ?? workspaceID,
                            createdAt: now.addingTimeInterval(-Double(index + 1) * 3600))
            index += 1
            if due {
                word.repetitions = 1
                word.intervalDays = 1
                word.dueDate = now.addingTimeInterval(-86_400)
            } else {
                word.repetitions = 3
                word.intervalDays = 30
                word.easeFactor = 2.5
                word.dueDate = now.addingTimeInterval(30 * 86_400)
            }
            if learned { word.knowledgeTier = KnowledgeProgressService.maximumTier }
            memberships += folders.map { (word, $0, owner ?? workspaceID) }
            return word
        }

        var words: [Word] = []
        switch self {
        case .empty, .freshInstall, .sameScriptWorkspace:
            break
        case .todayBatches:
            workspace.dailyMinutes = 10
            func fresh(_ item: Word) -> Word {
                item.repetitions = 0
                item.intervalDays = 0
                item.dueDate = item.createdAt
                return item
            }
            words = [fresh(word("кот", "kot", .translation)), fresh(word("дом", "dom", .term)), // l10n:data
                     fresh(word("вода", "woda", .term)), fresh(word("хлеб", "chleb", .translation)), // l10n:data
                     fresh(word("книга", "książka", .translation)), // l10n:data
                     fresh(word("молоко", "mleko", .translation)), fresh(word("сыр", "ser", .translation)), // l10n:data
                     fresh(word("рыба", "ryba", .translation)), fresh(word("окно", "okno", .term)), // l10n:data
                     fresh(word("стол", "stół", .translation)), // l10n:data
                     fresh(word("стул", "krzesło", .translation)), // l10n:data
                     fresh(word("дверь", "drzwi", .translation)), // l10n:data
                     word("яблоко", "jabłko", .translation, due: true), // l10n:data
                     word("груша", "gruszka", .translation, due: true)] // l10n:data
        case .folderPlanDone:
            workspace.dailyMinutes = 5
            let folder = WordFolder(name: "Урок 4") // l10n:data
            folder.id = Self.lesson4ID
            folder.createdAt = now.addingTimeInterval(-86_400)
            folder.workspaceID = workspaceID
            context.insert(folder)
            func fresh(_ item: Word) -> Word {
                item.repetitions = 0
                item.intervalDays = 0
                item.dueDate = item.createdAt
                return item
            }
            words = [fresh(word("сыр", "ser", .translation, folders: [Self.lesson4ID])), // l10n:data
                     fresh(word("рыба", "ryba", .translation, folders: [Self.lesson4ID])), // l10n:data
                     fresh(word("окно", "okno", .term, folders: [Self.lesson4ID])), // l10n:data
                     fresh(word("кот", "kot", .translation)), fresh(word("дом", "dom", .term)), // l10n:data
                     fresh(word("вода", "woda", .term)), fresh(word("хлеб", "chleb", .translation)), // l10n:data
                     fresh(word("книга", "książka", .translation))] // l10n:data
        case .offPlanDue:
            workspace.dailyMinutes = 5
            let late = word("кот", "kot", .translation) // l10n:data
            late.repetitions = 1
            late.intervalDays = 1
            // Due after the day's pin (start of day) but before any launch time.
            late.dueDate = Calendar.autoupdatingCurrent.startOfDay(for: now).addingTimeInterval(1)
            words = [word("яблоко", "jabłko", .translation, due: true), late, // l10n:data
                     word("вода", "woda", .term)] // l10n:data
        case .wordGames:
            workspace.dailyMinutes = 5
            let lesson = WordFolder(name: "Урок 1") // l10n:data
            lesson.id = Self.lesson1ID
            lesson.createdAt = now.addingTimeInterval(-86_400)
            lesson.workspaceID = workspaceID
            context.insert(lesson)
            // Created in list order: each word is older than the one before it, so ryba is the oldest.
            words = [word("кот", "kot", .translation, folders: [Self.lesson1ID]), // l10n:data
                     word("дом", "dom", .term, folders: [Self.lesson1ID]), // l10n:data
                     word("вода", "woda", .term), word("хлеб", "chleb", .translation), // l10n:data
                     word("книга", "książka", .translation), word("молоко", "mleko", .translation), // l10n:data
                     word("сыр", "ser", .translation), // l10n:data
                     word("рыба", "ryba", .translation, due: true)] // l10n:data
            if let due = words.last {
                due.knowledgeTier = 2
                due.gameTierQuarters = 3
                due.gameTierBase = 2
            }
        case .catalogStart:
            workspace.dailyMinutes = 5
        case .guidedSession:
            workspace.dailyMinutes = 5
            let fresh = word("кот", "kot", .translation) // l10n:data
            fresh.repetitions = 0
            fresh.intervalDays = 0
            fresh.dueDate = fresh.createdAt
            words = [fresh, word("дом", "dom", .term), // l10n:data
                     word("вода", "woda", .term), word("хлеб", "chleb", .translation)] // l10n:data
        case .guidedCatalog:
            workspace.dailyMinutes = 5
            let removed = [("мама", "mama", "mother.noun"), ("поезд", "pociąg", "train.noun"), // l10n:data
                           ("яблоко", "jabłko", "apple.noun")] // l10n:data
            let tombstones = removed.map { russian, polish, entryID -> Word in
                let item = word(russian, polish, .translation)
                item.catalogEntryID = entryID
                item.deletedAt = now.addingTimeInterval(-86_400)
                return item
            }
            words = [word("дом", "dom", .term), word("хлеб", "chleb", .translation), // l10n:data
                     word("кот", "kot", .translation)] + tombstones // l10n:data
        case .catalogSets:
            workspace.dailyMinutes = 5
            workspace.catalogTopicIDs = ["travel"] // l10n:data
            let food = CatalogSetKey(level: .a1, topic: .food)
            let foodID = CatalogFolderID.make(workspaceID: workspaceID, set: food)
            let folder = WordFolder(name: food.rawValue)
            folder.id = foodID
            folder.workspaceID = workspaceID
            folder.catalogSetRawValue = food.rawValue
            folder.createdAt = now.addingTimeInterval(-86_400)
            context.insert(folder)
            let water = word("вода", "woda", .term, learned: true, folders: [foodID]) // l10n:data
            water.catalogEntryID = "water.noun"
            water.category = .food
            let bread = word("хлеб", "chleb", .translation, folders: [foodID]) // l10n:data
            bread.catalogEntryID = "bread.noun"
            bread.category = .food
            bread.repetitions = 2
            bread.intervalDays = 3
            bread.lastReviewGradeRawValue = ReviewGrade.good.rawValue
            bread.dueDate = now.addingTimeInterval(2 * 86_400)
            let cat = word("кот", "kot", .translation) // l10n:data
            func fresh(_ item: Word) -> Word {
                item.repetitions = 0
                item.intervalDays = 0
                item.dueDate = item.createdAt
                return item
            }
            words = [water, bread, cat,
                     fresh(word("книга", "książka", .translation)), // l10n:data
                     fresh(word("молоко", "mleko", .translation))] // l10n:data
        case .multiWorkspace:
            let german = try WorkspaceCatalog.ensure(term: "de", translation: "ru", context: context, now: now)
            let germanPair = LanguagePair(term: .german, translation: .russian)
            let created = now.addingTimeInterval(-86_400)
            for (name, id, owner) in [("Урок 1", Self.lesson1ID, workspaceID), // l10n:data
                                      ("Lektion 1", Self.lektion1ID, german.id)] {
                let folder = WordFolder(name: name)
                folder.id = id
                folder.createdAt = created
                folder.workspaceID = owner
                context.insert(folder)
            }
            words = [word("кот", "kot", .translation, learned: true, folders: [Self.lesson1ID]), // l10n:data
                     word("дом", "dom", .term, learned: true, folders: [Self.lesson1ID]), // l10n:data
                     word("вода", "woda", .term, learned: true), word("хлеб", "chleb", .translation, learned: true), // l10n:data
                     word("книга", "książka", .translation, learned: true), // l10n:data
                     word("дом", "das Haus", .translation, learned: true, folders: [Self.lektion1ID], pair: germanPair, in: german.id), // l10n:data
                     word("учить", "lernen", .translation, learned: true, pair: germanPair, in: german.id)] // l10n:data
        case .basicVocabulary, .streakHistory:
            words = [word("кот", "kot", .translation), word("дом", "dom", .term), // l10n:data
                     word("вода", "woda", .term), word("хлеб", "chleb", .translation), // l10n:data
                     word("книга", "książka", .translation)] // l10n:data
        case .buildWord:
            words = [word("кот", "kot", .translation)] // l10n:data
        case .syncedVocabulary:
            words = Self.syncedWords(now: now).map { spec in
                let item = word(spec.russian, spec.polish, spec.source)
                item.uuid = spec.id
                item.updatedAt = spec.syncedAt
                item.serverUpdatedAt = spec.syncedAt
                return item
            }
        case .dueForReview:
            words = [word("кот", "kot", .translation), word("дом", "dom", .term), // l10n:data
                     word("вода", "woda", .term), // l10n:data
                     word("яблоко", "jabłko", .translation, due: true), // l10n:data
                     word("окно", "okno", .term, due: true)] // l10n:data
        case .studyProgress:
            let created = now.addingTimeInterval(-86_400)
            for (name, id, order) in [("Урок 1", Self.lesson1ID, 0), ("Урок 2", Self.lesson2ID, 1)] { // l10n:data
                let folder = WordFolder(name: name)
                folder.id = id
                folder.sortOrder = order
                folder.createdAt = created
                folder.workspaceID = workspaceID
                context.insert(folder)
            }
            let calendar = Calendar.autoupdatingCurrent
            func days(_ count: Int) -> Date { calendar.date(byAdding: .day, value: count, to: now) ?? now }
            func learning(_ item: Word, repetitions: Int, interval: Double, due: Date) -> Word {
                item.repetitions = repetitions
                item.intervalDays = interval
                item.lastReviewGradeRawValue = ReviewGrade.good.rawValue
                item.dueDate = due
                return item
            }
            func fresh(_ item: Word) -> Word {
                item.repetitions = 0
                item.intervalDays = 0
                item.dueDate = item.createdAt
                return item
            }
            // Learned: ring tier 3, interval 30, due +30 days.
            let learned = [word("кот", "kot", .translation, learned: true, folders: [Self.lesson1ID]), // l10n:data
                           word("дом", "dom", .term, learned: true, folders: [Self.lesson1ID]), // l10n:data
                           word("вода", "woda", .term, learned: true)] // l10n:data
            learned.forEach { $0.dueDate = days(30) }
            let hard = learning(word("привычка", "przyzwyczajenie", .translation), // l10n:data
                                repetitions: 1, interval: 1, due: days(-1))
            hard.easeFactor = 1.3
            // Exactly one day overdue, so the FSRS captions are deterministic (2 d / 3 d / 4 d).
            hard.dueDate = now.addingTimeInterval(-86_400)
            hard.lapseCount = 7
            hard.knowledgeTier = 2 // one Good answer reaches the learned tier
            words = learned + [
                learning(word("хлеб", "chleb", .translation, folders: [Self.lesson1ID]), // l10n:data
                         repetitions: 2, interval: 3,
                         // Clearly tomorrow (12:00), so the plan's due-at-pin count does not depend on the clock.
                         due: calendar.date(byAdding: .hour, value: 36, to: calendar.startOfDay(for: now)) ?? now),
                learning(word("окно", "okno", .term), repetitions: 1, interval: 1, due: days(3)), // l10n:data
                hard,
                fresh(word("яблоко", "jabłko", .translation, folders: [Self.lesson2ID])), // l10n:data
                fresh(word("молоко", "mleko", .translation, folders: [Self.lesson2ID])), // l10n:data
                fresh(word("сыр", "ser", .translation, folders: [Self.lesson2ID])), // l10n:data
                fresh(word("рыба", "ryba", .translation, folders: [Self.lesson2ID]))] // l10n:data
        case .dailyPlan:
            workspace.dailyMinutes = 5
            func fresh(_ item: Word) -> Word {
                item.repetitions = 0
                item.intervalDays = 0
                item.dueDate = item.createdAt
                return item
            }
            words = [fresh(word("кот", "kot", .translation)), fresh(word("дом", "dom", .term)), // l10n:data
                     fresh(word("вода", "woda", .term)), fresh(word("хлеб", "chleb", .translation)), // l10n:data
                     fresh(word("книга", "książka", .translation)), // l10n:data
                     fresh(word("молоко", "mleko", .translation)), // l10n:data
                     word("яблоко", "jabłko", .translation, due: true)] // l10n:data
        case .foldersOrdered:
            let created = now.addingTimeInterval(-86_400)
            for (name, id, order) in [("Урок 3", Self.lesson3ID, 2), ("Урок 1", Self.lesson1ID, 0), // l10n:data
                                      ("Урок 2", Self.lesson2ID, 1)] { // l10n:data
                let folder = WordFolder(name: name)
                folder.id = id
                folder.sortOrder = order
                folder.createdAt = created
                folder.workspaceID = workspaceID
                context.insert(folder)
            }
            words = [word("кот", "kot", .translation, folders: [Self.lesson1ID]), // l10n:data
                     word("дом", "dom", .term, folders: [Self.lesson1ID]), // l10n:data
                     word("вода", "woda", .term, folders: [Self.lesson2ID]), // l10n:data
                     word("хлеб", "chleb", .translation)] // l10n:data
        }
        words.forEach(context.insert)
        for (word, folderID, owner) in memberships {
            guard let uuid = word.uuid else { continue }
            context.insert(FolderMembership(wordID: uuid, folderID: folderID, workspaceID: owner,
                                            createdAt: word.createdAt))
        }
        try context.save()
    }

    /// Study history and ledger a fixture starts with, written through the real stores (no UI).
    @MainActor
    func seedHistory(studyHistory: StudyHistoryStore, achievements: AchievementStore, now: Date) throws {
        guard self == .streakHistory else { return }
        let calendar = Calendar.autoupdatingCurrent
        let today = DayKey(date: now, calendar: calendar)
        let previous = today.addingMonths(-1)
        var days: [DayKey: StudyDayValues] = [today: StudyDayValues(planDone: true, newWords: 3, reviewedWords: 2)]
        for day in Self.streakPreviousPlanDoneDays {
            days[DayKey(year: previous.year, month: previous.month, day: day)] =
                StudyDayValues(planDone: true, newWords: 4, reviewedWords: 6, gamesFinished: 1)
        }
        for day in Self.streakPreviousStudiedDays {
            days[DayKey(year: previous.year, month: previous.month, day: day)] =
                StudyDayValues(planDone: false, newWords: 1, reviewedWords: 2)
        }
        studyHistory.seedForUITests(days, now: now)
        var ledger = AchievementLedger()
        ledger.currentStreakDays = Self.streakLedgerCurrent
        ledger.longestStreakDays = Self.streakLedgerLongest
        ledger.lastStudyDay = calendar.startOfDay(for: now)
        achievements.seedLedgerForUITests(ledger)
    }

    /// Today's activity a fixture starts with, written through the real store (no UI).
    @MainActor
    func seedActivity(dailyStudy: DailyStudyStore, context: ModelContext, now: Date) throws {
        switch self {
        case .folderPlanDone:
            let reviewed: Set<String> = ["kot", "dom", "woda", "chleb", "książka"] // l10n:data
            let active = try context.fetch(FetchDescriptor<Word>()).filter(\.isActive)
            for word in active where reviewed.contains(word.term) {
                try dailyStudy.review(.easy, to: word, context: context, now: now)
            }
            // Pin the day's slots after the reviews, through the real store, so the pin exists at launch.
            if let workspaceID = active.first?.effectiveWorkspaceID {
                try dailyStudy.ensureDayPlan(workspaceID: workspaceID, goalMinutes: 5, workspaceWords: active,
                                             includesCatalog: false, catalogEntries: { _ in [] }, now: now)
            }
        case .offPlanDue:
            let active = try context.fetch(FetchDescriptor<Word>()).filter(\.isActive)
            guard let workspaceID = active.first?.effectiveWorkspaceID else { return }
            // Pin at the start of the day: kot (due one second later) is then off-plan.
            let dayStart = Calendar.autoupdatingCurrent.startOfDay(for: now)
            try dailyStudy.ensureDayPlan(workspaceID: workspaceID, goalMinutes: 5, workspaceWords: active,
                                         includesCatalog: false, catalogEntries: { _ in [] }, now: dayStart)
            if let planReview = active.first(where: { $0.term == "jabłko" }) { // l10n:data
                try dailyStudy.review(.good, to: planReview, context: context, now: now)
            }
        default:
            break
        }
    }
}
#endif
