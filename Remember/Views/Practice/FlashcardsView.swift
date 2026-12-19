import SwiftUI
import SwiftData

struct FlashcardsView: View {
    var folderID: UUID? = nil
    var session: FlashcardSession = .review
    /// Guided session hooks: `onStart` gets the number of planned intro cards; `onFinish` replaces
    /// the completed screen once the last card is done (and no undo banner is up).
    var onStart: ((_ plannedIntros: Int) -> Void)? = nil
    var onFinish: (([GuidedSession.CardResult]) -> Void)? = nil
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(WorkspaceStore.self) private var workspaces
    @Environment(DailyStudyStore.self) private var dailyStudy
    @Environment(AchievementStore.self) private var achievements
    @Environment(CatalogStore.self) private var catalog
    @Environment(VocabularyStore.self) private var vocabulary
    @Environment(\.scenePhase) private var scenePhase
    @Query private var storedAllWords: [Word]
    @Query private var storedMemberships: [FolderMembership]
    private var memberships: MembershipIndex { MembershipIndex(storedMemberships) }
    private var allWords: [Word] { WorkspaceScope.words(storedAllWords, workspaceID: workspaces.activeID) }

    @State private var queue = FlashcardQueue(words: [])
    /// Bumped on every card change (grade, Learn, Known, Undo): the card's identity for the transition.
    @State private var step = 0
    @State private var undoController: CatalogUndoController?
    @State private var isFlipped = false
    @State private var reviewedCount = 0
    /// Only grade buttons increment it, so Learn, Known and Undo make no selection haptic.
    @State private var gradedCount = 0
    @State private var sessionStarted = false
    @State private var reviewError: String?
    @State private var results: [GuidedSession.CardResult] = []
    @State private var didFinish = false
    @State private var frontSide: WordSide = Bool.random() ? .translation : .term
    @ScaledMetric(relativeTo: .largeTitle) private var cardWordSize: CGFloat = 38
    @ScaledMetric(relativeTo: .largeTitle) private var completedIconSize: CGFloat = 40

    /// An intro card whose entry another session already met (or a manual word now blocks) is skipped.
    /// Reads every word of the workspace, so it runs only when the queue moves (`skipUnresolved`),
    /// never from `body`: there it faulted in every stored word on each render and froze the session.
    private func introAvailability() -> (CatalogEntry) -> Bool {
        guard let active = workspaces.active else { return { _ in true } }
        return catalog.availability(for: active, storedWords: storedAllWords)
    }

    /// A queue word, looked up in the view's own context (not in `allWords`, which lags behind a
    /// word `CatalogWordStore` just saved through another context). Soft-deleted or foreign words
    /// do not resolve and are skipped.
    private func resolveWord(_ id: PersistentIdentifier) -> Word? {
        guard let word = modelContext.model(for: id) as? Word, word.isActive,
              word.effectiveWorkspaceID == workspaces.activeID else { return nil }
        return word
    }

    var body: some View {
        Group {
            if let current = queue.resolveCurrent(using: resolveWord) {
                sessionView(card: current.card)
            } else if sessionStarted, onFinish != nil {
                ProgressView()
                    .accessibilityLabel("Finishing the cards")
                    .onAppear(perform: finishIfReady)
            } else if sessionStarted {
                completedView
            } else {
                emptyView
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.appBackground)
        .defersSync()
        .foregroundStyle(Color.appInk)
        .tint(Color.appAccentText)
        .navigationTitle(navigationTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .errorAlert(title: "Couldn’t save the answer", error: $reviewError)
        // On the whole body, so the banner also shows over the completed screen after the last card.
        .safeAreaInset(edge: .bottom) { undoBanner }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: undoController?.bannerEntry?.id)
        .onChange(of: undoController?.bannerEntry?.id) {
            announceBanner()
            finishIfReady()
        }
        .onAppear {
            startSession()
            // Returning from a pushed screen: the session ended on disappear; reopen it (no-op while one is open).
            if onFinish == nil, !queue.isEmpty {
                dailyStudy.beginPracticeSession(session.practiceMode, set: session.replacementSet)
            }
        }
        .onChange(of: queue.index) { queue.skipUnresolved(using: resolveWord, isIntroAvailable: introAvailability()) }
        // Every way out of the undo window commits the pending "already known" word.
        .onDisappear {
            undoController?.commitPending()
            if onFinish == nil {
                dailyStudy.endPracticeSession(completed: queue.resolveCurrent(using: resolveWord, isIntroAvailable: introAvailability()) == nil)
            }
        }
        .onChange(of: scenePhase) {
            if scenePhase != .active { undoController?.commitPending() }
        }
        .onChange(of: undoController?.lastError) {
            if let message = undoController?.lastError {
                reviewError = message
                undoController?.clearError()
            }
        }
    }

    private var navigationTitle: Text {
        switch session {
        case .hardWords: Text("Hard words")
        case .set(let key): Text(verbatim: key.topic.title)
        case .review, .today: Text("Flashcards")
        }
    }

    private func startSession() {
        guard queue.isEmpty else { return }
        dailyStudy.refresh()
        let active = workspaces.active
        let plan = dailyStudy.sessionPlan(
            session, workspaceID: workspaces.activeID, workspaceWords: allWords,
            scopeWords: FolderStore.words(allWords, in: folderID, memberships: memberships),
            includesCatalog: folderID == nil && active != nil, goalMinutes: active?.goalMinutes,
            catalogEntries: { set, limit in
                guard let active else { return [] }
                return catalog.nextEntries(for: active, set: set, storedWords: storedAllWords,
                                           excluding: [], limit: limit)
            },
            setWords: { set in
                guard let active else { return [] }
                return catalog.setWords(for: active, set: set, storedWords: storedAllWords)
            })
        guard !plan.words.isEmpty || !plan.intros.isEmpty else { return }
        // Free practice stays available even after today's repetitions are complete.
        let shuffled = plan.words.shuffled()
        let words = plan.isFreePractice ? Array(shuffled.prefix(10)) : shuffled
        queue = FlashcardQueue(words: words.map(\.persistentModelID), intros: plan.intros, order: plan.order)
        if !plan.intros.isEmpty { makeUndoController() }
        sessionStarted = true
        if onFinish == nil { dailyStudy.beginPracticeSession(session.practiceMode, set: session.replacementSet) }
        onStart?(plan.intros.count)
    }

    /// Guided session: hand over once no card is left and the undo banner is gone.
    private func finishIfReady() {
        guard let onFinish,
              GuidedSession.canFinishCards(
                sessionStarted: sessionStarted,
                hasCurrentCard: queue.resolveCurrent(using: resolveWord) != nil,
                isUndoBannerVisible: undoController?.bannerEntry != nil,
                didFinish: didFinish) else { return }
        didFinish = true
        onFinish(results)
    }

    private func makeUndoController() {
        let vocabulary = vocabulary
        undoController = CatalogUndoController(
            window: catalog.undoWindow,
            isVoiceOverRunning: { UIAccessibility.isVoiceOverRunning },
            commit: { _ = try vocabulary.addCatalogWord($0, known: true) })
    }

    /// Applies a queue change and moves to the next card with the session's card transition.
    private func nextCard(_ change: () -> Void) {
        if reduceMotion {
            change()
            step += 1
        } else {
            withAnimation(.snappy(duration: 0.3)) {
                change()
                step += 1
            }
        }
    }

    private func learn(_ entry: CatalogEntry) {
        queue.skipUnresolved(using: resolveWord, isIntroAvailable: introAvailability())
        do {
            let result = try vocabulary.addCatalogWord(entry, known: false)
            reviewedCount += 1
            nextCard { queue.learn(modelID: result.modelID) }
        } catch {
            reviewError = error.localizedDescription
        }
    }

    private func markKnown(_ entry: CatalogEntry) {
        queue.skipUnresolved(using: resolveWord, isIntroAvailable: introAvailability())
        let replacement = workspaces.active.flatMap {
            catalog.nextEntries(for: $0, set: session.replacementSet, storedWords: storedAllWords,
                                excluding: queue.introEntryIDs, limit: 1).first
        }
        undoController?.markKnown(entry)
        reviewedCount += 1
        nextCard { queue.markKnown(replacement: replacement) }
    }

    /// Undo inside the window writes nothing; after a commit there is no entry and nothing happens.
    private func undoKnown() {
        guard let entry = undoController?.undo() else { return }
        reviewedCount = max(0, reviewedCount - 1)
        nextCard { queue.undoKnown(entry) }
    }

    private func sessionView(card current: FlashcardQueue.Resolved) -> some View {
        ScrollView {
            VStack(spacing: AppSpacing.xl) {
                SessionProgress(completed: reviewedCount, total: queue.total)
                VStack(spacing: AppSpacing.xl) {
                    switch current {
                    case .intro(let entry):
                        CatalogIntroCard(entry: entry, pair: workspaces.pair,
                                         learn: { learn(entry) }, known: { markKnown(entry) })
                    case .word(let word):
                        card(word: word)

                        if isFlipped {
                            gradeButtons(word: word)
                                .transition(.opacity)
                        } else {
                            Text("Recall the translation, then reveal the answer.")
                                .font(.subheadline)
                                .foregroundStyle(Color.subtleText)
                                .multilineTextAlignment(.center)
                                .transition(.opacity)
                        }
                    }
                }
                .id(step)
                .transition(reduceMotion
                            ? .asymmetric(insertion: .opacity, removal: .identity)
                            : .asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                          removal: .identity))
            }
            .padding(AppSpacing.l)
        }
        .sensoryFeedback(.selection, trigger: gradedCount)
    }

    @ViewBuilder
    private var undoBanner: some View {
        if let entry = undoController?.bannerEntry {
            UndoBanner(term: entry.term, undo: undoKnown)
                .padding(.horizontal, AppSpacing.s)
                .padding(.bottom, AppSpacing.m)
                .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                .gesture(DragGesture().onEnded { value in
                    if value.translation.height > 24 { undoController?.dismissBanner() }
                })
        }
    }

    /// Every new banner is announced, also a second one in a row (the id changes, the view stays).
    private func announceBanner() {
        guard let entry = undoController?.bannerEntry else { return }
        let text = "\(String(localized: "“\(entry.term)” — already known")). \(String(localized: "Undo is available"))"
        AccessibilityNotification.Announcement(text).post()
    }

    private func card(word: Word) -> some View {
        let shownSide = isFlipped ? frontSide.other : frontSide
        let shownText = word.text(on: shownSide)
        let frontText = word.text(on: frontSide)
        let backText = word.text(on: frontSide.other)
        let tier = KnowledgeProgressService.tier(for: word)
        let cardShape = RoundedRectangle(cornerRadius: AppRadius.flashcard, style: .continuous)

        return Button {
            withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : .snappy(duration: 0.35)) {
                isFlipped.toggle()
            }
        } label: {
            ZStack {
                frontFace(word: word, side: frontSide, text: frontText, tier: tier)
                    .modifier(FlipFace(angle: isFlipped ? 180 : 0, isVisible: !isFlipped))
                    .accessibilityHidden(isFlipped)
                backFace(word: word, side: frontSide.other, text: backText,
                         original: frontText, tier: tier)
                    .modifier(FlipFace(angle: isFlipped ? 0 : -180, isVisible: isFlipped))
                    .accessibilityHidden(!isFlipped)
            }
            .frame(maxWidth: .infinity, minHeight: 300)
            .background(Color.cardBackground, in: cardShape)
            .overlay { cardShape.strokeBorder(Color.appCardEdge, lineWidth: 1) }
            .contentShape(cardShape)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("flashcard")
        .accessibilityLabel(isFlipped ? "\(frontText) — \(backText)" : frontText)
        .accessibilityValue(cardAccessibilityValue(word: word, tier: tier, shownSide: shownSide))
        .accessibilityHint(isFlipped ? "Hide translation" : "Show translation")
        .accessibilityAddTraits(.isButton)
        .overlay(alignment: .topTrailing) {
            if shownSide == .term {
                // Sibling of the reveal button, so speaking never flips the card.
                PronounceButton(text: shownText, language: workspaces.pair.term)
                    .padding(AppSpacing.s)
            }
        }
    }

    private func cardAccessibilityValue(word: Word, tier: Int, shownSide: WordSide) -> String {
        let tierText = KnowledgeTierBadge.accessibilityDescription(
            for: word, level: tier, hidesWord: shownSide == .translation)
        return StudyProgress.isHardWord(word) ? String(localized: "\(tierText), hard word") : tierText
    }

    private func faceHeader(side: WordSide, word: Word, tier: Int) -> some View {
        // One row when it fits, otherwise stacked (the hard-word pill never truncates).
        ViewThatFits(in: .horizontal) {
            HStackLayout(spacing: AppSpacing.xs) { faceHeaderItems(side: side, word: word, tier: tier) }
            VStackLayout(alignment: .leading, spacing: AppSpacing.xs) {
                faceHeaderItems(side: side, word: word, tier: tier)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .padding(.trailing, 56)
    }

    @ViewBuilder
    private func faceHeaderItems(side: WordSide, word: Word, tier: Int) -> some View {
        Text(workspaces.pair.language(of: side).endonym)
            .font(.caption.weight(.bold))
            .textCase(.uppercase)
            .tracking(0.6)
            .foregroundStyle(Color.subtleText)
            .fixedSize()
        KnowledgeTierBadge(word: word, level: tier,
                           hidesWordInAccessibilityLabel: side == .translation)
        if StudyProgress.isHardWord(word) {
            Label("Hard word", systemImage: "exclamationmark.triangle")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.appWarning)
                .padding(.horizontal, AppSpacing.xs)
                .padding(.vertical, AppSpacing.xxs)
                .background(Color.appWarningSurface, in: Capsule())
                .fixedSize()
                .accessibilityHidden(true)
        }
    }

    private func frontFace(word: Word, side: WordSide, text: String, tier: Int) -> some View {
        VStack(spacing: AppSpacing.m) {
            faceHeader(side: side, word: word, tier: tier)
            Spacer(minLength: 0)
            WholeWordText(text: text, baseSize: cardWordSize)
            Spacer(minLength: 0)
        }
        .padding(AppSpacing.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func backFace(word: Word, side: WordSide, text: String,
                          original: String, tier: Int) -> some View {
        VStack(spacing: AppSpacing.m) {
            faceHeader(side: side, word: word, tier: tier)
            Spacer(minLength: 0)
            Text(original)
                .font(.headline)
                .foregroundStyle(Color.subtleText)
                .multilineTextAlignment(.center)
            Rectangle()
                .fill(Color.appBorder)
                .frame(height: 1)
                .containerRelativeFrame(.horizontal) { width, _ in width * 0.5 }
            WholeWordText(text: text, baseSize: cardWordSize)
            Spacer(minLength: 0)
        }
        .padding(AppSpacing.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func gradeButtons(word: Word) -> some View {
        VStack(alignment: .leading, spacing: AppSpacing.s) {
            Text("How easily did you recall it?")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Color.subtleText)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: AppSpacing.s),
                                     count: dynamicTypeSize.isAccessibilitySize ? 1 : 2), spacing: AppSpacing.s) {
                ForEach(ReviewGrade.allCases, id: \.self) { grade in
                    Button {
                        apply(grade, to: word)
                    } label: {
                        Text(grade.title)
                            .font(.body.weight(.semibold))
                            .multilineTextAlignment(.center)
                            .padding(.vertical, AppSpacing.xs)
                            .frame(maxWidth: .infinity, minHeight: 50)
                            .foregroundStyle(gradeTint(grade))
                            .background(gradeSurface(grade),
                                        in: RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous))
                            .overlay {
                                if grade != .easy {
                                    RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous)
                                        .strokeBorder(Color.appBorder, lineWidth: 1)
                                }
                            }
                            .contentShape(RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(grade.title)
                    .accessibilityIdentifier("gradeButton-\(grade.rawValue)")
                }
            }
        }
    }

    private func gradeTint(_ grade: ReviewGrade) -> Color {
        switch grade {
        case .again: .appError
        case .hard, .good: .appInk
        case .easy: .appOnAccent
        }
    }

    private func gradeSurface(_ grade: ReviewGrade) -> Color {
        grade == .easy ? .appAccent : .cardBackground
    }

    private func apply(_ grade: ReviewGrade, to word: Word) {
        let wasNew = DailyPlan.isNew(word)
        do {
            try dailyStudy.review(grade, to: word, context: modelContext)
        } catch {
            reviewError = error.localizedDescription
            return
        }
        results.append(GuidedSession.CardResult(wordID: word.persistentModelID, grade: grade, wasNew: wasNew))
        achievements.record(.answer(mode: .flashcards, isCorrect: grade != .again))
        queue.skipUnresolved(using: resolveWord, isIntroAvailable: introAvailability())
        if grade == .again {
            queue.appendAgain(.word(word.persistentModelID))
        }
        reviewedCount += 1
        gradedCount += 1
        // Reset the flip and side in the same transaction as the advance so the outgoing card never shows them.
        nextCard {
            isFlipped = false
            queue.advance()
            frontSide = Bool.random() ? .translation : .term
        }
    }

    private var completedView: some View {
        ScrollView {
            VStack(spacing: AppSpacing.l) {
                IconTile("flag.checkered", size: completedIconSize + AppSpacing.m * 2, font: .system(size: completedIconSize), radius: AppRadius.card)
                Text("Practice complete")
                    .font(.title.weight(.bold))
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("flashcardsCompleted")
                Text("Words reviewed: \(queue.distinctWordCount)")
                    .font(.title3.weight(.medium))
                Label("Total answers: \(reviewedCount)", systemImage: "checklist")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Color.subtleText)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(Color.cardBackground, in: Capsule())
                    .overlay { Capsule().strokeBorder(Color.appCardEdge, lineWidth: 1) }
                Button { dismiss() } label: {
                    if session.replacementSet != nil { Text("Back to the set") } else { Text("Back to Today") }
                }
                    .buttonStyle(PrimaryButtonStyle())
                    .accessibilityIdentifier("backToPracticeButton")
                    .padding(.top, AppSpacing.xs)
            }
            .padding(AppSpacing.xl)
        }
    }

    private var emptyView: some View {
        ContentUnavailableView {
            Label("No words", systemImage: "rectangle.on.rectangle.slash")
        } description: {
            Text("Add words to the dictionary first.")
        }
    }
}

/// Rotates one card face around Y; the angle drives visibility so faces swap at the edge-on midpoint.
/// With Reduce Motion the faces crossfade without rotating.
private struct FlipFace: ViewModifier {
    let angle: Double
    let isVisible: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        if reduceMotion {
            content.opacity(isVisible ? 1 : 0)
        } else {
            content
                .rotation3DEffect(.degrees(angle), axis: (x: 0, y: 1, z: 0), perspective: 0.5)
                .modifier(FaceVisibility(angle: angle))
        }
    }
}

private struct FaceVisibility: ViewModifier, Animatable {
    var angle: Double

    var animatableData: Double {
        get { angle }
        set { angle = newValue }
    }

    func body(content: Content) -> some View {
        content.opacity(abs(angle) < 90 ? 1 : 0)
    }
}

#Preview {
    let resources = AppResources.preview
    NavigationStack {
        FlashcardsView()
    }
    .modelContainer(resources.container)
    .environment(resources.workspaces)
    .environment(resources.folders)
    .environment(resources.vocabulary)
    .environment(resources.catalog)
    .environment(resources.dailyStudy)
    .environment(resources.achievements)
}
