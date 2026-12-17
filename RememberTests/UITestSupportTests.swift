#if DEBUG
import XCTest
import SwiftData
@testable import Remember

@MainActor
final class UITestSupportTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: UITestLaunchConfiguration.defaultsSuite)
        super.tearDown()
    }

    /// Returns the container too: the context must not outlive it.
    private func seeded(_ fixture: UITestFixture) throws -> ModelContainer {
        let container = try ModelContainer(for: AppSchema.schema,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        try fixture.seed(into: container.mainContext, now: now)
        return container
    }

    private func words(_ container: ModelContainer) throws -> [Word] {
        try container.mainContext.fetch(FetchDescriptor<Word>())
    }

    // MARK: Fixtures

    func testFixtureNamesArePinned() {
        // The UI-test E2ETestCase.Fixture enum mirrors these raw values.
        XCTAssertEqual(UITestFixture.allCases.map(\.rawValue),
                       ["empty", "basicVocabulary", "dueForReview", "foldersOrdered", "freshInstall",
                        "multiWorkspace", "sameScriptWorkspace", "syncedVocabulary", "studyProgress", "dailyPlan", "catalogStart", "catalogSets", "guidedSession",
                        "guidedCatalog", "todayBatches", "folderPlanDone", "offPlanDue", "wordGames", "streakHistory"])
        XCTAssertEqual(UITestSyncState.allCases.map(\.rawValue),
                       ["empty", "remoteVocabulary", "failsOnce", "linkedToOtherAccount", "linkedToTestAccount", "linkedFailsOnce",
                        "linkedToOtherAccountSynced", "syncedThenRemoteChanges",
                        "remoteWorkspaces", "deletedPairOnServer"])
    }

    func testEmptyFixtureHasNoData() throws {
        let container = try seeded(.empty)
        XCTAssertEqual(try words(container).count, 0)
        XCTAssertEqual(try FolderStore.folders(in: container.mainContext).count, 0)
    }

    func testBasicVocabularyHasFiveLearnedWords() throws {
        let container = try seeded(.basicVocabulary)
        let all = try words(container)
        XCTAssertEqual(all.count, 5)
        XCTAssertEqual(all.filter { $0.dueDate <= now }.count, 0)
        XCTAssertEqual(Set(all.map(\.polish)), ["kot", "dom", "woda", "chleb", "książka"])
    }

    func testDueForReviewHasExactlyTwoDueWords() throws {
        let container = try seeded(.dueForReview)
        let all = try words(container)
        XCTAssertEqual(all.count, 5)
        XCTAssertEqual(Set(all.filter { $0.dueDate <= now }.map(\.polish)), ["jabłko", "okno"])
    }

    func testDueForReviewSplitIsTwoReviewsWithDefaultPlan() throws {
        let container = try seeded(.dueForReview)
        let all = try words(container)
        let store = DailyStudyStore(repository: InMemoryDailyActivityRepository(), now: now)
        let planned = store.plannedNewWordCount(goalMinutes: DailyPlan.defaultMinutes, words: all, now: now)
        XCTAssertEqual(store.planSplit(for: all, plannedNewWords: planned, now: now),
                       DailyStudyStore.PlanSplit(reviews: 2, newWords: 0))
        XCTAssertEqual(store.progress(for: all, plannedNewWords: planned, now: now), .init(completed: 0, remaining: 2))
    }

    /// Pins the QuizFlowTests baseline: Today reads "0 of 0" before the quiz, and each answer moves it.
    func testBasicVocabularyQuizAnswersDriveTodayProgress() throws {
        let container = try seeded(.basicVocabulary)
        let all = try words(container)
        let store = DailyStudyStore(repository: InMemoryDailyActivityRepository(), now: now)
        let planned = store.plannedNewWordCount(goalMinutes: DailyPlan.defaultMinutes, words: all, now: now)
        XCTAssertEqual(store.progress(for: all, plannedNewWords: planned, now: now), .init(completed: 0, remaining: 0))
        for word in all.prefix(2) {
            _ = try store.recordPracticeAnswer(word: word, answer: .choice(isCorrect: true),
                                               exercise: .quiz, context: container.mainContext, now: now)
        }
        for word in all.dropFirst(2) {
            _ = try store.recordPracticeAnswer(word: word, answer: .choice(isCorrect: false),
                                               exercise: .quiz, context: container.mainContext, now: now)
        }
        XCTAssertEqual(store.progress(for: all, plannedNewWords: planned, now: now), .init(completed: 2, remaining: 3))
    }

    func testStudyProgressBucketsForecastAndHardWordsPerScope() throws {
        let container = try seeded(.studyProgress)
        let all = try words(container)
        let memberships = MembershipIndex(try container.mainContext.fetch(FetchDescriptor<FolderMembership>()))
        let calendar = Calendar.autoupdatingCurrent

        XCTAssertEqual(all.count, 10)
        XCTAssertEqual(StudyProgress.breakdown(all), .init(new: 4, learning: 3, learned: 3))
        XCTAssertEqual(StudyProgress.forecast(all, now: now, calendar: calendar), .init(tomorrow: 1, week: 2))
        XCTAssertEqual(StudyProgress.hardWords(all).map(\.polish), ["przyzwyczajenie"])
        let hard = try XCTUnwrap(all.first { $0.polish == "przyzwyczajenie" })
        XCTAssertEqual(hard.dueDate, now.addingTimeInterval(-86_400), "exactly one day overdue")
        XCTAssertEqual(all.filter { $0.dueDate <= now }.count, 5)

        let lesson1 = FolderStore.words(all, in: UITestFixture.lesson1ID, memberships: memberships)
        XCTAssertEqual(Set(lesson1.map(\.polish)), ["kot", "dom", "chleb"])
        XCTAssertEqual(StudyProgress.breakdown(lesson1), .init(new: 0, learning: 1, learned: 2))
        XCTAssertTrue(StudyProgress.hardWords(lesson1).isEmpty)
        let lesson2 = FolderStore.words(all, in: UITestFixture.lesson2ID, memberships: memberships)
        XCTAssertEqual(Set(lesson2.map(\.polish)), ["jabłko", "mleko", "ser", "ryba"])
        XCTAssertEqual(StudyProgress.breakdown(lesson2), .init(new: 4, learning: 0, learned: 0))
        XCTAssertEqual(try container.mainContext.fetch(FetchDescriptor<WordFolder>()).map(\.name).sorted(),
                       ["Урок 1", "Урок 2"])
    }

    func testFoldersOrderedSortsByOrderAndAssignsMemberships() throws {
        let container = try seeded(.foldersOrdered)
        XCTAssertEqual(try FolderStore.folders(in: container.mainContext).map(\.name),
                       ["Урок 1", "Урок 2", "Урок 3"])
        let index = MembershipIndex(try container.mainContext.fetch(FetchDescriptor<FolderMembership>()))
        let byPolish = Dictionary(uniqueKeysWithValues: try words(container).map {
            ($0.polish, $0.uuid.map { index.folderIDs(of: $0) } ?? []) })
        XCTAssertEqual(byPolish["kot"], [UITestFixture.lesson1ID])
        XCTAssertEqual(byPolish["dom"], [UITestFixture.lesson1ID])
        XCTAssertEqual(byPolish["woda"], [UITestFixture.lesson2ID])
        XCTAssertEqual(byPolish["chleb"], [])
        XCTAssertTrue(try words(container).allSatisfy { $0.folderIDs.isEmpty }, "the legacy array stays frozen")
        XCTAssertTrue(try container.mainContext.fetch(FetchDescriptor<FolderMembership>())
            .allSatisfy { $0.workspaceID == WorkspaceID.legacy })
    }

    func testEveryPlainFixtureSeedsExactlyOneLegacyWorkspaceAndAssignsIt() throws {
        for fixture in UITestFixture.allCases where ![.freshInstall, .multiWorkspace, .sameScriptWorkspace].contains(fixture) {
            let container = try seeded(fixture)
            let workspaces = try container.mainContext.fetch(FetchDescriptor<Workspace>())
            XCTAssertEqual(workspaces.map(\.id), [WorkspaceID.legacy], "\(fixture)")
            XCTAssertEqual(workspaces.map(\.termLanguageCode), ["pl"], "\(fixture)")
            XCTAssertEqual(workspaces.map(\.translationLanguageCode), ["ru"], "\(fixture)")
            XCTAssertTrue(try words(container).allSatisfy { $0.workspaceID == WorkspaceID.legacy }, "\(fixture)")
            let folders = try container.mainContext.fetch(FetchDescriptor<WordFolder>())
            XCTAssertTrue(folders.allSatisfy { $0.workspaceID == WorkspaceID.legacy }, "\(fixture)")
        }
    }

    func testCatalogStartSeedsPolishRussianWithGoalFiveAndNothingElse() throws {
        let container = try seeded(.catalogStart)
        let workspaces = try container.mainContext.fetch(FetchDescriptor<Workspace>())
        XCTAssertEqual(workspaces.map(\.id), [WorkspaceID.legacy])
        XCTAssertEqual(workspaces.first?.dailyMinutes, 5)
        XCTAssertEqual(try words(container).count, 0)
        XCTAssertEqual(try container.mainContext.fetch(FetchDescriptor<WordFolder>()).count, 0)
    }

    func testCatalogSetsSeedsTheFoodSetWithKnownLearningAndOwnWords() throws {
        let container = try seeded(.catalogSets)
        let workspace = try XCTUnwrap(container.mainContext.fetch(FetchDescriptor<Workspace>()).first)
        XCTAssertEqual(workspace.dailyMinutes, 5)
        XCTAssertEqual(workspace.catalogTopicIDs, ["travel"])
        let all = try words(container)
        XCTAssertEqual(Set(all.map(\.polish)), ["woda", "chleb", "kot", "książka", "mleko"])
        XCTAssertEqual(all.filter { $0.catalogEntryID != nil }.map { $0.catalogEntryID! }.sorted(),
                       ["bread.noun", "water.noun"])
        let folders = try container.mainContext.fetch(FetchDescriptor<WordFolder>())
        XCTAssertEqual(folders.count, 1)
        let food = CatalogSetKey(level: .a1, topic: .food)
        XCTAssertEqual(folders.first?.id, CatalogFolderID.make(workspaceID: workspace.id, set: food))
        XCTAssertEqual(folders.first?.catalogSet, food)
        let memberships = try container.mainContext.fetch(FetchDescriptor<FolderMembership>())
        XCTAssertEqual(memberships.count, 2)
        XCTAssertTrue(memberships.allSatisfy { $0.folderID == folders.first?.id })
    }

    func testCatalogSetsWithTheSampleCatalogHasTheExpectedPlanAndSets() throws {
        let container = try seeded(.catalogSets)
        let workspace = try XCTUnwrap(WorkspaceCatalog.workspaces(in: container.mainContext).first)
        let option = WorkspaceStore.Option(id: workspace.id, termCode: workspace.termLanguageCode,
                                           translationCode: workspace.translationLanguageCode,
                                           sortOrder: workspace.sortOrder, dailyMinutes: workspace.dailyMinutes,
                                           catalogTopicIDs: workspace.catalogTopicIDs)
        let all = try words(container)
        let catalog = CatalogStore(source: UITestCatalog.sample.makeSource())
        let study = DailyStudyStore(repository: InMemoryDailyActivityRepository(), now: now)
        let plan = study.todayPlan(
            goalMinutes: option.goalMinutes, workspaceWords: all, includesCatalog: true,
            catalogEntries: { catalog.entries(for: option, storedWords: all, excluding: [], limit: $0) }, now: now)
        XCTAssertEqual(plan.quota, DailyPlan.NewWordQuota(own: 2, catalog: 3))
        XCTAssertEqual(plan.intros.first?.term, "pociąg", "the selected topic comes first")
        let sets = catalog.setSummaries(for: option, storedWords: all)
        let food = try XCTUnwrap(sets.first { $0.set.topic == .food })
        XCTAssertEqual([food.met, food.total, food.known, food.learning], [2, 3, 1, 1])
        let nature = CatalogSetKey(level: .a1, topic: .nature)
        XCTAssertEqual(study.setAction(setWords: catalog.setWords(for: option, set: nature, storedWords: all),
                                       availableEntries: catalog.setEntries(for: option, set: nature, storedWords: all,
                                                                            excluding: [], limit: 1).count, now: now),
                       .done)
        XCTAssertEqual(CatalogSetProgress.carouselOrder(sets, selected: option.catalogTopics).map(\.set.topic),
                       [.travel, .food, .nature, .home, .people])
    }

    func testGuidedSessionPlansExactlyTheFreshWord() throws {
        let container = try seeded(.guidedSession)
        let workspace = try XCTUnwrap(WorkspaceCatalog.workspaces(in: container.mainContext).first)
        XCTAssertEqual(workspace.dailyMinutes, 5)
        let all = try words(container)
        XCTAssertEqual(all.filter(\.isActive).count, 4)
        XCTAssertEqual(all.filter(DailyPlan.isNew).map(\.polish), ["kot"])
        XCTAssertEqual(all.filter { $0.dueDate <= now && !DailyPlan.isNew($0) }.count, 0, "nothing is due")
        let study = DailyStudyStore(repository: InMemoryDailyActivityRepository(), now: now)
        let plan = study.sessionPlan(.today, workspaceID: nil, workspaceWords: all, scopeWords: all, includesCatalog: false,
                                     goalMinutes: 5, catalogEntries: { _, _ in [] }, setWords: { _ in [] },
                                     now: now)
        XCTAssertEqual(plan.words.map(\.polish), ["kot"])
        XCTAssertTrue(plan.intros.isEmpty)
        XCTAssertFalse(plan.isFreePractice)
    }

    func testGuidedCatalogLeavesOnlyWaterAsTheIntro() throws {
        let container = try seeded(.guidedCatalog)
        let workspace = try XCTUnwrap(WorkspaceCatalog.workspaces(in: container.mainContext).first)
        XCTAssertEqual(workspace.dailyMinutes, 5)
        let option = WorkspaceStore.Option(id: workspace.id, termCode: workspace.termLanguageCode,
                                           translationCode: workspace.translationLanguageCode,
                                           sortOrder: workspace.sortOrder, dailyMinutes: workspace.dailyMinutes,
                                           catalogTopicIDs: workspace.catalogTopicIDs)
        let all = try words(container)
        XCTAssertEqual(all.filter(\.isActive).map(\.polish).sorted(), ["chleb", "dom", "kot"])
        XCTAssertEqual(all.filter { !$0.isActive }.compactMap(\.catalogEntryID).sorted(),
                       ["apple.noun", "mother.noun", "train.noun"])
        let catalog = CatalogStore(source: UITestCatalog.sample.makeSource())
        let study = DailyStudyStore(repository: InMemoryDailyActivityRepository(), now: now)
        let plan = study.todayPlan(
            goalMinutes: option.goalMinutes, workspaceWords: all, includesCatalog: true,
            catalogEntries: { catalog.entries(for: option, storedWords: all, excluding: [], limit: $0) }, now: now)
        XCTAssertEqual(plan.intros.map(\.id), ["water.noun"])
        XCTAssertFalse(plan.catalogHasMoreBeyondPlan)
    }

    func testParsesCatalogAndUndoSeconds() throws {
        XCTAssertEqual(try UITestLaunchConfiguration.parse([UITestLaunchConfiguration.catalogKey: "sample"])?.catalog,
                       .sample)
        XCTAssertEqual(try UITestLaunchConfiguration.parse([UITestLaunchConfiguration.catalogKey: "sample"])?.fixture,
                       .empty, "a catalog alone implies .empty")
        XCTAssertEqual(try UITestLaunchConfiguration.parse([UITestLaunchConfiguration.fixtureKey: "empty"])?.catalog,
                       UITestCatalog.none, "the default is no catalog")
        XCTAssertThrowsError(try UITestLaunchConfiguration.parse([UITestLaunchConfiguration.catalogKey: "huge"])) {
            XCTAssertEqual($0 as? UITestLaunchConfiguration.ParseError, .unknownCatalog("huge"))
        }
        let env = { (value: String) in [UITestLaunchConfiguration.fixtureKey: "empty",
                                        UITestLaunchConfiguration.undoSecondsKey: value] }
        XCTAssertEqual(try UITestLaunchConfiguration.parse(env("120"))?.undoSeconds, 120)
        for bad in ["0", "abc", "601", "-3"] {
            XCTAssertThrowsError(try UITestLaunchConfiguration.parse(env(bad)), bad) {
                XCTAssertEqual($0 as? UITestLaunchConfiguration.ParseError, .invalidUndoSeconds(bad))
            }
        }
    }

    func testSampleCatalogDecodesAndJoinsOnlyPolishRussian() throws {
        let store = CatalogStore(source: UITestCatalog.sample.makeSource())
        let joined = try XCTUnwrap(store.catalog(term: "pl", translation: "ru"))
        XCTAssertEqual(joined.entries.map(\.term).prefix(2), ["woda", "dom"])
        XCTAssertEqual(joined.entries.count, 7)
        XCTAssertNil(store.catalog(term: "de", translation: "ru"))
        XCTAssertFalse(CatalogStore(source: UITestCatalog.none.makeSource()).hasCatalog(.polishRussian))
    }

    func testFreshInstallSeedsNothingNotEvenAWorkspace() throws {
        let container = try seeded(.freshInstall)
        XCTAssertEqual(try container.mainContext.fetch(FetchDescriptor<Workspace>()).count, 0)
        XCTAssertEqual(try words(container).count, 0)
        XCTAssertEqual(try container.mainContext.fetch(FetchDescriptor<WordFolder>()).count, 0)
    }

    func testSameScriptWorkspaceIsAnEmptyEnglishPolishPair() throws {
        let container = try seeded(.sameScriptWorkspace)
        let workspaces = try WorkspaceCatalog.workspaces(in: container.mainContext)
        XCTAssertEqual(workspaces.map(\.id), [WorkspaceID.make(term: "en", translation: "pl")])
        XCTAssertEqual(try words(container).count, 0)
        let pair = try XCTUnwrap(LanguagePair(termCode: "en", translationCode: "pl"))
        XCTAssertTrue(pair.isSameScript, "the direction control appears")
    }

    func testMultiWorkspaceHasPolishFirstAndScopedWordsAndFolders() throws {
        let container = try seeded(.multiWorkspace)
        let context = container.mainContext
        let german = WorkspaceID.make(term: "de", translation: "ru")
        let workspaces = try WorkspaceCatalog.workspaces(in: context)
        XCTAssertEqual(workspaces.map(\.id), [WorkspaceID.legacy, german])
        XCTAssertEqual(workspaces.map(\.sortOrder), [0, 1])
        let all = try words(container)
        XCTAssertEqual(Set(WorkspaceScope.words(all, workspaceID: WorkspaceID.legacy).map(\.term)),
                       ["kot", "dom", "woda", "chleb", "książka"])
        XCTAssertEqual(Set(WorkspaceScope.words(all, workspaceID: german).map(\.term)), ["das Haus", "lernen"],
                       "German keeps its case")
        let folders = try context.fetch(FetchDescriptor<WordFolder>())
        XCTAssertEqual(WorkspaceScope.folders(folders, workspaceID: WorkspaceID.legacy).map(\.name), ["Урок 1"])
        XCTAssertEqual(WorkspaceScope.folders(folders, workspaceID: german).map(\.name), ["Lektion 1"])
        let index = MembershipIndex(try context.fetch(FetchDescriptor<FolderMembership>()))
        let byTerm = Dictionary(uniqueKeysWithValues: all.map { ($0.term, $0.uuid.map { index.folderIDs(of: $0) } ?? []) })
        XCTAssertEqual(byTerm["kot"], [UITestFixture.lesson1ID])
        XCTAssertEqual(byTerm["dom"], [UITestFixture.lesson1ID])
        XCTAssertEqual(byTerm["das Haus"], [UITestFixture.lektion1ID])
        XCTAssertEqual(byTerm["lernen"], [])
        let memberships = try context.fetch(FetchDescriptor<FolderMembership>())
        XCTAssertTrue(memberships.filter { $0.folderID == UITestFixture.lektion1ID }.allSatisfy { $0.workspaceID == german })
    }

    // MARK: Launch configuration

    func testParseWithoutKeysIsNil() throws {
        XCTAssertNil(try UITestLaunchConfiguration.parse([:]))
        XCTAssertNil(try UITestLaunchConfiguration.parse(["UITEST_PREFILL": ""]))
    }

    func testPrefillImpliesEmptyFixture() throws {
        let configuration = try XCTUnwrap(UITestLaunchConfiguration.parse(["UITEST_PREFILL": "x"]))
        XCTAssertEqual(configuration.fixture, .empty)
        XCTAssertEqual(configuration.prefill, "x")
    }

    func testParseFixtureWithoutPrefill() throws {
        let configuration = try XCTUnwrap(UITestLaunchConfiguration.parse(["UITEST_FIXTURE": "dueForReview"]))
        XCTAssertEqual(configuration.fixture, .dueForReview)
        XCTAssertNil(configuration.prefill)
    }

    func testUnknownFixtureThrowsNamingTheValue() {
        XCTAssertThrowsError(try UITestLaunchConfiguration.parse(["UITEST_FIXTURE": "nope"])) { error in
            XCTAssertEqual(error as? UITestLaunchConfiguration.ParseError, .unknownFixture("nope"))
            XCTAssertTrue(error.localizedDescription.contains("nope"))
        }
    }

    func testParseSyncState() throws {
        let configuration = try XCTUnwrap(UITestLaunchConfiguration.parse(
            ["UITEST_FIXTURE": "syncedVocabulary", "UITEST_SYNC": "syncedThenRemoteChanges"]))
        XCTAssertEqual(configuration.fixture, .syncedVocabulary)
        XCTAssertEqual(configuration.sync, .syncedThenRemoteChanges)
        XCTAssertEqual(try XCTUnwrap(UITestLaunchConfiguration.parse(["UITEST_FIXTURE": "empty"])).sync, .empty)
        let syncOnly = try XCTUnwrap(UITestLaunchConfiguration.parse(["UITEST_SYNC": "failsOnce"]))
        XCTAssertEqual(syncOnly.fixture, .empty, "a sync value without a fixture implies .empty")
        XCTAssertEqual(syncOnly.sync, .failsOnce)
    }

    func testUnknownSyncStateThrowsNamingTheValue() {
        XCTAssertThrowsError(try UITestLaunchConfiguration.parse(["UITEST_SYNC": "nope"])) { error in
            XCTAssertEqual(error as? UITestLaunchConfiguration.ParseError, .unknownSyncState("nope"))
            XCTAssertTrue(error.localizedDescription.contains("nope"))
        }
    }

    func testParseQuickAction() throws {
        let configuration = try XCTUnwrap(UITestLaunchConfiguration.parse(["UITEST_QUICK_ACTION": "scan-text"]))
        XCTAssertEqual(configuration.quickAction, .scanText)
        XCTAssertEqual(configuration.fixture, .empty, "a quick action without a fixture implies .empty")
        XCTAssertNil(try XCTUnwrap(UITestLaunchConfiguration.parse(["UITEST_FIXTURE": "empty"])).quickAction)
    }

    func testUnknownQuickActionThrowsNamingTheValue() {
        XCTAssertThrowsError(try UITestLaunchConfiguration.parse(["UITEST_QUICK_ACTION": "nope"])) { error in
            XCTAssertEqual(error as? UITestLaunchConfiguration.ParseError, .unknownQuickAction("nope"))
            XCTAssertTrue(error.localizedDescription.contains("nope"))
        }
    }

    // MARK: Sync fixtures

    func testSyncedVocabularyHasFixedIDsAndCleanRows() throws {
        let container = try seeded(.syncedVocabulary)
        let all = try words(container)
        XCTAssertEqual(all.count, 5)
        XCTAssertEqual(Set(all.compactMap(\.uuid)), Set(UITestFixture.syncedWordIDs))
        let kot = try XCTUnwrap(all.first { $0.polish == "kot" })
        let dom = try XCTUnwrap(all.first { $0.polish == "dom" })
        XCTAssertEqual(kot.uuid, UITestFixture.syncedWordIDs[0])
        XCTAssertEqual(dom.uuid, UITestFixture.syncedWordIDs[1])
        for word in all {
            XCTAssertFalse(word.isSyncDirty, word.polish)
            XCTAssertEqual(word.serverUpdatedAt, UITestFixture.truncatedToMillis(word.createdAt))
        }
        XCTAssertEqual(Set(all.map(\.polish)), ["kot", "dom", "woda", "chleb", "książka"])
    }

    func testSyncedThenRemoteChangesMirrorsTheSyncedFixtureExactly() throws {
        let container = try seeded(.syncedVocabulary)
        let remote = UITestSyncState.syncedThenRemoteChanges.makeRemote(now: now)
        let owner = StaticAuthBackend.testAccount.userID
        XCTAssertEqual(remote.currentUserID, owner)
        XCTAssertEqual(remote.server.words.count, 5)
        for word in try words(container) {
            let row = try XCTUnwrap(remote.word(id: try XCTUnwrap(word.uuid), userID: owner), word.polish)
            XCTAssertEqual(row.term, word.polish)
            XCTAssertEqual(row.translation, word.russian)
            XCTAssertEqual(row.updatedAt, word.serverUpdatedAt)
            XCTAssertEqual(row.createdAt, word.createdAt)
            XCTAssertEqual(row.dueDate, word.dueDate)
            XCTAssertEqual(row.category, word.category.stableID)
            XCTAssertEqual(row.enteredSide, word.sourceLanguageCode == "ru" ? "translation" : "term")
            XCTAssertEqual(row.repetitions, word.repetitions)
            XCTAssertEqual(row.intervalDays, word.intervalDays)
            XCTAssertNil(row.deletedAt)
        }
        let defaults = UserDefaults(suiteName: "UITestSupportTests.sync")!
        defaults.removePersistentDomain(forName: "UITestSupportTests.sync")
        let repository = UserDefaultsSyncStateRepository(defaults: defaults)
        UITestSyncState.syncedThenRemoteChanges.seedState(into: repository, now: now)
        let state = repository.load()
        XCTAssertEqual(state.linkedAccountID, owner)
        let newest = try XCTUnwrap(remote.server.words.values.max { $0.updatedAt < $1.updatedAt })
        XCTAssertEqual(state.wordsCursor, SyncCursor(updatedAt: newest.updatedAt, id: newest.id))
    }

    func testSyncedVocabularyWorkspaceIsCleanAndMirrorsTheServerCopy() throws {
        let container = try seeded(.syncedVocabulary)
        let workspace = try XCTUnwrap(container.mainContext.fetch(FetchDescriptor<Workspace>()).first)
        XCTAssertFalse(workspace.isSyncDirty)
        let remote = UITestSyncState.syncedThenRemoteChanges.makeRemote(now: now)
        let owner = StaticAuthBackend.testAccount.userID
        let server = try XCTUnwrap(remote.workspace(id: WorkspaceID.legacy, userID: owner))
        XCTAssertEqual(server.updatedAt, workspace.serverUpdatedAt)
        XCTAssertEqual([server.termLanguage, server.translationLanguage], ["pl", "ru"])
        let defaults = UserDefaults(suiteName: "UITestSupportTests.workspaceCursor")!
        defaults.removePersistentDomain(forName: "UITestSupportTests.workspaceCursor")
        let repository = UserDefaultsSyncStateRepository(defaults: defaults)
        UITestSyncState.syncedThenRemoteChanges.seedState(into: repository, now: now)
        XCTAssertEqual(repository.load().workspacesCursor, SyncCursor(updatedAt: server.updatedAt, id: server.id))
    }

    func testRemoteVocabularyServerHoldsTheWorkspaceFolderAndMembership() throws {
        let remote = UITestSyncState.remoteVocabulary.makeRemote(now: now)
        let owner = StaticAuthBackend.testAccount.userID
        XCTAssertEqual(remote.server.workspaces.count, 1)
        XCTAssertEqual(remote.server.memberships.count, 1)
        XCTAssertTrue(remote.server.folders.values.allSatisfy { $0.workspaceID == WorkspaceID.legacy })
        XCTAssertTrue(remote.server.workspaces.values.allSatisfy { $0.userID == owner })
    }

    func testRemoteWorkspacesServerHoldsGermanFirstAndPolishSecond() throws {
        let remote = UITestSyncState.remoteWorkspaces.makeRemote(now: now)
        let owner = StaticAuthBackend.testAccount.userID
        let german = WorkspaceID.make(term: "de", translation: "ru")
        let rows = remote.server.workspaces.values.sorted { $0.sortOrder < $1.sortOrder }
        XCTAssertEqual(rows.map(\.id), [german, WorkspaceID.legacy])
        XCTAssertEqual(rows.map(\.sortOrder), [0, 1])
        XCTAssertEqual(Set(remote.server.words.values.filter { $0.workspaceID == german }.map(\.term)), ["das Haus"])
        XCTAssertEqual(Set(remote.server.words.values.filter { $0.workspaceID == WorkspaceID.legacy }.map(\.term)),
                       ["most", "ser"])
        var known = KnownRemoteIDs(workspaceIDs: [german, WorkspaceID.legacy])
        for row in remote.server.words.values {
            known.words[row.id] = row.workspaceID
            XCTAssertNoThrow(try RemoteRecordValidator.validate(row, ownerID: owner, known: known, now: now))
        }
        for row in rows {
            XCTAssertNoThrow(try RemoteRecordValidator.validate(row, ownerID: owner, now: now))
        }
    }

    func testRemoteWorkspacesSeedsNoLocalLinkState() {
        let defaults = UserDefaults(suiteName: "UITestSupportTests.remoteWorkspaces")!
        defaults.removePersistentDomain(forName: "UITestSupportTests.remoteWorkspaces")
        let repository = UserDefaultsSyncStateRepository(defaults: defaults)
        UITestSyncState.remoteWorkspaces.seedState(into: repository, now: now)
        XCTAssertNil(repository.load().linkedAccountID)
    }

    func testScriptedChangesAreArmedOnceAndAreNewer() throws {
        let remote = UITestSyncState.syncedThenRemoteChanges.makeRemote(now: now)
        let owner = StaticAuthBackend.testAccount.userID
        let ids = UITestFixture.syncedWordIDs
        let before = try XCTUnwrap(remote.word(id: ids[1], userID: owner)).updatedAt
        remote.armScriptedChanges()
        let dom = try XCTUnwrap(remote.word(id: ids[1], userID: owner))
        let kot = try XCTUnwrap(remote.word(id: ids[0], userID: owner))
        XCTAssertNotNil(dom.deletedAt)
        XCTAssertGreaterThan(dom.updatedAt, before)
        XCTAssertEqual(kot.translation, "котик")
        let stamp = kot.updatedAt
        remote.armScriptedChanges()
        XCTAssertEqual(remote.word(id: ids[0], userID: owner)?.updatedAt, stamp, "arming applies only once")
    }

    func testRemoteVocabularySeedContentsAndOwner() throws {
        let remote = UITestSyncState.remoteVocabulary.makeRemote(now: now)
        let owner = StaticAuthBackend.testAccount.userID
        XCTAssertEqual(Set(remote.server.words.values.map(\.term)), ["most", "ser", "kot"])
        XCTAssertTrue(remote.server.words.values.allSatisfy { $0.userID == owner })
        let folder = try XCTUnwrap(remote.folder(id: UITestSyncState.cloudFolderID, userID: owner))
        XCTAssertEqual(folder.name, "Из облака")
        let most = try XCTUnwrap(remote.server.words.values.first { $0.term == "most" })
        XCTAssertNotNil(remote.membership(wordID: most.id, folderID: UITestSyncState.cloudFolderID, userID: owner),
                        "the cloud word sits in the cloud folder through a membership row")
        // Every seeded row passes the validator that real pulls use.
        var known = KnownRemoteIDs(workspaceIDs: [WorkspaceID.legacy])
        for row in remote.server.words.values { known.words[row.id] = row.workspaceID }
        known.folders[UITestSyncState.cloudFolderID] = WorkspaceID.legacy
        for row in remote.server.words.values {
            XCTAssertNoThrow(try RemoteRecordValidator.validate(row, ownerID: owner, known: known, now: now))
        }
        for row in remote.server.workspaces.values {
            XCTAssertNoThrow(try RemoteRecordValidator.validate(row, ownerID: owner, now: now))
        }
        for row in remote.server.memberships.values {
            XCTAssertNoThrow(try RemoteRecordValidator.validate(row, ownerID: owner, known: known, now: now))
        }
    }

    func testLinkedToOtherAccountSeedsAMismatchingLink() {
        let defaults = UserDefaults(suiteName: "UITestSupportTests.mismatch")!
        defaults.removePersistentDomain(forName: "UITestSupportTests.mismatch")
        let repository = UserDefaultsSyncStateRepository(defaults: defaults)
        UITestSyncState.linkedToOtherAccount.seedState(into: repository, now: now)
        let linked = repository.load().linkedAccountID
        XCTAssertEqual(linked, UITestSyncState.otherAccountID)
        XCTAssertNotEqual(linked, StaticAuthBackend.testAccount.userID)
        UITestSyncState.empty.seedState(into: repository, now: now)
        XCTAssertEqual(repository.load().linkedAccountID, linked, "empty seeds nothing")
    }

    func testFailsOnceFailsTheFirstCallOnly() async throws {
        let remote = UITestSyncState.failsOnce.makeRemote(now: now)
        let owner = StaticAuthBackend.testAccount.userID
        do {
            _ = try await remote.fetchWords(ownerID: owner, after: nil, limit: 10)
            XCTFail("the first call must fail")
        } catch {
            XCTAssertEqual((error as? URLError)?.code, .notConnectedToInternet)
        }
        let rows = try await remote.fetchWords(ownerID: owner, after: nil, limit: 10)
        XCTAssertTrue(rows.isEmpty)
    }

    // MARK: Translation stub

    func testStubTranslatesRussianToPolishWithoutCyrillic() {
        let hello = UITestTranslationStub.translate("Привет ", from: .russian, to: .polish)
        let dog = UITestTranslationStub.translate("собака", from: .russian, to: .polish)
        XCTAssertEqual(hello, "cześć")
        XCTAssertEqual(dog, "pies")
        for value in [hello, dog] {
            XCTAssertNil(value.range(of: "[а-яА-ЯёЁ]", options: .regularExpression))
        }
    }

    func testStubTranslatesPolishToRussianAndFallsBack() {
        XCTAssertEqual(UITestTranslationStub.translate("dom", from: .polish, to: .russian), "дом")
        XCTAssertEqual(UITestTranslationStub.translate("zzz", from: .russian, to: .polish), "słowo")
        XCTAssertEqual(UITestTranslationStub.translate("zzz", from: .polish, to: .russian), "слово")
    }

    func testStubIsKeyedByTheTargetLanguage() {
        XCTAssertEqual(UITestTranslationStub.translate("дом", from: .russian, to: .german), "das Haus")
        XCTAssertEqual(UITestTranslationStub.translate("учить", from: .russian, to: .german), "lernen")
        XCTAssertEqual(UITestTranslationStub.translate("dom", from: .polish, to: .english), "house")
        XCTAssertEqual(UITestTranslationStub.translate("house", from: .english, to: .polish), "dom")
    }

    func testStubAlternativesFlowThroughRealMerge() {
        let pair = TranslationPair(source: .polish, target: .russian)
        let groups = UITestTranslationStub.alternatives("dom", pair: pair)
        XCTAssertEqual(groups.count, 2)
        let merged = TranslationAlternatives.merge(primary: "дом", groups: groups, sourceText: "dom", pair: pair)
        XCTAssertTrue(merged.map(\.text).contains("жилище"))
        XCTAssertEqual(UITestTranslationStub.alternatives("unknown", pair: pair), [[], []])
    }

    // MARK: AppResources

    func testUITestResourcesWipeDefaultsAndSeedFixture() throws {
        let suite = UITestLaunchConfiguration.defaultsSuite
        UserDefaults(suiteName: suite)!.set("sentinel", forKey: "sentinel")
        let resources = try AppResources.uiTest(
            UITestLaunchConfiguration(fixture: .dueForReview, prefill: nil), now: now)
        XCTAssertNil(UserDefaults(suiteName: suite)!.object(forKey: "sentinel"))
        XCTAssertEqual(try resources.container.mainContext.fetch(FetchDescriptor<Word>()).count, 5)
        XCTAssertEqual(try resources.container.mainContext.fetch(FetchDescriptor<Workspace>()).count, 1,
                       "the fixture seeds its single workspace")
        XCTAssertEqual(resources.workspaces.activeID, WorkspaceID.legacy)
        XCTAssertEqual(resources.vocabulary.workspace?.id, WorkspaceID.legacy)
        XCTAssertEqual(resources.folders.workspaceID, WorkspaceID.legacy)
    }

    func testFreshInstallResourcesHaveNoWorkspaceSoTheGateShowsTheWizard() throws {
        let resources = try AppResources.uiTest(
            UITestLaunchConfiguration(fixture: .freshInstall, prefill: nil), now: now)
        XCTAssertTrue(resources.workspaces.options.isEmpty)
        XCTAssertNil(resources.workspaces.activeID)
        XCTAssertEqual(try resources.container.mainContext.fetch(FetchDescriptor<Workspace>()).count, 0)
    }

    func testMultiWorkspaceResourcesStartOnPolish() throws {
        let resources = try AppResources.uiTest(
            UITestLaunchConfiguration(fixture: .multiWorkspace, prefill: nil), now: now)
        XCTAssertEqual(resources.workspaces.options.map(\.termCode), ["pl", "de"])
        XCTAssertEqual(resources.workspaces.activeID, WorkspaceID.legacy)
    }

    func testDailyPlanFixtureHasGoalFiveSixNewWordsAndOneReview() throws {
        let container = try seeded(.dailyPlan)
        let all = try words(container)
        let workspace = try XCTUnwrap(container.mainContext.fetch(FetchDescriptor<Workspace>()).first)
        XCTAssertEqual(workspace.dailyMinutes, 5)
        XCTAssertEqual(all.count, 7)
        XCTAssertEqual(all.filter(DailyPlan.isNew).count, 6)
        XCTAssertEqual(all.filter { !DailyPlan.isNew($0) && $0.dueDate <= now }.map(\.polish), ["jabłko"])
        let store = DailyStudyStore(repository: InMemoryDailyActivityRepository(), now: now)
        let planned = store.plannedNewWordCount(goalMinutes: workspace.dailyMinutes, words: all, now: now)
        XCTAssertEqual(planned, 5)
        XCTAssertEqual(store.progress(for: all, plannedNewWords: planned, now: now), .init(completed: 0, remaining: 6))
        XCTAssertEqual(store.planSplit(for: all, plannedNewWords: planned, now: now),
                       DailyStudyStore.PlanSplit(reviews: 1, newWords: 5))
        func batch() -> DailyStudyStore.SessionPlan {
            store.sessionPlan(.today, workspaceID: nil, workspaceWords: all, scopeWords: all, includesCatalog: false,
                              goalMinutes: 5, catalogEntries: { _, _ in [] }, setWords: { _ in [] }, now: now)
        }
        let status = store.dayStatus(goalMinutes: 5, workspaceID: nil, workspaceWords: all, includesCatalog: false,
                                     catalogEntries: { _ in [] }, now: now)
        XCTAssertEqual(status.progress, .init(completed: 0, remaining: 5), "the plan is 5 words: 1 review + 4 new")
        XCTAssertEqual(status.split, .init(reviews: 1, newWords: 4))
        XCTAssertEqual(batch().words.count, 7, "the plan (5) topped up with the 2 other new words (folder scope)")
        for word in batch().words { try store.review(.good, to: word, context: container.mainContext, now: now) }
        XCTAssertTrue(batch().words.allSatisfy { !DailyPlan.isNew($0) }, "no new words remain")
    }

    func testTodayBatchesFixtureHasTenInThePlanAndATenWordFirstBatch() throws {
        let resources = try AppResources.uiTest(
            UITestLaunchConfiguration(fixture: .todayBatches, prefill: nil), now: now)
        let all = try resources.container.mainContext.fetch(FetchDescriptor<Word>())
        let status = resources.dailyStudy.dayStatus(goalMinutes: resources.workspaces.active?.goalMinutes, workspaceID: nil,
                                                    workspaceWords: all, includesCatalog: false,
                                                    catalogEntries: { _ in [] }, now: now)
        XCTAssertEqual(status.progress, .init(completed: 0, remaining: 10), "2 reviews + 8 new")
        let batch = resources.dailyStudy.sessionPlan(
            .today, workspaceID: nil, workspaceWords: all, scopeWords: all, includesCatalog: false,
            goalMinutes: resources.workspaces.active?.goalMinutes,
            catalogEntries: { _, _ in [] }, setWords: { _ in [] }, now: now)
        XCTAssertEqual(batch.words.count, 10)
        XCTAssertEqual(batch.words.filter { !DailyPlan.isNew($0) }.count, 2, "the 2 reviews")
        XCTAssertEqual(batch.words.filter(DailyPlan.isNew).count, 8)
    }

    func testFolderPlanDoneFixtureHasThePlanDoneAndThreeFolderWords() throws {
        var configuration = UITestLaunchConfiguration(fixture: .folderPlanDone, prefill: nil)
        configuration.catalog = .sample
        let resources = try AppResources.uiTest(configuration, now: now)
        let context = resources.container.mainContext
        let all = try context.fetch(FetchDescriptor<Word>())
        let goal = resources.workspaces.active?.goalMinutes
        let status = resources.dailyStudy.dayStatus(goalMinutes: goal, workspaceID: resources.workspaces.activeID,
                                                    workspaceWords: all, includesCatalog: false,
                                                    catalogEntries: { _ in [] }, now: now)
        XCTAssertEqual(status.progress, .init(completed: 5, remaining: 0))
        XCTAssertTrue(status.progress.isDone)
        let suite = try XCTUnwrap(UserDefaults(suiteName: UITestLaunchConfiguration.defaultsSuite))
        let stored = try XCTUnwrap(UserDefaultsDailyActivityRepository(defaults: suite).load()?.slots?.first,
                                   "seedActivity pins the day's slots through the real store")
        XCTAssertEqual(stored.reviewSlots, 0)
        XCTAssertEqual(stored.newSlots, 5)
        XCTAssertEqual(stored.workspaceID, resources.workspaces.activeID)
        XCTAssertEqual(status.slots, stored)
        let memberships = MembershipIndex(try context.fetch(FetchDescriptor<FolderMembership>()))
        let folder = FolderStore.words(all, in: UITestFixture.lesson4ID, memberships: memberships)
        XCTAssertEqual(Set(folder.map(\.polish)), ["ser", "ryba", "okno"])
        let batch = resources.dailyStudy.sessionPlan(
            .today, workspaceID: nil, workspaceWords: all, scopeWords: folder, includesCatalog: false, goalMinutes: goal,
            catalogEntries: { _, _ in XCTFail("no catalog in a folder"); return [] }, setWords: { _ in [] }, now: now)
        XCTAssertEqual(batch.words.count, 3)
        XCTAssertTrue(batch.intros.isEmpty)
        let folderPlan = DailyStudyStore.scopePlan(status.plan, includesCatalog: false)
        XCTAssertEqual(resources.dailyStudy.batchKind(scopeWords: folder, workspaceWords: all, scopePlan: folderPlan,
                                                      slots: status.slots, includesCatalog: false,
                                                      catalogEntries: { _ in [] }, now: now), .extra)
        XCTAssertEqual(resources.dailyStudy.batchKind(scopeWords: all, workspaceWords: all, scopePlan: status.plan,
                                                      slots: status.slots, includesCatalog: false,
                                                      catalogEntries: { _ in [] }, now: now), .extra,
                       "the whole workspace has the same 3 extra words")
    }

    func testOffPlanDueFixtureHasTheDonePlanAndAnOffPlanDueReview() throws {
        let resources = try AppResources.uiTest(
            UITestLaunchConfiguration(fixture: .offPlanDue, prefill: nil), now: now)
        let all = try resources.container.mainContext.fetch(FetchDescriptor<Word>())
        XCTAssertEqual(all.count, 3, "the quiz pool stays below 4")
        let status = resources.dailyStudy.dayStatus(
            goalMinutes: resources.workspaces.active?.goalMinutes, workspaceID: resources.workspaces.activeID,
            workspaceWords: all, includesCatalog: false, catalogEntries: { _ in [] }, now: now)
        XCTAssertEqual(status.progress, .init(completed: 1, remaining: 0))
        XCTAssertEqual(status.split, .init(reviews: 1, newWords: 0))
        let kind = resources.dailyStudy.batchKind(scopeWords: all, workspaceWords: all, scopePlan: status.plan,
                                                  slots: status.slots, includesCatalog: false,
                                                  catalogEntries: { _ in [] }, now: now)
        XCTAssertEqual(kind, .offPlan)
        let batch = resources.dailyStudy.sessionPlan(
            .today, workspaceID: resources.workspaces.activeID, workspaceWords: all, scopeWords: all,
            includesCatalog: false, goalMinutes: resources.workspaces.active?.goalMinutes,
            catalogEntries: { _, _ in [] }, setWords: { _ in [] }, now: now)
        XCTAssertEqual(batch.words.map(\.polish), ["kot"])
    }

    func testRemoteWorkspacesGermanWorkspaceHasGoalTwenty() {
        let remote = UITestSyncState.remoteWorkspaces.makeRemote(now: now)
        let german = WorkspaceID.make(term: "de", translation: "ru")
        XCTAssertEqual(remote.server.workspaces.values.first { $0.id == german }?.dailyMinutes, 20)
        XCTAssertNil(remote.server.workspaces.values.first { $0.id == WorkspaceID.legacy }?.dailyMinutes)
    }

    // MARK: Word games

    func testWordGamesFixtureHasEightWordsAndOneDueReviewOneStepFromGreen() throws {
        let resources = try AppResources.uiTest(
            UITestLaunchConfiguration(fixture: .wordGames, prefill: nil, games: .quick), now: now)
        let all = try resources.container.mainContext.fetch(FetchDescriptor<Word>())
        XCTAssertEqual(all.count, 8)
        XCTAssertEqual(Set(all.filter { $0.dueDate <= now }.map(\.term)), ["ryba"])
        let ryba = try XCTUnwrap(all.first { $0.term == "ryba" })
        XCTAssertEqual(ryba.knowledgeTier, 2)
        XCTAssertEqual(ryba.gameTierQuarters, 3)
        XCTAssertEqual(ryba.gameTierBase, 2)
        XCTAssertEqual(all.filter { $0.term != "ryba" }.map { KnowledgeProgressService.tier(for: $0) }, Array(repeating: 2, count: 7))
        XCTAssertEqual(resources.workspaces.active?.goalMinutes, 5)
        XCTAssertEqual(all.sorted { $0.createdAt < $1.createdAt }.map(\.term),
                       ["ryba", "ser", "mleko", "książka", "chleb", "woda", "dom", "kot"])
        let memberships = try resources.container.mainContext.fetch(FetchDescriptor<FolderMembership>())
        let inLesson = Set(memberships.filter { $0.folderID == UITestFixture.lesson1ID }.map(\.wordID))
        XCTAssertEqual(Set(all.filter { $0.uuid.map(inLesson.contains) ?? false }.map(\.term)), ["kot", "dom"])
        let status = resources.dailyStudy.dayStatus(
            goalMinutes: resources.workspaces.active?.goalMinutes, workspaceID: resources.workspaces.activeID,
            workspaceWords: all, includesCatalog: false, catalogEntries: { _ in [] }, now: now)
        XCTAssertEqual(status.progress, .init(completed: 0, remaining: 1))
        XCTAssertEqual(status.split, .init(reviews: 1, newWords: 0))
        let pool = resources.games.pool(for: all)
        XCTAssertEqual(pool.targets.map(\.term), ["ryba", "ser", "mleko", "książka", "chleb", "woda", "dom", "kot"])
        XCTAssertEqual(GamesEntryStatus.make(pool: pool, lastResult: nil), .intro)
    }

    func testOneCorrectGameAnswerTurnsRybaGreenAndCreditsThePlan() throws {
        let resources = try AppResources.uiTest(
            UITestLaunchConfiguration(fixture: .wordGames, prefill: nil, games: .quick), now: now)
        let context = resources.container.mainContext
        let all = try context.fetch(FetchDescriptor<Word>())
        let pool = resources.games.pool(for: all)
        let config = resources.games.config(for: .trueFalse)
        var round = TrueFalseRound(pool: pool, config: config)
        round.start(at: 0)
        XCTAssertEqual(round.prompt?.word.term, "ryba")
        round.answer(true, at: 0)
        let result = round.result()
        let outcome = resources.games.finish(
            result, poolWords: all, workspaceID: try XCTUnwrap(resources.workspaces.activeID),
            dayStatus: {
                resources.dailyStudy.dayStatus(goalMinutes: 5, workspaceID: resources.workspaces.activeID,
                                               workspaceWords: all, includesCatalog: false,
                                               catalogEntries: { _ in [] }, now: now)
            }, context: context, now: now)
        XCTAssertEqual(outcome.greenWords, [GameMissedWord(term: "ryba", translation: "рыба")])
        XCTAssertEqual(outcome.planCredit, 1)
    }

    func testParseFeedbackStatesAndUnknown() throws {
        for state in UITestFeedbackState.allCases {
            XCTAssertEqual(try UITestLaunchConfiguration.parse([UITestLaunchConfiguration.feedbackKey: state.rawValue])?
                .feedback, state)
        }
        XCTAssertEqual(try UITestLaunchConfiguration.parse([UITestLaunchConfiguration.fixtureKey: "empty"])?.feedback,
                       .normal, "the default")
        XCTAssertEqual(try UITestLaunchConfiguration.parse([UITestLaunchConfiguration.feedbackKey: "failsOnce"])?.fixture,
                       .empty, "the feedback key alone implies .empty")
        XCTAssertThrowsError(try UITestLaunchConfiguration.parse([UITestLaunchConfiguration.feedbackKey: "broken"])) {
            XCTAssertEqual($0 as? UITestLaunchConfiguration.ParseError, .unknownFeedback("broken"))
            XCTAssertTrue($0.localizedDescription.contains("broken"))
        }
        XCTAssertEqual(UITestFeedbackState.allCases.map(\.rawValue), ["normal", "fullImages", "failsOnce"])
    }

    func testParseOfflinePackStubAndUnknown() throws {
        XCTAssertEqual(try UITestLaunchConfiguration.parse([UITestLaunchConfiguration.fixtureKey: "empty"])?.offlinePack,
                       .unsupported, "the default")
        XCTAssertEqual(try UITestLaunchConfiguration.parse([UITestLaunchConfiguration.offlinePackKey: "supported"])?
            .offlinePack, .supported)
        XCTAssertEqual(UITestOfflinePack.supported.state, .notDownloaded)
        XCTAssertEqual(UITestOfflinePack.installed.state, .downloaded)
        XCTAssertEqual(UITestOfflinePack.unsupported.state, .hidden)
        XCTAssertThrowsError(try UITestLaunchConfiguration.parse([UITestLaunchConfiguration.offlinePackKey: "broken"])) {
            XCTAssertEqual($0 as? UITestLaunchConfiguration.ParseError, .unknownOfflinePack("broken"))
        }
    }

    func testParseNotificationsStubAndUnknown() throws {
        XCTAssertEqual(try UITestLaunchConfiguration.parse([UITestLaunchConfiguration.fixtureKey: "empty"])?.notifications,
                       .granted, "the default")
        XCTAssertEqual(try UITestLaunchConfiguration.parse([UITestLaunchConfiguration.notificationsKey: "denied"])?
            .notifications, .denied)
        XCTAssertEqual(try UITestLaunchConfiguration.parse([UITestLaunchConfiguration.notificationsKey: "granted"])?
            .notifications, .granted)
        XCTAssertThrowsError(try UITestLaunchConfiguration.parse([UITestLaunchConfiguration.notificationsKey: "broken"])) {
            XCTAssertEqual($0 as? UITestLaunchConfiguration.ParseError, .unknownNotifications("broken"))
        }
    }

    func testParsePremiumStatesAndUnknown() throws {
        XCTAssertEqual(try UITestLaunchConfiguration.parse([UITestLaunchConfiguration.fixtureKey: "empty"])?.premium,
                       .premium, "the default keeps existing suites free of gates")
        for state in UITestPremium.allCases {
            XCTAssertEqual(try UITestLaunchConfiguration.parse([UITestLaunchConfiguration.premiumKey: state.rawValue])?
                .premium, state)
        }
        XCTAssertThrowsError(try UITestLaunchConfiguration.parse([UITestLaunchConfiguration.premiumKey: "broken"])) {
            XCTAssertEqual($0 as? UITestLaunchConfiguration.ParseError, .unknownPremium("broken"))
        }
    }

    func testSeedScansLeavesTwoOrZeroFreeScans() async {
        let calendar = Calendar(identifier: .gregorian)
        for (state, left) in [(UITestPremium.scansLow, 2), (.scansUsedUp, 0), (.free, 5)] {
            let defaults = UserDefaults(suiteName: "UITestPremiumSeed.\(state.rawValue)")!
            defaults.removePersistentDomain(forName: "UITestPremiumSeed.\(state.rawValue)")
            state.seedScans(into: defaults, now: now, calendar: calendar)
            let store = PremiumStore(backend: StaticSubscriptionBackend(), defaults: defaults, calendar: calendar)
            await store.refresh()
            XCTAssertEqual(store.canStartScan(now: now), left > 0, "\(state)")
            XCTAssertEqual(store.scanCaption(now: now)?.left, left <= 2 ? left : nil, "\(state)")
        }
    }

    func testPremiumStateMakesThePremiumOrFreeBackend() async {
        let premium = await UITestPremium.premium.makeBackend().currentStatus()
        let free = await UITestPremium.free.makeBackend().currentStatus()
        XCTAssertNotNil(premium)
        XCTAssertNil(free)
        do {
            _ = try await UITestPremium.freeNoPlans.makeBackend().loadPlans()
            XCTFail("no plans must fail to load")
        } catch {}
    }

    func testFeedbackFixturesPrefillAndFailOnce() async throws {
        XCTAssertEqual(UITestFeedbackState.normal.makeAttachments().count, 0)
        let full = UITestFeedbackState.fullImages.makeAttachments()
        XCTAssertEqual(full.count, FeedbackLimits.maxImages)
        let resources = try AppResources.uiTest(
            UITestLaunchConfiguration(fixture: .empty, prefill: nil, auth: .signedIn, feedback: .fullImages), now: now)
        XCTAssertEqual(resources.feedback.draft.imageCount, FeedbackLimits.maxImages)

        let backend = UITestFeedbackState.failsOnce.makeBackend()
        let row = FeedbackRow(id: UUID(), category: "bug", message: "x", context: FeedbackFixtures.context,
                              attachmentCount: 0)
        do {
            try await backend.createFeedback(row)
            XCTFail("the first create fails")
        } catch {}
        try await backend.createFeedback(row)
    }

    func testParseGamesQuickStandardAndUnknown() throws {
        XCTAssertEqual(try UITestLaunchConfiguration.parse([UITestLaunchConfiguration.gamesKey: "quick"])?.games, .quick)
        XCTAssertEqual(try UITestLaunchConfiguration.parse([UITestLaunchConfiguration.gamesKey: "standard"])?.games,
                       .standard)
        XCTAssertEqual(try UITestLaunchConfiguration.parse([UITestLaunchConfiguration.fixtureKey: "empty"])?.games,
                       .standard, "the default")
        XCTAssertEqual(try UITestLaunchConfiguration.parse([UITestLaunchConfiguration.gamesKey: "quick"])?.fixture,
                       .empty, "the games key alone implies .empty")
        XCTAssertThrowsError(try UITestLaunchConfiguration.parse([UITestLaunchConfiguration.gamesKey: "fast"])) {
            XCTAssertEqual($0 as? UITestLaunchConfiguration.ParseError, .unknownGames("fast"))
            XCTAssertTrue($0.localizedDescription.contains("fast"))
        }
        XCTAssertEqual(UITestGames.allCases.map(\.rawValue), ["standard", "quick"])
    }

    func testQuickEnvironmentFreezesTheClockAndShortensRounds() {
        let quick = UITestLaunchConfiguration(fixture: .wordGames, prefill: nil, games: .quick).makeEnvironment()
        let clock = quick.makeClock()
        XCTAssertTrue(clock is FrozenGameClock)
        XCTAssertEqual(clock.now(), 0)
        var tf = GameKind.trueFalse.defaultConfig
        quick.overrides(.trueFalse, &tf)
        XCTAssertEqual(tf.order, .stable)
        XCTAssertEqual(tf.answerLimit, 3)
        var pairs = GameKind.timedPairs.defaultConfig
        quick.overrides(.timedPairs, &pairs)
        XCTAssertEqual(pairs.answerLimit, 2)
        var memory = GameKind.memory.defaultConfig
        quick.overrides(.memory, &memory)
        XCTAssertEqual(memory.memoryPairs, 2)
        XCTAssertNil(memory.answerLimit)
        let standard = UITestLaunchConfiguration(fixture: .empty, prefill: nil).makeEnvironment()
        var live = GameKind.trueFalse.defaultConfig
        standard.overrides(.trueFalse, &live)
        XCTAssertEqual(live, GameKind.trueFalse.defaultConfig)
        XCTAssertTrue(standard.makeClock() is SystemGameClock)
    }

    func testUITestSyncRemoteKeepsTheGameCounterOnUpsertAndReplacing() async throws {
        let user = StaticAuthBackend.testAccount.userID
        let remote = InMemorySyncRemote(currentUserID: user)
        let id = UUID()
        let workspace = WorkspaceID.legacy
        _ = try await remote.upsertWords([RemoteWordUpsert(
            id: id, userID: user, workspaceID: workspace, term: "kot", translation: "кот", enteredSide: "term",
            category: WordCategory.other.stableID, createdAt: now, deletedAt: nil, easeFactor: 2.5, intervalDays: 0,
            repetitions: 0, dueDate: now, lastReviewGrade: nil, knowledgeTier: 2, consecutiveSoftMisses: 0,
            gameTierQuarters: 3, gameTierBase: 2)])
        let stored = try XCTUnwrap(remote.word(id: id, userID: user))
        XCTAssertEqual(stored.gameTierQuarters, 3)
        XCTAssertEqual(stored.gameTierBase, 2)
        let renamed = stored.replacing(term: "kotek")
        XCTAssertEqual(renamed.gameTierQuarters, 3)
        XCTAssertEqual(renamed.gameTierBase, 2)
    }
}
@MainActor
final class StreakHistoryFixtureTests: XCTestCase {
    func testPublishedStaticsMatchTheUITestMirror() {
        // RememberUITests/StreakCalendarFlowTests mirrors these literals.
        XCTAssertEqual(UITestFixture.streakPreviousPlanDoneCells,
                       ["streakDay-3", "streakDay-4", "streakDay-5", "streakDay-10"])
        XCTAssertEqual(UITestFixture.streakPreviousStudiedCells, ["streakDay-6", "streakDay-12", "streakDay-20"])
        XCTAssertEqual(UITestFixture.streakPreviousPlanDoneCount, 4)
    }

    func testStreakHistoryFixtureSeedsTheDaysThePublishedConstantsDescribe() throws {
        let container = try ModelContainer(for: AppSchema.schema,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let suite = "StreakHistoryFixtureTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let calendar = Calendar.autoupdatingCurrent
        let now = Date.now
        let history = StudyHistoryStore(repository: SwiftDataStudyDayRepository(container: container),
                                        calendar: calendar, defaults: defaults)
        let achievements = AchievementStore(repository: InMemoryAchievementStateRepository(), calendar: calendar)
        try UITestFixture.streakHistory.seedHistory(studyHistory: history, achievements: achievements, now: now)

        let today = DayKey(date: now, calendar: calendar)
        let previous = today.addingMonths(-1)
        XCTAssertEqual(history.days[today]?.planDone, true)
        let month = history.month(containing: previous, now: now)
        XCTAssertEqual(month.cells.filter { $0.state == .planDone }.map { "streakDay-\($0.day)" },
                       UITestFixture.streakPreviousPlanDoneCells)
        XCTAssertEqual(month.cells.filter { $0.state == .studied }.map { "streakDay-\($0.day)" },
                       UITestFixture.streakPreviousStudiedCells)
        XCTAssertEqual(month.planDoneCount, UITestFixture.streakPreviousPlanDoneCount)
        XCTAssertEqual(history.firstDataMonth, previous)
        XCTAssertEqual(achievements.ledger.currentStreakDays, UITestFixture.streakLedgerCurrent)
        XCTAssertEqual(achievements.ledger.longestStreakDays, UITestFixture.streakLedgerLongest)
        XCTAssertEqual(achievements.currentStreak(now: now), UITestFixture.streakLedgerCurrent)
    }
}
#endif
