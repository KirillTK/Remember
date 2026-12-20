import SwiftUI
import SwiftData
import UserNotifications

@main
@MainActor
struct RememberApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var workspaces: WorkspaceStore
    @State private var folders: FolderLibraryStore
    @State private var vocabulary: VocabularyStore
    @State private var catalog: CatalogStore
    @State private var dailyStudy: DailyStudyStore
    @State private var achievements: AchievementStore
    @State private var studyHistory: StudyHistoryStore
    @State private var games: GameStore
    @State private var auth: AuthStore
    @State private var sync: SyncStore
    @State private var feedback: FeedbackStore
    @State private var analyticsConsent: AnalyticsConsentStore
    @State private var quickActions: QuickActionStore
    @State private var reminders: ReminderStore
    @State private var shares: FolderShareStore
    @State private var modals = ModalPresence()
    @Environment(\.scenePhase) private var scenePhase
    private let container: ModelContainer
    private let logger: any AppLogging

    init() {
        let quickActions = QuickActionStore()
        var reminderService = ReminderService(center: UNUserNotificationCenter.current())
        do {
            #if DEBUG
            let resources: AppResources
            if let configuration = try UITestLaunchConfiguration.parse(ProcessInfo.processInfo.environment) {
                resources = try AppResources.uiTest(configuration)
                reminderService = ReminderService(center: UITestNotificationCenter(configuration.notifications),
                                                  defaults: UserDefaults(suiteName: UITestLaunchConfiguration.defaultsSuite)!)
                if let action = configuration.quickAction {
                    quickActions.handle(shortcutType: action.shortcutType)
                }
            } else if AppResources.isUnitTestHost {
                resources = try AppResources.unitTestHost()
                reminderService = ReminderService(center: UITestNotificationCenter(.denied),
                                                  defaults: UserDefaults(suiteName: "Remember.UnitTestHost")!)
            } else {
                resources = try AppResources.production()
            }
            #else
            let resources = try AppResources.production()
            #endif
            container = resources.container
            _workspaces = State(initialValue: resources.workspaces)
            _folders = State(initialValue: resources.folders)
            _vocabulary = State(initialValue: resources.vocabulary)
            _catalog = State(initialValue: resources.catalog)
            _dailyStudy = State(initialValue: resources.dailyStudy)
            _achievements = State(initialValue: resources.achievements)
            _studyHistory = State(initialValue: resources.studyHistory)
            _games = State(initialValue: resources.games)
            _auth = State(initialValue: resources.auth)
            _sync = State(initialValue: resources.sync)
            _feedback = State(initialValue: resources.feedback)
            _analyticsConsent = State(initialValue: resources.analyticsConsent)
            _shares = State(initialValue: resources.shares)
            logger = resources.logger
            _quickActions = State(initialValue: quickActions)
            _reminders = State(initialValue: ReminderStore(service: reminderService))
            QuickActionSceneDelegate.store = quickActions
            AppLog.shared = resources.logger
            // Once per process (here, not in a view's .task that runs per scene).
            resources.logger.log(.appLaunched)
        } catch {
            fatalError("Unable to open the dictionary: \(error)")
        }
    }

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .linkChoicePrompt()
                .environment(workspaces)
                .environment(folders)
                .environment(vocabulary)
                .environment(catalog)
                .environment(dailyStudy)
                .environment(achievements)
                .environment(studyHistory)
                .environment(games)
                .environment(auth)
                .environment(sync)
                .environment(feedback)
                .environment(quickActions)
                .environment(reminders)
                .environment(analyticsConsent)
                .environment(shares)
                .environment(modals)
                .onOpenURL { shares.open(url: $0) }
                .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
                    if let url = activity.webpageURL { shares.open(url: url) }
                }
                .task { auth.start() }
                #if DEBUG
                .task { await openDelayedUITestLink() }
                #endif
        }
        .modelContainer(container)
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .background:
                BackgroundLogFlush.start(logger: logger)
                let sync = sync
                BackgroundLogFlush.run(name: "sync") { await sync.syncBeforeLeaving() }
            case .active:
                sync.sceneDidBecomeActive()
                Task { await reminders.refresh() }
            default:
                break
            }
        }
    }
}

#if DEBUG
extension RememberApp {
    /// `UITEST_SHARED_FOLDER_DELAY`: the link arrives only after a sheet is up.
    func openDelayedUITestLink() async {
        guard let configuration = UITestLaunchConfiguration.current, configuration.delaysSharedFolder,
              let folder = configuration.sharedFolder else { return }
        while modals.count == 0 { try? await Task.sleep(for: .milliseconds(100)) }
        shares.open(url: folder.url)
    }
}
#endif

@MainActor
struct AppResources {
    let container: ModelContainer
    let workspaces: WorkspaceStore
    let folders: FolderLibraryStore
    let vocabulary: VocabularyStore
    let catalog: CatalogStore
    let dailyStudy: DailyStudyStore
    let achievements: AchievementStore
    let studyHistory: StudyHistoryStore
    let games: GameStore
    let auth: AuthStore
    let sync: SyncStore
    let feedback: FeedbackStore
    let analyticsConsent: AnalyticsConsentStore
    let shares: FolderShareStore
    let logger: any AppLogging
    /// Not placed in the environment; creates its client lazily (first auth/log use).
    let supabase: SupabaseClientProvider

    init(configuration: ModelConfiguration? = nil, defaults: UserDefaults = .standard,
         calendar: Calendar = .autoupdatingCurrent, now: Date = .now,
         supabase: SupabaseClientProvider? = nil, logger: (any AppLogging)? = nil,
         authBackend: (any AuthBackend)? = nil, syncRemote: (any SyncRemote)? = nil,
         catalogSource: (any CatalogSource)? = nil, undoWindow: Duration = .seconds(4),
         feedbackBackend: (any FeedbackSubmitting)? = nil,
         gameRepository: (any GameRecordRepository)? = nil,
         gameEnvironment: GameRoundEnvironment = .live,
         folderShareRemote: (any FolderShareRemote)? = nil,
         analytics: (any ProductAnalyticsSink)? = nil) throws {
        let supabase = supabase ?? SupabaseClientProvider()
        analyticsConsent = AnalyticsConsentStore(defaults: defaults, sink: analytics)
        let logger = logger ?? NoopAppLogger()
        if let configuration {
            container = try ModelContainer(for: AppSchema.schema, configurations: configuration)
        } else {
            container = try ModelContainer(for: AppSchema.schema)
        }
        WordIdentityBackfill.run(container: container)
        WorkspaceBackfill.run(container: container, defaults: defaults, now: now)
        ScheduleNormalizer.run(container: container, now: now)
        FSRSMigration.run(container: container, now: now)
        // PersistentIdentifier decoding requires Word's schema to be registered first.
        let changeSignal = LocalChangeSignal()
        dailyStudy = DailyStudyStore(repository: UserDefaultsDailyActivityRepository(defaults: defaults),
                                     calendar: calendar, now: now, logger: logger, changeSignal: changeSignal)
        achievements = AchievementStore(repository: UserDefaultsAchievementStateRepository(defaults: defaults),
                                        calendar: calendar, logger: logger)
        studyHistory = StudyHistoryStore(repository: SwiftDataStudyDayRepository(container: container),
                                         calendar: calendar, logger: logger, changeSignal: changeSignal,
                                         defaults: defaults)
        achievements.history = studyHistory
        achievements.dayCounts = { [dailyStudy] now in dailyStudy.todayCounts(now: now) }
        games = GameStore(repository: gameRepository ?? UserDefaultsGameRecordRepository(defaults: defaults),
                          dailyStudy: dailyStudy, achievements: achievements, logger: logger,
                          environment: gameEnvironment)
        folders = FolderLibraryStore(repository: SwiftDataFolderRepository(container: container), logger: logger,
                                     changeSignal: changeSignal)
        vocabulary = VocabularyStore(repository: SwiftDataVocabularyRepository(container: container), logger: logger,
                                     changeSignal: changeSignal)
        catalog = CatalogStore(source: catalogSource ?? BundleCatalogSource(), logger: logger,
                               undoWindow: undoWindow)
        // A catalog word may create or attach a set folder; the folder list reloads only on its own
        // changes, a workspace switch and sync, so it is told here.
        vocabulary.onFoldersChanged = { [folders] in try? folders.load() }
        let workspaces = WorkspaceStore(repository: SwiftDataWorkspaceRepository(container: container),
                                        activeRepository: UserDefaultsActiveWorkspaceRepository(defaults: defaults),
                                        inputSides: UserDefaultsInputSideRepository(defaults: defaults),
                                        logger: logger, changeSignal: changeSignal)
        self.workspaces = workspaces
        workspaces.onActiveChange = { [folders, vocabulary] context in
            folders.workspaceID = context?.id
            vocabulary.workspace = context
            try? folders.load()
        }
        try? workspaces.load()
        // Plan done of the day, evaluated like Today does it (the active workspace's plan), at the event's time.
        achievements.planDone = { [dailyStudy, workspaces, catalog, container] now in
            let stored = (try? container.mainContext.fetch(FetchDescriptor<Word>())) ?? []
            return dailyStudy.dayStatus(workspaces: workspaces, catalog: catalog, storedWords: stored,
                                        now: now).progress.isDone
        }
        if studyHistory.backfillIfNeeded(now: now) {
            achievements.reconcileStreak(with: studyHistory.studiedDays, silently: true, now: now)
        }
        auth = AuthStore(backend: authBackend ?? SupabaseAuthBackend(provider: supabase), logger: logger)
        let stateRepository = UserDefaultsSyncStateRepository(defaults: defaults)
        let syncStore = SwiftDataSyncStore(container: container)
        let engine = syncRemote.map { SyncEngine(remote: $0, local: syncStore, state: stateRepository) }
        let sync = SyncStore(engine: engine, state: stateRepository, workspaces: workspaces, folders: folders,
                             achievements: achievements, logger: logger, studyHistory: studyHistory)
        self.sync = sync
        changeSignal.handler = { [weak sync] in sync?.localDataChanged() }
        let feedback = FeedbackStore(backend: feedbackBackend ?? StaticFeedbackBackend(), logger: logger,
                                     contextProvider: { [weak workspaces] in
                                         FeedbackContext.current(pair: workspaces?.active?.pair)
                                     })
        self.feedback = feedback
        shares = FolderShareStore(remote: folderShareRemote ?? SupabaseFolderShareBackend(provider: supabase),
                                  auth: auth, logger: logger)
        // Sign-out or a different account drops the feedback draft (it belongs to the account that wrote it).
        auth.onAccountChange = { [weak sync, weak feedback] account in
            sync?.accountDidChange(account)
            feedback?.accountChanged(account?.userID)
        }
        auth.beforeSignOut = { [weak sync] in await sync?.syncBeforeLeaving() }
        auth.beforeAccountDeletion = { [weak sync] in sync?.suspendForAccountDeletion() }
        auth.afterAccountDeletion = { [weak sync] deleted in sync?.finishAccountDeletion(deleted: deleted) }
        self.logger = logger
        self.supabase = supabase
    }

    /// The app's real wiring: on-disk log queue uploading to Supabase while signed in.
    static func production() throws -> AppResources {
        let supabase = SupabaseClientProvider()
        let queue = AppLogQueue(fileURL: AppLogQueue.defaultFileURL())
        queue.uploader = SupabaseLogUploader(provider: supabase)
        #if DEBUG
        let analytics: (any ProductAnalyticsSink)? = nil  // simulator/debug runs never send to PostHog
        #else
        let analytics: (any ProductAnalyticsSink)? = PostHogAnalytics()
        #endif
        queue.analytics = analytics
        let resources = try AppResources(supabase: supabase, logger: queue,
                                         syncRemote: SupabaseSyncRemote(provider: supabase),
                                         feedbackBackend: SupabaseFeedbackBackend(provider: supabase),
                                         analytics: analytics)
        queue.currentAccountID = { [weak auth = resources.auth] in auth?.account?.userID }
        return resources
    }

    #if DEBUG
    /// Unit tests run inside the app; the host must not touch the network, Keychain or disk logs.
    static var isUnitTestHost: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    static func unitTestHost() throws -> AppResources {
        // Fresh every run, like uiTest(): no state leaks between test runs.
        UserDefaults().removePersistentDomain(forName: "Remember.UnitTestHost")
        return try AppResources(configuration: ModelConfiguration(isStoredInMemoryOnly: true),
                         defaults: UserDefaults(suiteName: "Remember.UnitTestHost")!,
                         authBackend: StaticAuthBackend())
    }

    static func uiTest(_ configuration: UITestLaunchConfiguration, now: Date = .now) throws -> AppResources {
        UserDefaults().removePersistentDomain(forName: UITestLaunchConfiguration.defaultsSuite)
        let defaults = UserDefaults(suiteName: UITestLaunchConfiguration.defaultsSuite)!
        configuration.sync.seedState(into: UserDefaultsSyncStateRepository(defaults: defaults), now: now)
        let remote = configuration.sync.makeRemote(now: now)
        let resources = try AppResources(configuration: ModelConfiguration(isStoredInMemoryOnly: true),
                                         defaults: defaults, now: now,
                                         authBackend: configuration.auth.makeBackend(), syncRemote: remote,
                                         catalogSource: configuration.catalog.makeSource(),
                                         undoWindow: .seconds(configuration.undoSeconds ?? 4),
                                         feedbackBackend: configuration.feedback.makeBackend(),
                                         gameEnvironment: configuration.makeEnvironment(),
                                         folderShareRemote: UITestFolderShareRemote(shared: configuration.sharedFolder))
        if let folder = configuration.sharedFolder, !configuration.delaysSharedFolder {
            resources.shares.open(url: folder.url)
        }
        resources.sync.onCycleSucceeded = { remote.armScriptedChanges() }
        resources.feedback.prefill(configuration.feedback.makeAttachments())
        try configuration.fixture.seed(into: resources.container.mainContext, now: now)
        try configuration.fixture.seedActivity(dailyStudy: resources.dailyStudy,
                                               context: resources.container.mainContext, now: now)
        try resources.workspaces.load()
        try configuration.fixture.seedHistory(studyHistory: resources.studyHistory,
                                              achievements: resources.achievements, now: now)
        return resources
    }
    #endif

    static let preview: AppResources = {
        do {
            let resources = try AppResources(configuration: ModelConfiguration(isStoredInMemoryOnly: true),
                                             defaults: UserDefaults(suiteName: "Remember.Previews")!,
                                             authBackend: StaticAuthBackend(),
                                             gameRepository: InMemoryGameRecordRepository())
            try WorkspaceCatalog.ensure(term: "pl", translation: "ru", context: resources.container.mainContext)
            try resources.workspaces.load()
            resources.auth.start()  // previews have no App .task; leave the `.unknown` spinner
            return resources
        } catch {
            fatalError("Unable to create preview storage: \(error)")
        }
    }()
}
