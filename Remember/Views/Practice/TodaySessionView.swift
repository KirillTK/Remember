import SwiftUI
import SwiftData

/// The guided Today session: flashcards, then a quiz, word building, listening and spelling with the words just
/// graded, as one workout under a persistent step header. Reinforcement answers
/// (`PracticeRun`) change only the word's knowledge, never today's plan; stage rules live in
/// `GuidedSession`.
struct TodaySessionView: View {
    let folderID: UUID?
    let session: FlashcardSession
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(WorkspaceStore.self) private var workspaces
    @Environment(DailyStudyStore.self) private var dailyStudy
    @Environment(CatalogStore.self) private var catalog
    @Query private var storedAllWords: [Word]
    @Query private var storedMemberships: [FolderMembership]
    private var memberships: MembershipIndex { MembershipIndex(storedMemberships) }
    private var scopeWords: [Word] {
        FolderStore.words(WorkspaceScope.words(storedAllWords, workspaceID: workspaces.activeID),
                          in: folderID, memberships: memberships)
    }

    @State private var stage: GuidedSession.Stage = .cards
    /// The workspace plan when the session opened; the done screen's "Today" card starts from it.
    @State private var dayBefore: DailyStudyStore.Summary?
    @State private var results: [GuidedSession.CardResult] = []
    @State private var reinforcement: [PersistentIdentifier] = []
    @State private var remaining: [GuidedSession.Stage] = []
    @State private var quizAvailable = false
    @State private var quizScore: (correct: Int, total: Int)?
    @State private var lettersScore: (correct: Int, total: Int)?
    @State private var typingScore: (correct: Int, total: Int)?
    @State private var listeningScore: (correct: Int, total: Int)?
    @AccessibilityFocusState private var doneTitleFocused: Bool
    @ScaledMetric(relativeTo: .largeTitle) private var completedIconSize: CGFloat = 40

    var body: some View {
        ZStack {
            stageContent
                .id(stage)
                .transition(reduceMotion
                            ? .opacity
                            : .asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                          removal: .opacity))
        }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.appBackground)
            .defersSync()
            .safeAreaInset(edge: .top, spacing: 0) {
                if stage != .done { stepHeader }
            }
            .toolbar(.hidden, for: .tabBar)
            .onAppear {
                if dayBefore == nil {
                    dailyStudy.refresh()
                    ensureDayPlan()
                    dayBefore = dayProgress()
                    dailyStudy.beginPracticeSession(.today)
                }
                if results.isEmpty {
                    quizAvailable = GuidedSession.estimatedQuizAvailable(scopeWordCount: scopeWords.count,
                                                                         plannedIntros: 0)
                }
            }
            .onDisappear { dailyStudy.endPracticeSession(completed: stage == .done) }
    }

    @ViewBuilder
    private var stageContent: some View {
        switch stage {
        case .cards:
            FlashcardsView(folderID: folderID, session: session,
                           onStart: { intros in
                               quizAvailable = GuidedSession.estimatedQuizAvailable(
                                   scopeWordCount: scopeWords.count, plannedIntros: intros)
                           },
                           onFinish: finishCards)
        case .quiz:
            QuizView(folderID: folderID,
                     run: PracticeRun(wordIDs: reinforcement, format: .audio) { correct, total in
                         quizScore = (correct, total)
                         advance()
                     })
        case .letters:
            ListeningPracticeView(folderID: folderID,
                                  run: PracticeRun(wordIDs: reinforcement, format: .letters) { correct, total in
                                      lettersScore = (correct, total)
                                      advance()
                                  })
        case .typing:
            ListeningPracticeView(folderID: folderID,
                                  run: PracticeRun(wordIDs: reinforcement, format: .typing) { correct, total in
                                      typingScore = (correct, total)
                                      advance()
                                  })
        case .listening:
            ListeningPracticeView(folderID: folderID,
                                  run: PracticeRun(wordIDs: reinforcement, format: .audio) { correct, total in
                                      listeningScore = (correct, total)
                                      advance()
                                  })
        case .done:
            doneView
        }
    }

    /// Pins today's plan slots before the session's start value is captured (an event, not the body).
    private func ensureDayPlan() {
        guard let workspaceID = workspaces.activeID else { return }
        let words = WorkspaceScope.words(storedAllWords, workspaceID: workspaceID)
        try? dailyStudy.ensureDayPlan(workspaceID: workspaceID, goalMinutes: workspaces.active?.goalMinutes,
                                      workspaceWords: words, includesCatalog: workspaces.active != nil,
                                      catalogEntries: { limit in
                                          workspaces.active.map {
                                              catalog.entries(for: $0, storedWords: storedAllWords,
                                                              excluding: [], limit: limit)
                                          } ?? []
                                      })
    }

    /// The whole workspace's plan progress (the hero's numbers), whatever folder the session is in.
    private func dayProgress(now: Date = .now) -> DailyStudyStore.Summary {
        let words = WorkspaceScope.words(storedAllWords, workspaceID: workspaces.activeID)
        return dailyStudy.dayStatus(
            goalMinutes: workspaces.active?.goalMinutes, workspaceID: workspaces.activeID, workspaceWords: words,
            includesCatalog: workspaces.active != nil,
            catalogEntries: { limit in
                workspaces.active.map {
                    catalog.entries(for: $0, storedWords: storedAllWords, excluding: [], limit: limit)
                } ?? []
            }, now: now).progress
    }

    // MARK: Stages

    private func finishCards(_ cardResults: [GuidedSession.CardResult]) {
        results = cardResults
        reinforcement = GuidedSession.reinforcementWords(cardResults)
        let pool = GuidedSession.quizPoolCount(scopeWordIDs: scopeWords.map(\.persistentModelID),
                                               gradedIDs: cardResults.map(\.wordID))
        quizAvailable = GuidedSession.isQuizAvailable(poolCount: pool)
        remaining = GuidedSession.stagesAfterCards(wordCount: reinforcement.count, quizAvailable: quizAvailable)
        advance()
    }

    private func advance() {
        guard !remaining.isEmpty else { return }
        let next = remaining.removeFirst()
        if reduceMotion {
            stage = next
        } else {
            withAnimation(.snappy(duration: 0.3)) { stage = next }
        }
        if next == .done {
            doneTitleFocused = true
        } else {
            AccessibilityNotification.Announcement(headerText(for: next)).post()
        }
    }

    // MARK: Header

    private func stageName(_ stage: GuidedSession.Stage) -> String {
        switch stage {
        case .cards, .done: String(localized: "Flashcards")
        case .quiz: String(localized: "Quiz")
        case .letters: String(localized: "Build the word")
        case .typing: String(localized: "Spelling")
        case .listening: String(localized: "Listening")
        }
    }

    private func headerText(for stage: GuidedSession.Stage) -> String {
        let steps = GuidedSession.steps(quizAvailable: quizAvailable)
        let number = (steps.firstIndex(of: stage) ?? 0) + 1
        let total = steps.count
        return "\(String(localized: "Step \(number) of \(total)")) · \(stageName(stage))"
    }

    private var stepHeader: some View {
        let steps = GuidedSession.steps(quizAvailable: quizAvailable)
        let number = (steps.firstIndex(of: stage) ?? 0) + 1
        let text = headerText(for: stage)
        return VStack(alignment: .leading, spacing: AppSpacing.xs) {
            StepCapsules(step: number, total: steps.count)
            Text(verbatim: text)
                .font(.footnote.weight(.bold))
                .textCase(.uppercase)
                .tracking(0.6)
                .foregroundStyle(Color.subtleText)
                .fixedSize(horizontal: false, vertical: true)
                // An uppercase, tracked stage name wider than the line truncates mid-word at the largest
                // sizes; VoiceOver reads the full label from the header element.
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, AppSpacing.l)
        .padding(.vertical, AppSpacing.xs)
        .background(Color.appBackground)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isHeader)
        .accessibilityLabel(text)
        .accessibilityIdentifier("guidedStepHeader")
    }

    // MARK: Done

    private var wordsReviewed: Int {
        var distinct: [PersistentIdentifier] = []
        for result in results where !distinct.contains(result.wordID) { distinct.append(result.wordID) }
        return distinct.count
    }

    /// Distinct words graded Hard, Good or Easy on the flashcards of this session.
    private var gradedCorrectly: Int {
        var distinct: [PersistentIdentifier] = []
        for result in results where result.grade != .again && !distinct.contains(result.wordID) {
            distinct.append(result.wordID)
        }
        return distinct.count
    }

    private var doneView: some View {
        ScrollView {
            VStack(spacing: AppSpacing.l) {
                IconTile("flag.checkered", size: completedIconSize + AppSpacing.m * 2, font: .system(size: completedIconSize), radius: AppRadius.card)
                Text("Practice complete")
                    .font(.title.weight(.bold))
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityFocused($doneTitleFocused)
                    .accessibilityIdentifier("guidedDone")
                Text("Words reviewed: \(wordsReviewed)")
                    .font(.title3.weight(.medium))
                if let dayBefore {
                    DayProgressCard(before: dayBefore, folderID: folderID, gradedCorrectly: gradedCorrectly)
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: AppSpacing.s) { scoreCapsules }
                        .fixedSize(horizontal: true, vertical: false)
                    VStack(spacing: AppSpacing.s) { scoreCapsules }
                }
                Button { dismiss() } label: { Text("Back to Today") }
                    .buttonStyle(PrimaryButtonStyle())
                    .accessibilityIdentifier("backToPracticeButton")
                    .padding(.top, AppSpacing.xs)
            }
            .padding(AppSpacing.xl)
        }
        .foregroundStyle(Color.appInk)
        .tint(Color.appAccentText)
        .navigationTitle("Practice complete")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private var scoreCapsules: some View {
        if let quizScore, quizScore.total > 0 {
            scoreCapsule(Text("Quiz: \(quizScore.correct) of \(quizScore.total)"), icon: "checklist")
        }
        if let lettersScore, lettersScore.total > 0 {
            scoreCapsule(Text("Build the word: \(lettersScore.correct) of \(lettersScore.total)"), icon: "textformat")
        }
        if let listeningScore, listeningScore.total > 0 {
            scoreCapsule(Text("Listening: \(listeningScore.correct) of \(listeningScore.total)"), icon: "ear")
        }
        if let typingScore, typingScore.total > 0 {
            scoreCapsule(Text("Spelling: \(typingScore.correct) of \(typingScore.total)"), icon: "keyboard")
        }
    }

    private func scoreCapsule(_ text: Text, icon: String) -> some View {
        Label { text } icon: { Image(systemName: icon) }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(Color.subtleText)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Color.cardBackground, in: Capsule())
            .overlay { Capsule().strokeBorder(Color.appCardEdge, lineWidth: 1) }
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The done screen's "Today" card: the day's bar fills from where the session started to where it
/// ended. `after` is computed only here (the done stage), never in the session's body.
private struct DayProgressCard: View {
    let before: DailyStudyStore.Summary
    let folderID: UUID?
    let gradedCorrectly: Int

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(WorkspaceStore.self) private var workspaces
    @Environment(DailyStudyStore.self) private var dailyStudy
    @Environment(CatalogStore.self) private var catalog
    @Query private var storedAllWords: [Word]
    @State private var shown: Double
    @State private var shownCount: Int

    init(before: DailyStudyStore.Summary, folderID: UUID?, gradedCorrectly: Int) {
        self.before = before
        self.folderID = folderID
        self.gradedCorrectly = gradedCorrectly
        _shown = State(initialValue: before.fraction)
        _shownCount = State(initialValue: before.completed)
    }

    private var after: DailyStudyStore.Summary {
        let words = WorkspaceScope.words(storedAllWords, workspaceID: workspaces.activeID)
        return dailyStudy.dayStatus(
            goalMinutes: workspaces.active?.goalMinutes, workspaceID: workspaces.activeID, workspaceWords: words,
            includesCatalog: workspaces.active != nil,
            catalogEntries: { limit in
                workspaces.active.map {
                    catalog.entries(for: $0, storedWords: storedAllWords, excluding: [], limit: limit)
                } ?? []
            }).progress
    }

    var body: some View {
        let after = after
        let card = DailyPlan.dayCard(beforeCompleted: before.completed, beforeTotal: before.total,
                                     afterCompleted: after.completed, afterTotal: after.total,
                                     gradedCorrectly: gradedCorrectly)
        VStack(alignment: .leading, spacing: AppSpacing.xs) {
            Text("Today")
                .font(.footnote.weight(.bold))
                .textCase(.uppercase)
                .tracking(0.6)
                .foregroundStyle(Color.subtleText)
                .accessibilityHidden(true)
            MarkerProgressBar(value: min(shown, card.end))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Today")
                .accessibilityValue("\(after.completed) of \(after.total). Remaining: \(after.remaining)")
                .accessibilityIdentifier("guidedDayProgress")
            (Text("\(shownCount)") + Text(" of \(after.total) words"))
                .font(.headline)
                .monospacedDigit()
                .foregroundStyle(Color.appInk)
                .contentTransition(.numericText())
                .animation(reduceMotion ? nil : .snappy(duration: 0.3), value: shownCount)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("guidedDayCount")
            result(card.result)
        }
        .padding(AppSpacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
        .task {
            if !reduceMotion { try? await Task.sleep(for: .milliseconds(300)) }
            guard !Task.isCancelled else { return }
            settle(card: card, after: after)
        }
        .onChange(of: after) {
            settle(card: card, after: after)
        }
    }

    @ViewBuilder
    private func result(_ result: DailyPlan.DayCard.Result) -> some View {
        switch result {
        case .goalReached:
            Label("Daily goal reached", systemImage: "checkmark")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.appMastery)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("guidedDayStatus")
        case .gained(let count):
            Text("+\(count) this session")
                .font(.subheadline)
                .foregroundStyle(Color.subtleText)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("guidedDayStatus")
        case .beyondPlan(let count):
            Text("+\(count) beyond the plan")
                .font(.subheadline)
                .foregroundStyle(Color.subtleText)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("guidedDayStatus")
        case .none:
            EmptyView()
        }
    }

    private func settle(card: DailyPlan.DayCard, after: DailyStudyStore.Summary) {
        shown = card.end
        shownCount = after.completed
    }
}
