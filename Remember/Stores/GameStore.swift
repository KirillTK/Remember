import Foundation
import Observation
import SwiftData

/// A word shown on the result screen (domain data, never logged).
struct GameMissedWord: Equatable {
    let term: String
    let translation: String
}

/// What the result screen shows after a finished round.
struct GameFinish: Equatable {
    let isNewRecord: Bool
    let previousBest: Int?
    /// The last results of this game in this workspace, oldest first, including this one.
    let history: [Int]
    let missedWords: [GameMissedWord]
    let greenWords: [GameMissedWord]
    /// Plan credit from the before/after `dayStatus` difference (the hero's own source); nil without a goal
    /// or when the word write failed.
    let planCredit: Int?
    let beyondPlan: Int?
    /// The word/plan write failed (logged); the record and the score stay.
    let progressSaveFailed: Bool
}

/// App-scoped word games: personal bests, round configuration and the finished-round hand-off. Words are
/// written only through `DailyStudyStore.recordGameRound`; this store never grades a card.
@MainActor
@Observable
final class GameStore {
    private let repository: any GameRecordRepository
    private let dailyStudy: DailyStudyStore
    private let achievements: AchievementStore?
    private let logger: any AppLogging
    private let environment: GameRoundEnvironment
    private var book: GameRecordBook

    init(repository: any GameRecordRepository, dailyStudy: DailyStudyStore, achievements: AchievementStore?,
         logger: any AppLogging, environment: GameRoundEnvironment = .live) {
        self.repository = repository
        self.dailyStudy = dailyStudy
        self.achievements = achievements
        self.logger = logger
        self.environment = environment
        book = repository.load()
    }

    func record(for kind: GameKind, workspaceID: UUID) -> GameRecord {
        book.record(for: kind, workspaceID: workspaceID)
    }

    func lastResult(workspaceID: UUID) -> (kind: GameKind, score: Int)? {
        book.lastResult(workspaceID: workspaceID)
    }

    /// The no-folder pool: every active word is a target.
    func pool(for words: [Word]) -> GamePool {
        GamePool.workspace(words)
    }

    /// The folder's words are targets and the rest of the workspace is filler (distractors and refills, never
    /// scored). No folder, or one without active words (empty, stale id), gives the workspace pool.
    func pool(for words: [Word], folderID: UUID?, memberships: MembershipIndex) -> GamePool {
        let scope = FolderStore.words(words, in: folderID, memberships: memberships)
        let targets = scope.compactMap(GameWord.init)
        guard folderID != nil, !targets.isEmpty else { return pool(for: words) }
        let scopeIDs = Set(scope.compactMap(\.uuid))
        let filler = words.filter { $0.uuid.map { !scopeIDs.contains($0) } ?? false }.compactMap(GameWord.init)
        return GamePool.make(targets: targets, filler: filler)
    }

    /// The kind's default config, a fresh seed and the environment overrides.
    func config(for kind: GameKind) -> GameConfig {
        var config = kind.defaultConfig
        config.order = .shuffled(seed: environment.seed())
        environment.overrides(kind, &config)
        return config
    }

    func makeClock() -> any GameClock {
        environment.makeClock()
    }

    func roundStarted(_ kind: GameKind) {
        logger.log(.gameStarted, [.game: .name(kind)])
    }

    /// A closed round records nothing: no best, no misses, no knowledge, no streak.
    func roundAbandoned(_ abandon: GameAbandon) {
        logger.log(.gameAbandoned, [.game: .name(abandon.kind), .count: .int(abandon.answers)])
    }

    /// Records a finished round: the personal best, then the knowledge steps, misses and green credit
    /// (`DailyStudyStore.recordGameRound`), then the achievement, then the log. `poolWords` are the words the
    /// round was built from (resolved by `uuid`). `dayStatus` is read before and after the word write.
    func finish(_ result: GameResult, poolWords: [Word], workspaceID: UUID,
                dayStatus: () -> DailyStudyStore.DayStatus, context: ModelContext,
                now: Date = .now) -> GameFinish {
        var nextBook = book
        let outcome = nextBook.add(result.score, kind: result.kind, workspaceID: workspaceID, at: now)
        book = nextBook
        do {
            try logger.logged("game_records.save") { try repository.save(nextBook) }
        } catch {
            // The in-memory record stays; the failure is already logged.
        }
        let history = nextBook.record(for: result.kind, workspaceID: workspaceID).history.map(\.score)

        let wordsByID = Dictionary(poolWords.compactMap { word in word.uuid.map { ($0, word) } },
                                   uniquingKeysWith: { first, _ in first })
        let steps = result.knowledgeSteps
        let orderedIDs = (result.correctWordIDs + result.missedWordIDs).reduce(into: [UUID]()) {
            if !$0.contains($1) { $0.append($1) }
        }
        let stepWords: [(word: Word, quarters: Int)] = orderedIDs.compactMap { id in
            guard let word = wordsByID[id], let quarters = steps[id] else { return nil }
            return (word, quarters)
        }
        let missed = result.missedWordIDs.compactMap { wordsByID[$0] }

        var green: [GameMissedWord] = []
        var planCredit: Int?
        var beyondPlan: Int?
        var failed = false
        if !stepWords.isEmpty || !missed.isEmpty {
            let before = dayStatus()
            do {
                let effect = try dailyStudy.recordGameRound(steps: stepWords, missed: missed, context: context,
                                                            now: now)
                let after = dayStatus()
                green = effect.newlyGreen.compactMap { id in
                    stepWords.first { $0.word.persistentModelID == id }
                        .map { GameMissedWord(term: $0.word.term, translation: $0.word.translation) }
                }
                if after.slots != nil {
                    planCredit = after.progress.completed - before.progress.completed
                    beyondPlan = after.gameBeyondPlan - before.gameBeyondPlan
                }
            } catch {
                failed = true
            }
        } else {
            let status = dayStatus()
            if status.slots != nil { (planCredit, beyondPlan) = (0, 0) }
        }
        achievements?.record(.gameFinished, now: now)
        logger.log(.gameFinished, [
            .game: .name(result.kind),
            .scoreBucket: .int(Self.scoreBucket(result)),
            .record: .bool(outcome.isNewRecord),
            .missed: .int(missed.count),
            .green: .int(green.count),
            .count: .int(result.stats.answerCount)
        ])
        return GameFinish(
            isNewRecord: outcome.isNewRecord, previousBest: outcome.previousBest, history: history,
            missedWords: missed.map { GameMissedWord(term: $0.term, translation: $0.translation) },
            greenWords: green, planCredit: planCredit, beyondPlan: beyondPlan, progressSaveFailed: failed)
    }

    /// `min(score / 100, 100)`, or `min(moves, 99)` for Memory: coarse on purpose.
    static func scoreBucket(_ result: GameResult) -> Int {
        result.kind == .memory ? min(result.score, 99) : min(result.score / 100, 100)
    }
}
