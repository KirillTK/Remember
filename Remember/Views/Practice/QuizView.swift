import SwiftUI
import SwiftData

struct QuizView: View {
    var folderID: UUID? = nil
    /// A guided run: practise exactly these words, report the score, no result screen.
    var run: PracticeRun? = nil
    @Environment(\.modelContext) private var modelContext
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(WorkspaceStore.self) private var workspaces
    @Environment(DailyStudyStore.self) private var dailyStudy
    @Environment(AchievementStore.self) private var achievements
    @Query private var storedAllWords: [Word]
    @Query private var storedMemberships: [FolderMembership]
    private var memberships: MembershipIndex { MembershipIndex(storedMemberships) }
    private var allWords: [Word] { WorkspaceScope.words(storedAllWords, workspaceID: workspaces.activeID) }

    @State private var questions: [QuizQuestion] = []
    @State private var currentIndex = 0
    @State private var score = 0
    @State private var selectedAnswer: String?
    @State private var quizStarted = false
    @State private var answerError: String?
    @State private var advanceTask: Task<Void, Never>?
    @State private var didFinishRun = false
    @ScaledMetric(relativeTo: .largeTitle) private var resultIconSize: CGFloat = 40

    private var currentQuestion: QuizQuestion? {
        questions.indices.contains(currentIndex) ? questions[currentIndex] : nil
    }

    var body: some View {
        VStack {
            if let question = currentQuestion {
                questionView(question)
            } else if quizStarted, run == nil {
                resultView
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.appBackground)
        .defersSync()
        .foregroundStyle(Color.appInk)
        .tint(Color.appAccentText)
        .navigationTitle("Quiz")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .errorAlert(title: "Couldn’t save the answer", error: $answerError)
        .onAppear {
            startQuiz()
            // Returning from a pushed screen: the session ended on disappear; reopen it (no-op while one is open).
            if run == nil, !questions.isEmpty { dailyStudy.beginPracticeSession(.quiz) }
            if selectedAnswer != nil { scheduleAdvance() }
        }
        .onDisappear {
            advanceTask?.cancel()
            if run == nil { dailyStudy.endPracticeSession(completed: currentIndex >= questions.count) }
        }
        .onChange(of: currentIndex) { finishRunIfDone() }
        .sensoryFeedback(trigger: selectedAnswer) { _, new -> SensoryFeedback? in
            guard let new else { return nil }
            return new == currentQuestion?.correctAnswer ? .success : .error
        }
    }

    private var feedbackTransition: AnyTransition {
        reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.98))
    }

    /// A queue word looked up in the view's own context (`allWords` can lag behind a word saved
    /// through another context). Soft-deleted or foreign words do not resolve.
    private func resolveWord(_ id: PersistentIdentifier) -> Word? {
        guard let word = modelContext.model(for: id) as? Word, word.isActive,
              word.effectiveWorkspaceID == workspaces.activeID else { return nil }
        return word
    }

    private func finishRunIfDone() {
        guard let run, quizStarted, !didFinishRun, currentIndex >= questions.count else { return }
        didFinishRun = true
        run.finish(score, questions.count)
    }

    private func startQuiz() {
        if let run {
            startRun(run)
            return
        }
        let words = FolderStore.words(allWords, in: folderID, memberships: memberships)
        guard questions.isEmpty, words.count >= 4 else { return }
        questions = QuizQuestion.generate(from: words, count: 10, known: allWords)
        quizStarted = true
        dailyStudy.beginPracticeSession(.quiz)
    }

    private func startRun(_ run: PracticeRun) {
        guard questions.isEmpty, !didFinishRun else { return }
        let asked = run.wordIDs.compactMap(resolveWord)
        var pool = FolderStore.words(allWords, in: folderID, memberships: memberships)
        for word in asked where !pool.contains(where: { $0.persistentModelID == word.persistentModelID }) {
            pool.append(word)
        }
        questions = QuizQuestion.generate(questions: asked, pool: pool, count: asked.count, known: allWords)
        quizStarted = true
        if questions.isEmpty {
            didFinishRun = true
            run.finish(0, 0)
        }
    }

    private func questionView(_ question: QuizQuestion) -> some View {
        ScrollView {
            VStack(spacing: AppSpacing.xl) {
                SessionProgress(completed: currentIndex + (selectedAnswer == nil ? 0 : 1), total: questions.count)

                VStack(spacing: AppSpacing.m) {
                    if let word = resolveWord(question.wordID) {
                        HStack {
                            Spacer(minLength: 0)
                            KnowledgeTierBadge(word: word,
                                              level: KnowledgeProgressService.tier(for: word),
                                              hidesWordInAccessibilityLabel: question.promptSide == .translation)
                        }
                    }
                    Text("How do you translate")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Color.subtleText)
                    Text(question.prompt)
                        .font(.largeTitle.weight(.bold))
                        .foregroundStyle(Color.appInk)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("quizPrompt")
                    if question.promptSide == .term {
                        PronounceButton(text: question.prompt, language: workspaces.pair.term)
                    }
                }
                .padding(AppSpacing.xl)
                .frame(maxWidth: .infinity, minHeight: 150)
                .cardStyle(cornerRadius: AppRadius.hero)

                VStack(spacing: AppSpacing.s) {
                    ForEach(Array(question.options.enumerated()), id: \.element) { offset, option in
                        Button {
                            select(option, in: question)
                        } label: {
                            HStack(spacing: 12) {
                                Text(option)
                                    .font(.body.weight(.medium))
                                    .foregroundStyle(Color.appInk)
                                    .multilineTextAlignment(.leading)
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 0)
                                if selectedAnswer != nil {
                                    if option == question.correctAnswer {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(Color.appMastery)
                                            .transition(feedbackTransition)
                                            .accessibilityLabel("Correct answer")
                                    } else if option == selectedAnswer {
                                        Image(systemName: "xmark.circle.fill")
                                            .foregroundStyle(Color.appError)
                                            .transition(feedbackTransition)
                                            .accessibilityLabel("Wrong answer")
                                    }
                                }
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 14)
                            .frame(maxWidth: .infinity, minHeight: 56)
                            .background(optionBackground(option, in: question), in: RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous)
                                    .strokeBorder(Color.appBorder, lineWidth: 1)
                            }
                            .contentShape(RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .disabled(selectedAnswer != nil)
                        .accessibilityIdentifier("quizOption-\(offset)")
                    }
                }
                .animation(.smooth(duration: 0.25), value: selectedAnswer)
            }
            .padding(AppSpacing.l)
        }
    }

    private func optionBackground(_ option: String, in question: QuizQuestion) -> Color {
        guard selectedAnswer != nil else { return .cardBackground }
        if option == question.correctAnswer { return .appMasterySurface }
        if option == selectedAnswer { return .appErrorSurface }
        return .cardBackground
    }

    private func select(_ option: String, in question: QuizQuestion) {
        guard selectedAnswer == nil else { return }
        let isCorrect = option == question.correctAnswer
        guard let word = resolveWord(question.wordID) else {
            answerError = String(localized: "The word is no longer in the dictionary.")
            return
        }
        do {
            try dailyStudy.recordPracticeAnswer(word: word, answer: .choice(isCorrect: isCorrect),
                                                exercise: .quiz, context: modelContext,
                                                affectsPlan: run == nil)
        } catch {
            answerError = error.localizedDescription
            return
        }
        selectedAnswer = option
        if isCorrect {
            score += 1
        }
        if run == nil {
            AchievementEvent.quizAnswer(index: currentIndex, count: questions.count, scoreAfter: score,
                                        isCorrect: isCorrect).forEach { achievements.record($0) }
        } else {
            achievements.record(.answer(mode: .quiz, isCorrect: isCorrect))
        }
        scheduleAdvance()
    }

    private func scheduleAdvance() {
        advanceTask?.cancel()
        advanceTask = Task { @MainActor in
            do {
                try await Task.sleep(for: .milliseconds(900))
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            selectedAnswer = nil
            currentIndex += 1
        }
    }

    private var resultView: some View {
        ScrollView {
            VStack(spacing: 20) {
                IconTile(score == questions.count ? "trophy" : "flag.checkered", size: resultIconSize + AppSpacing.m * 2, font: .system(size: resultIconSize), radius: AppRadius.card)
                Text("\(score) of \(questions.count)")
                    .font(.largeTitle.weight(.bold))
                    .foregroundStyle(Color.appInk)
                    .monospacedDigit()
                    .accessibilityIdentifier("quizScore")
                Text(resultCaption)
                    .font(.body)
                    .foregroundStyle(Color.subtleText)
                    .multilineTextAlignment(.center)

                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) { resultBadges }
                        .fixedSize(horizontal: true, vertical: false)
                    VStack(spacing: 10) { resultBadges }
                }

                Button {
                    advanceTask?.cancel()
                    dailyStudy.endPracticeSession(completed: true)  // each round is its own event
                    questions = []
                    currentIndex = 0
                    score = 0
                    quizStarted = false
                    startQuiz()
                } label: {
                    Text("Try again")
                }
                .buttonStyle(PrimaryButtonStyle())
                .padding(.top, AppSpacing.xxs)
            }
            .padding(24)
        }
    }

    private var resultBadges: some View {
        Group {
            Label("Correct: \(score)", systemImage: "checkmark")
                .foregroundStyle(Color.appMastery)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Color.appMasterySurface, in: Capsule())
            Label("Incorrect: \(questions.count - score)", systemImage: "xmark")
                .foregroundStyle(Color.appError)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Color.appErrorSurface, in: Capsule())
        }
        .font(.subheadline.weight(.semibold))
        .fixedSize(horizontal: false, vertical: true)
    }

    private var resultCaption: String {
        let ratio = Double(score) / Double(max(questions.count, 1))
        switch ratio {
        case 1: return String(localized: "Świetnie! Perfect!")
        case 0.7...: return String(localized: "Excellent result")
        case 0.4...: return String(localized: "Not bad, keep practicing")
        default: return String(localized: "Flashcards will help you remember better")
        }
    }
}

#Preview {
    let resources = AppResources.preview
    NavigationStack {
        QuizView()
    }
    .modelContainer(resources.container)
        .environment(resources.workspaces)
        .environment(resources.folders)
        .environment(resources.vocabulary)
        .environment(resources.dailyStudy)
    .environment(resources.achievements)
}
