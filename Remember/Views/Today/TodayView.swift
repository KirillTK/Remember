import SwiftUI
import SwiftData

/// The Today tab: the day card with the next action, the camera card, progress, practice modes and achievements.
struct TodayView: View {
    let openScanner: () -> Void

    @Environment(WorkspaceStore.self) private var workspaces
    @Environment(DailyStudyStore.self) private var dailyStudy
    @Environment(AchievementStore.self) private var achievements
    @Environment(FolderLibraryStore.self) private var folders
    @Environment(CatalogStore.self) private var catalog
    @Environment(GameStore.self) private var games
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Query private var storedAllWords: [Word]
    @Query private var storedMemberships: [FolderMembership]
    private var memberships: MembershipIndex { MembershipIndex(storedMemberships) }
    private var allWords: [Word] { WorkspaceScope.words(storedAllWords, workspaceID: workspaces.activeID) }
    private var selectedFolderID: UUID? { folders.selectedFolderID }
    /// Catalog screens pushed on this tab (see `CatalogRoute`).
    @State private var path = NavigationPath()
    @State private var showAddSheet = false
    @State private var refreshDate = Date.now
    @ScaledMetric(relativeTo: .largeTitle) private var heroNumber: CGFloat = 40
    @ScaledMetric(relativeTo: .body) private var modeTile: CGFloat = 32
    @ScaledMetric(relativeTo: .body) private var achievementTile: CGFloat = 40
    @ScaledMetric(relativeTo: .body) private var setTileWidth: CGFloat = 128

    private var words: [Word] { FolderStore.words(allWords, in: selectedFolderID, memberships: memberships) }
    /// True while a pushed screen or another tab covers Today. Every practice answer changes the words and
    /// today's activity, and `dayStatus` is O(words × today's IDs) (IDs are never hashed), so recomputing the
    /// hidden dashboard on each answer froze the session; it keeps the last values and refreshes on return.
    @State private var isCovered = false
    @State private var lastDashboard = DashboardCache()

    private struct Dashboard {
        let status: DailyStudyStore.DayStatus
        let batch: DailyPlan.BatchKind
        let action: DailyPlan.HeroAction
        let sets: [CatalogSetSummary]
        let breakdown: StudyProgress.Breakdown
        let forecast: StudyProgress.Forecast
        let hardWordCount: Int
        let wordCount: Int
        let games: GamesEntryStatus
    }

    private final class DashboardCache {
        var value: Dashboard?
    }

    private func dashboard(now: Date) -> Dashboard {
        if isCovered, let cached = lastDashboard.value { return cached }
        let words = words
        // The hero is always the whole workspace's plan; a folder only narrows the session.
        let status = dailyStudy.dayStatus(workspaces: workspaces, catalog: catalog,
                                          storedWords: storedAllWords, now: now)
        let scopePlan = DailyStudyStore.scopePlan(status.plan, includesCatalog: selectedFolderID == nil)
        let batch = dailyStudy.batchKind(scopeWords: words, workspaceWords: allWords, scopePlan: scopePlan,
                                         slots: status.slots, includesCatalog: selectedFolderID == nil,
                                         catalogEntries: catalogEntries, now: now)
        let value = Dashboard(
            status: status, batch: batch,
            action: DailyPlan.heroAction(planDone: status.progress.remaining == 0,
                                         completedToday: status.progress.completed, batch: batch),
            sets: workspaces.active.map { catalog.setSummaries(for: $0, storedWords: storedAllWords) } ?? [],
            breakdown: StudyProgress.breakdown(words),
            forecast: StudyProgress.forecast(words, now: now, calendar: .autoupdatingCurrent),
            hardWordCount: StudyProgress.hardWords(words).count,
            wordCount: words.count,
            games: GamesEntryStatus.make(pool: games.pool(for: allWords, folderID: selectedFolderID, memberships: memberships),
                                         lastResult: workspaces.activeID.flatMap { games.lastResult(workspaceID: $0) }))
        lastDashboard.value = value
        return value
    }

    var body: some View {
        NavigationStack(path: $path) {
            TimelineView(.periodic(from: .now, by: 60)) { timeline in
                let now = max(timeline.date, refreshDate)
                let dashboard = dashboard(now: now)
                let status = dashboard.status
                let batch = dashboard.batch
                let sets = dashboard.sets
                ScrollView {
                    VStack(alignment: .leading, spacing: AppSpacing.l) {
                        Text("Today")
                            .font(.largeTitle.weight(.bold))
                            .foregroundStyle(Color.appInk)
                            .accessibilityAddTraits(.isHeader)
                            .accessibilityIdentifier("todayTitle")
                        if allWords.isEmpty && status.plan.catalogCount == 0 {
                            emptyDayCard
                            if !sets.isEmpty { setsSection(sets) }
                            TodayActionRow(icon: "plus", title: "Add a word manually",
                                           subtitle: "The translation fills in by itself",
                                           identifier: "todayAddManuallyRow") { showAddSheet = true }
                        } else {
                            // Day 1 with a catalog: the plan card and the camera card only.
                            if !allWords.isEmpty {
                                FolderPicker(selectedFolderID: Binding(get: { folders.selectedFolderID }, set: { folders.selectedFolderID = $0 }), allowsAll: true, compact: true,
                                             progress: { StudyProgress.breakdown(FolderStore.words(allWords, in: $0, memberships: memberships)) },
                                             sets: sets, openSet: { path.append(CatalogRoute.set($0)) })
                            }
                            todayHero(progress: status.progress, split: status.split, action: dashboard.action,
                                      canPractice: batch != .none || dashboard.wordCount > 0, now: now)
                            if selectedFolderID == nil, !sets.isEmpty { setsSection(sets) }
                            TodayActionRow(icon: "text.viewfinder", title: "Point the camera at text",
                                           subtitle: "Sign, menu, book page — words straight into the dictionary",
                                           identifier: "todayCameraCard") { openScanner() }
                            if !allWords.isEmpty {
                                GamesEntryCard(status: dashboard.games) { path.append(GameRoute.picker) }
                                if dashboard.wordCount > 0 {
                                    StudyProgressCard(breakdown: dashboard.breakdown, forecast: dashboard.forecast,
                                                      hardWordCount: dashboard.hardWordCount, folderID: selectedFolderID)
                                }
                                modeList(wordCount: dashboard.wordCount)
                            }
                        }
                        achievementsRow(now: now)
                    }
                    .padding(.horizontal, AppSpacing.l)
                    .padding(.top, AppSpacing.xs)
                }
                .floatingActionsBottomMargin()
            }
            .floatingActionButtons(.today, onScan: openScanner, onAdd: { showAddSheet = true })
            .catalogDestinations()
            .gameDestinations()
            .background(Color.appBackground)
            // The ScrollView sits inside a TimelineView, so the classic tab bar does not track it and
            // would stay transparent over the content; keep the system bar material visible.
            .toolbarBackground(.visible, for: .tabBar)
            .foregroundStyle(Color.appInk)
            .workspaceTitleMenu(words: storedAllWords)
            .accountToolbarButton()
            .sheet(isPresented: $showAddSheet) {
                AddWordView(initialFolderID: userFolderSelection, pair: workspaces.pair,
                            inputSide: workspaces.activeInputSide)
            }
            .onChange(of: workspaces.activeID) {
                path = NavigationPath()
                showAddSheet = false
                ensureDayPlan()
            }
            .onChange(of: workspaces.active?.goalMinutes) { ensureDayPlan() }
            .onChange(of: allWords.count) { ensureDayPlan() }
            .onAppear {
                isCovered = false
                refreshClock()
            }
            .onDisappear { isCovered = true }
            .onChange(of: scenePhase) {
                if scenePhase == .active { refreshClock() }
            }
        }
        .tint(.appAccentText)
    }

    /// The selected folder when it is a user folder; a set folder is never a manual target.
    private var userFolderSelection: UUID? {
        folders.userOptions.contains { $0.id == selectedFolderID } ? selectedFolderID : nil
    }

    private func refreshClock() {
        refreshDate = .now
        dailyStudy.refresh(now: refreshDate)
        ensureDayPlan()
    }

    private func catalogEntries(limit: Int) -> [CatalogEntry] {
        workspaces.active.map {
            catalog.entries(for: $0, storedWords: storedAllWords, excluding: [], limit: limit)
        } ?? []
    }

    /// Pins today's plan slots (an event, never the body); a failed write is retried on the next event.
    private func ensureDayPlan() {
        guard let workspaceID = workspaces.activeID else { return }
        try? dailyStudy.ensureDayPlan(workspaceID: workspaceID, goalMinutes: workspaces.active?.goalMinutes,
                                      workspaceWords: allWords, includesCatalog: workspaces.active != nil,
                                      catalogEntries: catalogEntries(limit:), now: .now)
    }

    // MARK: Today hero

    private func sectionHeader(_ title: LocalizedStringKey, color: Color = .subtleText) -> some View {
        Text(title)
            .font(.footnote.weight(.bold))
            .textCase(.uppercase)
            .tracking(0.6)
            .foregroundStyle(color)
    }

    private func todayHero(progress: DailyStudyStore.Summary, split: DailyStudyStore.PlanSplit,
                           action: DailyPlan.HeroAction, canPractice: Bool, now: Date) -> some View {
        let streak = achievements.currentStreak(now: now)
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: AppSpacing.xs))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: AppSpacing.s))
        let secondary = Color.appOnAccent.opacity(0.75)
        return VStack(alignment: .leading, spacing: AppSpacing.s) {
            layout {
                VStack(alignment: .leading, spacing: AppSpacing.xxs) {
                    sectionHeader("Plan for today", color: secondary)
                    heroLine(progress: progress)
                    if streak > 0 {
                        Label {
                            Text("Streak: \(streak) days")
                        } icon: {
                            Image(systemName: "flame.fill").accessibilityHidden(true)
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(secondary)
                        .monospacedDigit()
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("todayStreak")
                    }
                }
                if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 0) }
                statusView(progress: progress, secondary: secondary)
            }
            if split.total > 0 {
                splitLine(split)
            }
            MarkerProgressBar(value: progress.fraction, track: Color.appOnAccent.opacity(0.12), fill: .appOnAccent)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Reviewed today")
                .accessibilityValue("\(progress.completed) of \(progress.total). Remaining: \(progress.remaining)")
                .accessibilityIdentifier("todayProgress")
            practiceButton(action: action, canPractice: canPractice)
        }
        .foregroundStyle(Color.appOnAccent)
        .padding(AppSpacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.appAccent, in: RoundedRectangle(cornerRadius: AppRadius.hero, style: .continuous))
        .animation(reduceMotion ? nil : .snappy, value: progress.completed)
    }

    @ViewBuilder
    private func statusView(progress: DailyStudyStore.Summary, secondary: Color) -> some View {
        if progress.remaining > 0 {
            Text("Remaining: \(progress.remaining)")
                .font(.subheadline)
                .foregroundStyle(secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("todayStatus")
        } else if progress.isDone {
            Label("Completed", systemImage: "checkmark")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.appOnAccent)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("todayStatus")
        }
    }

    private func splitLine(_ split: DailyStudyStore.PlanSplit) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: AppSpacing.xs))
            : AnyLayout(HStackLayout(spacing: AppSpacing.xs))
        return layout {
            if split.reviews > 0 {
                splitCapsule(Text("\(split.reviews) reviews"), identifier: "todaySplitReviews")
            }
            if split.newWords > 0 {
                splitCapsule(Text("\(split.newWords) new"), identifier: "todaySplitNew")
            }
        }
    }

    private func splitCapsule(_ text: Text, identifier: String) -> some View {
        text
            .font(.footnote.weight(.semibold))
            .monospacedDigit()
            .foregroundStyle(Color.appOnAccent)
            .padding(.horizontal, AppSpacing.s)
            .padding(.vertical, AppSpacing.xxs)
            .background(Color.appOnAccent.opacity(0.12), in: Capsule())
            .accessibilityIdentifier(identifier)
    }

    private var emptyDayCard: some View {
        VStack(alignment: .leading, spacing: AppSpacing.s) {
            VStack(alignment: .leading, spacing: AppSpacing.xxs) {
                sectionHeader("Plan for today", color: Color.appOnAccent.opacity(0.75))
                Text("Let’s start with the first words")
                    .font(.title2.weight(.bold))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("todayEmptyTitle")
            }
            Text("Scan any text \(workspaces.pair.term.names.adverb) or add a word manually — the words will appear in your plan.")
                .font(.subheadline)
                .foregroundStyle(Color.appOnAccent.opacity(0.75))
                .fixedSize(horizontal: false, vertical: true)
            Button { openScanner() } label: {
                Label("Scan text", systemImage: "text.viewfinder")
            }
            .buttonStyle(PrimaryButtonStyle(kind: .inverse))
            .accessibilityIdentifier("todayEmptyScanButton")
        }
        .foregroundStyle(Color.appOnAccent)
        .padding(AppSpacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.appAccent, in: RoundedRectangle(cornerRadius: AppRadius.hero, style: .continuous))
    }

    private func heroLine(progress: DailyStudyStore.Summary) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if progress.total > 0 {
                (Text("\(progress.completed)")
                    .font(.system(size: heroNumber, weight: .heavy))
                    .monospacedDigit()
                + Text(" of \(progress.total) words")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Color.appOnAccent.opacity(0.75)))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .fixedSize(horizontal: false, vertical: true)
                Text("today", comment: "Hero caption under the day's progress, lowercase; not the Today title")
                    .font(.subheadline)
                    .foregroundStyle(Color.appOnAccent.opacity(0.75))
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("No reviews")
                    .font(.title2.weight(.bold))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func practiceButton(action: DailyPlan.HeroAction, canPractice: Bool) -> some View {
        NavigationLink {
            TodaySessionView(folderID: selectedFolderID, session: .today)
        } label: {
            switch action {
            case .start: Text("Start")
            case .continue: Text("Continue")
            case .learnMore: Text("Learn more")
            case .freePractice: Text("Free practice")
            }
        }
        .buttonStyle(PrimaryButtonStyle(kind: .inverse))
        .disabled(!canPractice)
        .accessibilityHint(hint(for: action))
        .accessibilityIdentifier("practiceStartButton")
    }

    private func hint(for action: DailyPlan.HeroAction) -> LocalizedStringKey {
        switch action {
        case .start, .continue: "Flashcards, then a quiz, listening and spelling with the same words"
        case .learnMore: "Learn more new words"
        case .freePractice: "Practice up to ten random words"
        }
    }

    // MARK: Sets carousel

    /// Header with "All" and the set tiles (a horizontal row), or a card of set rows at accessibility
    /// sizes where tile titles would clip. Order: selected topics, started sets, the rest.
    private func setsSection(_ sets: [CatalogSetSummary]) -> some View {
        let ordered = CatalogSetProgress.carouselOrder(sets, selected: workspaces.active?.catalogTopics ?? [])
        let isAX = dynamicTypeSize.isAccessibilitySize
        let headerLayout = isAX
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: AppSpacing.xs))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: AppSpacing.s))
        return VStack(alignment: .leading, spacing: AppSpacing.xs) {
            headerLayout {
                sectionHeader("Sets")
                if !isAX { Spacer(minLength: 0) }
                Button {
                    path.append(CatalogRoute.allSets)
                } label: {
                    HStack(spacing: AppSpacing.xxs) {
                        Text("See all")
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .accessibilityHidden(true)
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.appAccentText)
                    .frame(minWidth: 44, minHeight: 44, alignment: isAX ? .leading : .trailing)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("todaySetsAllButton")
            }
            if isAX {
                VStack(spacing: 0) {
                    ForEach(Array(ordered.enumerated()), id: \.element.id) { offset, summary in
                        if offset > 0 {
                            Rectangle().fill(Color.appBorder).frame(height: 1).accessibilityHidden(true)
                        }
                        CatalogSetRow(summary: summary, identifier: "todaySetTile-\(summary.set.rawValue)") {
                            path.append(CatalogRoute.set(summary.set))
                        }
                        .padding(.vertical, AppSpacing.s)
                        .padding(.horizontal, AppSpacing.m)
                    }
                }
                .cardStyle()
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: AppSpacing.s) {
                        ForEach(ordered) { summary in
                            SetTile(summary: summary, width: min(setTileWidth, 220)) { path.append(CatalogRoute.set(summary.set)) }
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                .contentMargins(.horizontal, AppSpacing.l, for: .scrollContent)
                .padding(.horizontal, -AppSpacing.l)
            }
        }
    }

    // MARK: Modes

    private func modeList(wordCount: Int) -> some View {
        let isAX = dynamicTypeSize.isAccessibilitySize
        return VStack(alignment: .leading, spacing: AppSpacing.xs) {
            sectionHeader("Other practice")
            VStack(spacing: 0) {
                NavigationLink {
                    FlashcardsView(folderID: selectedFolderID)
                } label: {
                    ModeRow(title: "Flashcards", subtitle: "Recall the translation", icon: "rectangle.on.rectangle")
                }
                .disabled(wordCount == 0)
                .accessibilityIdentifier("flashcardsModeRow")
                modeDivider(isAX: isAX)
                NavigationLink {
                    QuizView(folderID: selectedFolderID)
                } label: {
                    ModeRow(title: "Quiz", subtitle: wordCount >= 4 ? "Choose the correct answer" : "At least 4 words needed",
                            icon: "checklist")
                }
                .disabled(wordCount < 4)
                .accessibilityIdentifier("quizModeRow")
                modeDivider(isAX: isAX)
                NavigationLink {
                    ListeningPracticeView(folderID: selectedFolderID)
                } label: {
                    ModeRow(title: "Listening", subtitle: "Listen and write \(workspaces.pair.term.names.adverb)", icon: "ear")
                }
                .disabled(wordCount == 0)
                .accessibilityIdentifier("listeningModeRow")
            }
            .buttonStyle(TileButtonStyle())
            .cardStyle()
        }
    }

    private func modeDivider(isAX: Bool) -> some View {
        Rectangle()
            .fill(Color.appBorder)
            .frame(height: 1)
            .padding(.leading, isAX ? 0 : AppSpacing.m + modeTile + AppSpacing.s)
            .accessibilityHidden(true)
    }

    // MARK: Achievements row

    private func achievementsRow(now: Date) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: AppSpacing.xs))
            : AnyLayout(HStackLayout(alignment: .center, spacing: AppSpacing.s))
        return NavigationLink {
            AchievementsView()
        } label: {
            layout {
                Image(systemName: "trophy")
                    .font(.title3)
                    .fontWeight(.medium)
                    .foregroundStyle(Color.appInk)
                    .frame(width: achievementTile, height: achievementTile)
                    .background(Color.appAccentSoft, in: RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: AppSpacing.xxs) {
                    Text("Achievements").font(.headline).foregroundStyle(Color.appInk)
                    Text(verbatim: "\(String(localized: "\(achievements.totalPoints) points")) · \(String(localized: "Streak: \(achievements.currentStreak(now: now)) days"))")
                        .font(.subheadline)
                        .foregroundStyle(Color.subtleText)
                }
                if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 0) }
                HStack(spacing: AppSpacing.xs) {
                    Text("\(achievements.unlockedCount) of \(achievements.catalog.count)")
                        .font(.subheadline)
                        .monospacedDigit()
                        .foregroundStyle(Color.subtleText)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.subtleText)
                        .accessibilityHidden(true)
                }
            }
            .padding(AppSpacing.s)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .cardStyle()
            .contentShape(Rectangle())
        }
        .buttonStyle(TileButtonStyle())
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("achievementsRow")
    }
}

/// One set in the Today carousel: topic tile, title, "3 of 6" and a knowledge bar. Tiles in a row
/// share the tallest height.
private struct SetTile: View {
    let summary: CatalogSetSummary
    let width: CGFloat
    let action: () -> Void
    @ScaledMetric(relativeTo: .body) private var tile: CGFloat = 32

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: AppSpacing.xs) {
                Image(systemName: summary.set.topic.catalogSymbol)
                    .font(.body)
                    .fontWeight(.medium)
                    .foregroundStyle(Color.appInk)
                    .frame(width: tile, height: tile)
                    .background(Color.appAccentSoft,
                                in: RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous))
                    .accessibilityHidden(true)
                Text(verbatim: summary.set.topic.title)
                    .font(.headline)
                    .foregroundStyle(Color.appInk)
                    .multilineTextAlignment(.leading)
                    .lineLimit(3)
                    .minimumScaleFactor(0.9)
                Text("\(summary.met) of \(summary.total)")
                    .font(.footnote)
                    .monospacedDigit()
                    .foregroundStyle(Color.subtleText)
                Spacer(minLength: 0)
                ProgressSegmentsBar(segments: summary.barSegments, height: 4)
            }
            .padding(AppSpacing.s)
            .frame(width: width)
            .frame(maxHeight: .infinity, alignment: .top)
            .cardStyle()
            .contentShape(Rectangle())
        }
        .buttonStyle(TileButtonStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(summary.set.topic.title)
        .accessibilityValue(summary.accessibilityValueText)
        .accessibilityHint("Open the set")
        .accessibilityIdentifier("todaySetTile-\(summary.set.rawValue)")
    }
}

/// Camera card and "Add a word manually": one button with a glyph tile, title, subtitle and chevron.
private struct TodayActionRow: View {
    let icon: String
    let title: LocalizedStringKey
    let subtitle: LocalizedStringKey
    let identifier: String
    let action: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .body) private var tile: CGFloat = 48

    var body: some View {
        let isAX = dynamicTypeSize.isAccessibilitySize
        let layout = isAX
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: AppSpacing.xs))
            : AnyLayout(HStackLayout(alignment: .center, spacing: AppSpacing.s))
        Button(action: action) {
            layout {
                Image(systemName: icon)
                    .font(.title2)
                    .fontWeight(.medium)
                    .foregroundStyle(Color.appInk)
                    .frame(width: tile, height: tile)
                    .background(Color.appAccentSoft, in: RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: AppSpacing.xxs) {
                    Text(title).font(.headline).foregroundStyle(Color.appInk)
                    Text(subtitle).font(.subheadline).foregroundStyle(Color.subtleText)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                if !isAX { Spacer(minLength: 0) }
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.subtleText)
                    .accessibilityHidden(true)
            }
            .padding(AppSpacing.m)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .cardStyle()
            .contentShape(Rectangle())
        }
        .buttonStyle(TileButtonStyle())
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(identifier)
    }
}

/// One row of the "Other practice" list. Disabled rows dim only the tile and the title.
private struct ModeRow: View {
    let title: LocalizedStringKey
    let subtitle: LocalizedStringKey
    let icon: String
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .body) private var tile: CGFloat = 32

    var body: some View {
        let isAX = dynamicTypeSize.isAccessibilitySize
        let layout = isAX
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: AppSpacing.xs))
            : AnyLayout(HStackLayout(alignment: .center, spacing: AppSpacing.s))
        layout {
            Image(systemName: icon)
                .font(.body)
                .fontWeight(.medium)
                .foregroundStyle(Color.appInk)
                .frame(width: tile, height: tile)
                .background(Color.appAccentSoft, in: RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous))
                .opacity(isEnabled ? 1 : 0.45)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: AppSpacing.xxs) {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(Color.appInk)
                    .opacity(isEnabled ? 1 : 0.45)
                Text(subtitle)
                    .font(.footnote)
                    .foregroundStyle(Color.subtleText)
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            if !isAX { Spacer(minLength: 0) }
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.subtleText)
                .accessibilityHidden(true)
        }
        .padding(.vertical, AppSpacing.s)
        .padding(.horizontal, AppSpacing.m)
        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

#Preview {
    let resources = AppResources.preview
    TodayView(openScanner: {})
        .modelContainer(resources.container)
        .environment(resources.workspaces)
        .environment(resources.folders)
        .environment(resources.vocabulary)
        .environment(resources.catalog)
        .environment(resources.dailyStudy)
        .environment(resources.achievements)
        .environment(resources.games)
}
