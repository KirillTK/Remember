import SwiftUI
import SwiftData

struct ListeningPracticeView: View {
    var folderID: UUID? = nil
    /// A guided run: practise exactly these words in a forced format, report the score, no result screen.
    var run: PracticeRun? = nil
    /// The standalone format: `.adaptive` for the Listening row, `.typing` / `.letters` for Other practice.
    var format: ListeningFormat = .adaptive
    @Environment(\.modelContext) private var modelContext
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(WorkspaceStore.self) private var workspaces
    @Environment(DailyStudyStore.self) private var dailyStudy
    @Environment(AchievementStore.self) private var achievements
    @Query private var storedAllWords: [Word]
    @Query private var storedMemberships: [FolderMembership]
    private var memberships: MembershipIndex { MembershipIndex(storedMemberships) }
    private var allWords: [Word] { WorkspaceScope.words(storedAllWords, workspaceID: workspaces.activeID) }

    @State private var questions: [ListeningQuestion] = []
    @State private var currentIndex = 0
    @State private var score = 0
    @State private var answer = ""
    @State private var placements: [Int: Int] = [:]
    @State private var submittedAnswer: String?
    @State private var answerIsCorrect: Bool?
    @State private var sessionStarted = false
    @State private var answerError: String?
    @State private var advanceTask: Task<Void, Never>?
    @State private var didFinishRun = false
    @State private var didSpeak = false
    @FocusState private var answerFocused: Bool
    @ScaledMetric(relativeTo: .largeTitle) private var resultIconSize: CGFloat = 40
    @ScaledMetric(relativeTo: .title) private var replaySize: CGFloat = 64

    private var currentQuestion: ListeningQuestion? {
        questions.indices.contains(currentIndex) ? questions[currentIndex] : nil
    }

    private var listeningFormat: ListeningFormat { run?.format ?? format }

    var body: some View {
        Group {
            if let question = currentQuestion {
                questionView(question)
            } else if sessionStarted, run == nil {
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
        .navigationTitle(navigationTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .errorAlert(title: "Couldn’t save the answer", error: $answerError)
        .onAppear {
            startSession()
            // Returning from a pushed screen: the session ended on disappear; reopen it (no-op while one is open).
            if run == nil, !questions.isEmpty { dailyStudy.beginPracticeSession(format.practiceMode) }
            if answerIsCorrect == true { scheduleAdvance() }
        }
        .onDisappear {
            advanceTask?.cancel()
            if run == nil { dailyStudy.endPracticeSession(completed: !questions.isEmpty && currentIndex >= questions.count) }
            // The next stage appears before this one disappears; stopping unconditionally would cut its speech.
            if didSpeak { SpeechService.shared.stop() }
        }
        .sensoryFeedback(trigger: answerIsCorrect) { _, new -> SensoryFeedback? in
            guard let new else { return nil }
            return new ? .success : .error
        }
    }

    private var navigationTitle: Text {
        switch listeningFormat {
        case .typing: Text("Spelling")
        case .letters: Text("Build the word")
        case .adaptive, .audio: Text("Listening")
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

    private func startRun(_ run: PracticeRun) {
        guard questions.isEmpty, !didFinishRun else { return }
        dailyStudy.refresh()
        let asked = run.wordIDs.compactMap(resolveWord)
        var pool = FolderStore.words(allWords, in: folderID, memberships: memberships)
        for word in asked where !pool.contains(where: { $0.persistentModelID == word.persistentModelID }) {
            pool.append(word)
        }
        questions = ListeningQuestion.generate(questions: asked, pool: pool, count: asked.count,
                                               format: run.format, termLanguage: workspaces.pair.term)
        sessionStarted = true
        if questions.isEmpty {
            didFinishRun = true
            run.finish(0, 0)
        } else {
            speakCurrentQuestion()
        }
    }

    private func startSession() {
        if let run {
            startRun(run)
            return
        }
        let words = FolderStore.words(allWords, in: folderID, memberships: memberships)
        guard questions.isEmpty, !words.isEmpty else { return }
        dailyStudy.refresh()
        questions = ListeningQuestion.generate(from: words, count: 10, format: format,
                                                  termLanguage: workspaces.pair.term)
        sessionStarted = true
        dailyStudy.beginPracticeSession(format.practiceMode)
        speakCurrentQuestion()
    }

    private func questionView(_ question: ListeningQuestion) -> some View {
        ScrollViewReader { proxy in
        ScrollView {
            VStack(spacing: AppSpacing.xl) {
                SessionProgress(completed: currentIndex + (submittedAnswer == nil ? 0 : 1), total: questions.count)

                VStack(spacing: AppSpacing.m) {
                    if let word = resolveWord(question.wordID) {
                        HStack {
                            Spacer(minLength: 0)
                            KnowledgeTierBadge(word: word,
                                              level: KnowledgeProgressService.tier(for: word),
                                              hidesWordInAccessibilityLabel: true)
                        }
                    }
                    Text(promptTitle(for: question.mode))
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Color.subtleText)
                    if question.mode == .translation || question.mode == .letters {
                        Text(question.prompt)
                            .accessibilityIdentifier("listeningPrompt")
                            .font(.largeTitle.weight(.bold))
                            .foregroundStyle(Color.appInk)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if question.mode == .choices || question.mode == .dictation {
                        replayButton
                    }
                }
                .padding(AppSpacing.xl)
                .frame(maxWidth: .infinity, minHeight: 150)
                .cardStyle(cornerRadius: AppRadius.hero)

                switch question.mode {
                case .choices:
                    choiceAnswers(question)
                case .letters:
                    if let puzzle = question.letters {
                        LetterTilesAnswer(puzzle: puzzle, placements: $placements, isChecked: submittedAnswer != nil) {
                            submit(puzzle.assembled(placements), for: question)
                        }
                    }
                case .translation, .dictation:
                    spellingAnswer(question)
                }

                if let submittedAnswer {
                    feedbackView(for: question, submittedAnswer: submittedAnswer)
                    Button {
                        advanceTask?.cancel()
                        advanceToNextQuestion()
                    } label: {
                        Text(currentIndex == questions.count - 1 ? "To results" : "Next question")
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .id("listeningNextButton")
                    .accessibilityIdentifier("listeningNextButton")
                    .transition(.opacity)
                }
            }
            .animation(.smooth(duration: 0.25), value: submittedAnswer)
            .padding(AppSpacing.l)
        }
        .scrollDismissesKeyboard(.interactively)
        .task { answerFocused = takesKeyboard(question) }
        .onChange(of: currentIndex) { answerFocused = currentQuestion.map(takesKeyboard) ?? false }
        .onChange(of: submittedAnswer) {
            guard submittedAnswer != nil else { return }
            // Bring "Next question" into view (at the largest text sizes it sits below the fold).
            if reduceMotion {
                proxy.scrollTo("listeningNextButton", anchor: .bottom)
            } else {
                withAnimation(.smooth(duration: 0.25)) { proxy.scrollTo("listeningNextButton", anchor: .bottom) }
            }
        }
        }
    }

    private func takesKeyboard(_ question: ListeningQuestion) -> Bool {
        question.mode == .translation || question.mode == .dictation
    }

    private func promptTitle(for mode: ListeningAnswerMode) -> String {
        let adverb = workspaces.pair.term.names.adverb
        return switch mode {
        case .choices: String(localized: "Listen and choose the word \(adverb)")
        case .translation: String(localized: "Type the word \(adverb)")
        case .dictation: String(localized: "Listen and write the word")
        case .letters: String(localized: "Build the word \(adverb)")
        }
    }

    private var replayButton: some View {
        Button {
            speakCurrentQuestion()
        } label: {
            VStack(spacing: AppSpacing.xs) {
                Image(systemName: "speaker.wave.2")
                    .font(.title2)
                    .fontWeight(.medium)
                    .foregroundStyle(Color.appInk)
                    .frame(width: replaySize, height: replaySize)
                    .background(Color.appAccentSoft, in: Circle())
                Text("Replay")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.subtleText)
            }
            .frame(minWidth: 44, minHeight: 44)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Replay pronunciation")
    }

    private func choiceAnswers(_ question: ListeningQuestion) -> some View {
        VStack(spacing: AppSpacing.s) {
            ForEach(Array(question.options.enumerated()), id: \.element) { offset, option in
                Button {
                    submit(option, for: question)
                } label: {
                    HStack(spacing: 12) {
                        Text(option)
                            .font(.body.weight(.medium))
                            .foregroundStyle(Color.appInk)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        if submittedAnswer != nil {
                            if option == question.correctAnswer {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(Color.appMastery)
                                    .transition(feedbackTransition)
                                    .accessibilityLabel("Correct answer")
                            } else if option == submittedAnswer {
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
                .disabled(submittedAnswer != nil)
                .accessibilityIdentifier("listeningOption-\(offset)")
            }
        }
    }

    private func optionBackground(_ option: String, in question: ListeningQuestion) -> Color {
        guard submittedAnswer != nil else { return .cardBackground }
        if option == question.correctAnswer { return .appMasterySurface }
        if option == submittedAnswer { return .appErrorSurface }
        return .cardBackground
    }

    private func spellingAnswer(_ question: ListeningQuestion) -> some View {
        VStack(spacing: 12) {
            TextField(workspaces.pair.term.names.wordPlaceholder, text: $answer)
                .font(.body)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .focused($answerFocused)
                .onSubmit { submit(answer, for: question) }
                .padding(16)
                .frame(minHeight: 52)
                .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous)
                        .strokeBorder(answerFocused ? Color.appAccentStrong : Color.appBorder,
                                      lineWidth: answerFocused ? 2 : 1)
                }
                .disabled(submittedAnswer != nil)
                .accessibilityIdentifier("listeningAnswer")

            Button {
                submit(answer, for: question)
            } label: {
                Text("Check")
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(submittedAnswer != nil || answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .accessibilityIdentifier("listeningCheckButton")
        }
    }

    private func feedbackView(for question: ListeningQuestion, submittedAnswer: String) -> some View {
        VStack(spacing: 6) {
            Label(answerIsCorrect == true ? "Correct!" : "Correct answer: \(question.answerWithTranslation)",
                  systemImage: answerIsCorrect == true ? "checkmark.circle.fill" : "xmark.circle.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(answerIsCorrect == true ? Color.appMastery : Color.appError)
                .multilineTextAlignment(.center)
            if answerIsCorrect == true {
                Text(verbatim: question.answerWithTranslation)
                    .font(.subheadline)
                    .foregroundStyle(Color.appInk)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if answerIsCorrect == false && question.mode != .choices {
                Text("Your answer: \(submittedAnswer)")
                    .font(.caption)
                    .foregroundStyle(Color.subtleText)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(14)
        .background(answerIsCorrect == true ? Color.appMasterySurface : Color.appErrorSurface,
                    in: RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("listeningFeedback")
        .transition(feedbackTransition)
    }

    private func submit(_ answer: String, for question: ListeningQuestion) {
        guard submittedAnswer == nil else { return }
        answerFocused = false
        guard let word = resolveWord(question.wordID) else {
            answerError = String(localized: "The word is no longer in the dictionary.")
            return
        }
        let knowledgeAnswer = question.knowledgeAnswer(answer)
        let isCorrect = KnowledgeProgressService.isCorrect(knowledgeAnswer)
        do {
            try dailyStudy.recordPracticeAnswer(word: word, answer: knowledgeAnswer,
                                                exercise: question.mode.exercise, context: modelContext,
                                                affectsPlan: run == nil)
        } catch {
            answerError = error.localizedDescription
            return
        }
        submittedAnswer = answer
        answerIsCorrect = isCorrect
        if isCorrect { score += 1 }
        // The tiles' Check button disappears, so VoiceOver focus is lost; say what the feedback says.
        if question.mode == .letters {
            AccessibilityNotification.Announcement(
                isCorrect ? String(localized: "Correct!")
                          : String(localized: "Correct answer: \(question.answerWithTranslation)")).post()
        }
        achievements.record(.answer(mode: question.mode.achievementMode, isCorrect: isCorrect))
        if isCorrect { scheduleAdvance() }
    }

    private func speakCurrentQuestion() {
        guard let question = currentQuestion, question.mode == .choices || question.mode == .dictation else { return }
        didSpeak = true
        SpeechService.shared.speak(question.correctAnswer, language: workspaces.pair.term)
    }

    private func scheduleAdvance() {
        advanceTask?.cancel()
        advanceTask = Task { @MainActor in
            do {
                try await Task.sleep(for: .seconds(4))
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            advanceToNextQuestion()
        }
    }

    private func advanceToNextQuestion() {
        guard submittedAnswer != nil else { return }
        submittedAnswer = nil
        answerIsCorrect = nil
        answer = ""
        placements = [:]
        currentIndex += 1
        if let run, currentIndex >= questions.count {
            if !didFinishRun {
                didFinishRun = true
                run.finish(score, questions.count)
            }
            return
        }
        speakCurrentQuestion()
    }

    private var resultView: some View {
        ScrollView {
            VStack(spacing: 20) {
                IconTile(score == questions.count ? "trophy" : "flag.checkered", size: resultIconSize + AppSpacing.m * 2, font: .system(size: resultIconSize), radius: AppRadius.card)
                Text("\(score) of \(questions.count)")
                    .accessibilityIdentifier("listeningResultScore")
                    .font(.largeTitle.weight(.bold))
                    .foregroundStyle(Color.appInk)
                    .monospacedDigit()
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
                    sessionStarted = false
                    startSession()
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
        return switch ratio {
        case 1: String(localized: "Great! Perfect!")
        case 0.7...: String(localized: "Excellent result")
        case 0.4...: String(localized: "Not bad, keep practicing")
        default: String(localized: "Flashcards will help you remember better")
        }
    }
}

#Preview {
    let resources = AppResources.preview
    NavigationStack {
        ListeningPracticeView()
    }
    .modelContainer(resources.container)
    .environment(resources.workspaces)
    .environment(resources.folders)
    .environment(resources.vocabulary)
    .environment(resources.dailyStudy)
    .environment(resources.achievements)
}
