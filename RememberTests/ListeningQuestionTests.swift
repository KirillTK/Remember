import XCTest
import SwiftData
@testable import Remember

final class ListeningQuestionTests: XCTestCase {
    func testListeningFormatMapsToPracticeMode() {
        XCTAssertEqual(ListeningFormat.letters.practiceMode, .buildWord)
        XCTAssertEqual(ListeningFormat.typing.practiceMode, .spelling)
        XCTAssertEqual(ListeningFormat.adaptive.practiceMode, .listening)
        XCTAssertEqual(ListeningFormat.audio.practiceMode, .listening)
    }

    func testLastReviewGradeSelectsAdaptiveMode() {
        let word = makeWord("dom", "dom")
        word.lastReviewGradeRawValue = ReviewGrade.again.rawValue
        XCTAssertEqual(ListeningQuestion.mode(for: word), .choices)

        word.lastReviewGradeRawValue = ReviewGrade.hard.rawValue
        XCTAssertEqual(ListeningQuestion.mode(for: word), .choices)

        word.lastReviewGradeRawValue = ReviewGrade.good.rawValue
        XCTAssertEqual(ListeningQuestion.mode(for: word), .translation)

        word.lastReviewGradeRawValue = ReviewGrade.easy.rawValue
        XCTAssertEqual(ListeningQuestion.mode(for: word), .dictation)
    }

    func testConfidenceTierSelectsListeningFormatAcrossAllLevels() {
        let word = makeWord("дом", "dom")
        for tier in 0...1 {
            word.knowledgeTier = tier
            XCTAssertEqual(ListeningQuestion.mode(for: word), .choices)
        }
        word.knowledgeTier = 2
        XCTAssertEqual(ListeningQuestion.mode(for: word), .translation)
        word.knowledgeTier = 3
        XCTAssertEqual(ListeningQuestion.mode(for: word), .dictation)
    }

    func testLegacyWordsUseTheirExistingSRSState() {
        let newWord = makeWord("дом", "dom")
        XCTAssertEqual(ListeningQuestion.mode(for: newWord), .choices)

        let hardWord = makeWord("дом", "dom")
        hardWord.repetitions = 1
        hardWord.easeFactor = 2.35
        XCTAssertEqual(ListeningQuestion.mode(for: hardWord), .choices)

        let goodWord = makeWord("дом", "dom")
        goodWord.repetitions = 2
        XCTAssertEqual(ListeningQuestion.mode(for: goodWord), .translation)

        let easyWord = makeWord("дом", "dom")
        easyWord.repetitions = 1
        easyWord.easeFactor = 2.65
        XCTAssertEqual(ListeningQuestion.mode(for: easyWord), .dictation)
    }

    func testChoiceQuestionHasFourDistinctPolishAnswers() {
        let words = ["dom", "kot", "pies", "woda"].map { makeWord("слово", $0) }
        let question = ListeningQuestion.question(for: words[0], among: words)

        XCTAssertEqual(question.mode, .choices)
        XCTAssertEqual(question.options.count, 4)
        XCTAssertEqual(Set(question.options.map { $0.lowercased() }).count, 4)
        XCTAssertTrue(question.options.contains("dom"))
        XCTAssertEqual(question.prompt, "dom")
    }

    func testDuplicateOrInsufficientSpellingsFallBackToTyping() {
        let duplicateWords = [makeWord("один", "dom"), makeWord("два", "dom"), makeWord("три", "kot")]
        let question = ListeningQuestion.question(for: duplicateWords[0], among: duplicateWords)

        XCTAssertEqual(question.mode, .translation)
        XCTAssertTrue(question.options.isEmpty)
        XCTAssertEqual(question.prompt, "один")
    }

    func testSpellingMatchesIgnoreCaseWhitespaceAndCanonicalCompositionButNotDiacritics() {
        XCTAssertTrue(ListeningQuestion.matches("  ŁÓDŹ\n", correctAnswer: "łódź"))
        XCTAssertTrue(ListeningQuestion.matches("z\u{0307}ółć", correctAnswer: "żółć"))
        XCTAssertFalse(ListeningQuestion.matches("lodz", correctAnswer: "łódź"))
    }

    func testSchedulerStoresTheLatestCardGrade() {
        let word = makeWord("дом", "dom")
        SRSEngine.apply(.easy, to: word)
        XCTAssertEqual(word.lastReviewGradeRawValue, ReviewGrade.easy.rawValue)

        SRSEngine.apply(.hard, to: word)
        XCTAssertEqual(word.lastReviewGradeRawValue, ReviewGrade.hard.rawValue)
    }

    private func makeWord(_ russian: String, _ polish: String) -> Word {
        Word(russian: russian, polish: polish, side: .term)
    }

    func testQuestionsUseTheStudiedSideForAnyPair() {
        let german = LanguagePair(term: .german, translation: .russian)
        let words = ["Haus": "дом", "Auto": "машина", "Brot": "хлеб", "Buch": "книга"].map { term, translation in
            Word(entry: WordEntry(term: term, translation: translation, enteredSide: .translation),
                 pair: german, workspaceID: nil)
        }
        let word = words[0]
        word.knowledgeTier = 2
        let translationQuestion = ListeningQuestion.question(for: word, among: words)
        XCTAssertEqual(translationQuestion.mode, .translation)
        XCTAssertEqual(translationQuestion.prompt, word.translation)
        XCTAssertEqual(translationQuestion.correctAnswer, word.term)

        word.knowledgeTier = 0
        let choices = ListeningQuestion.question(for: word, among: words)
        XCTAssertEqual(choices.mode, .choices)
        XCTAssertEqual(Set(choices.options), Set(words.map(\.term)))
    }

    // MARK: Guided formats

    private func fourWords(tier: Int? = nil) -> [Word] {
        let words = ["dom", "kot", "pies", "woda"].map { makeWord("слово \($0)", $0) }
        if let tier { words.forEach { $0.knowledgeTier = tier } }
        return words
    }

    func testTypingFormatIsAlwaysTheTranslationTaskAtEveryTier() {
        for tier in 0...3 {
            let words = fourWords(tier: tier)
            let question = ListeningQuestion.question(for: words[0], among: words, format: .typing)
            XCTAssertEqual(question.mode, .translation, "tier \(tier)")
            XCTAssertEqual(question.prompt, words[0].translation)
            XCTAssertEqual(question.correctAnswer, "dom")
            XCTAssertTrue(question.options.isEmpty)
        }
    }

    func testAudioFormatChoosesAtLowTiersAndDictatesFromTierTwo() {
        for tier in 0...1 {
            let words = fourWords(tier: tier)
            let question = ListeningQuestion.question(for: words[0], among: words, format: .audio)
            XCTAssertEqual(question.mode, .choices, "tier \(tier)")
            XCTAssertEqual(question.options.count, 4)
            XCTAssertEqual(question.prompt, "dom")
        }
        for tier in 2...3 {
            let words = fourWords(tier: tier)
            let question = ListeningQuestion.question(for: words[0], among: words, format: .audio)
            XCTAssertEqual(question.mode, .dictation, "tier \(tier), never the typing task")
            XCTAssertTrue(question.options.isEmpty)
        }
    }

    func testAudioFormatFallsBackToDictationWithFewerThanFourOptions() {
        let words = Array(fourWords(tier: 0).prefix(3))
        let question = ListeningQuestion.question(for: words[0], among: words, format: .audio)
        XCTAssertEqual(question.mode, .dictation)
        XCTAssertEqual(question.prompt, "dom")
        XCTAssertTrue(question.options.isEmpty)
        let adaptive = ListeningQuestion.question(for: words[0], among: words)
        XCTAssertEqual(adaptive.mode, .translation, "the adaptive format keeps its old fallback")
    }

    func testAdaptiveFormatIsUnchanged() {
        let words = fourWords()
        for (tier, expected) in [(0, ListeningAnswerMode.choices), (1, .choices), (2, .translation), (3, .dictation)] {
            words[0].knowledgeTier = tier
            XCTAssertEqual(ListeningQuestion.question(for: words[0], among: words, format: .adaptive).mode, expected)
            XCTAssertEqual(ListeningQuestion.mode(for: words[0]), expected)
        }
    }

    func testGenerateKeepsTheOrderOfTheQuestionWords() {
        let words = fourWords(tier: 2)
        let ordered = [words[2], words[0], words[3]]
        let questions = ListeningQuestion.generate(questions: ordered, pool: words, count: 10, format: .typing)
        XCTAssertEqual(questions.map(\.wordID), ordered.map(\.persistentModelID))
        XCTAssertEqual(ListeningQuestion.generate(questions: ordered, pool: words, count: 2, format: .audio).count, 2)
    }

    func testQuestionCarriesTheTranslationInEveryMode() {
        let german = LanguagePair(term: .german, translation: .russian)
        let polish = ["kot": "кот", "dom": "дом", "woda": "вода", "chleb": "хлеб"]
        let words = polish.map { term, translation in
            Word(entry: WordEntry(term: term, translation: translation, enteredSide: .term), pair: .polishRussian,
                 workspaceID: nil)
        } + [Word(entry: WordEntry(term: "Haus", translation: "дом", enteredSide: .translation), pair: german,
                  workspaceID: nil)]
        for word in words {
            for tier in [1, 2, 3] {
                word.knowledgeTier = tier
                let question = ListeningQuestion.question(for: word, among: words)
                XCTAssertEqual(question.translation, word.translation, "tier \(tier): \(question.mode)")
                XCTAssertEqual(question.correctAnswer, word.term)
            }
            XCTAssertEqual(ListeningQuestion.question(for: word, among: words, format: .typing).translation,
                           word.translation)
            XCTAssertEqual(ListeningQuestion.question(for: word, among: words, format: .audio).translation,
                           word.translation)
        }
    }

    func testAnswerWithTranslationJoinsTermAndTranslation() {
        let word = Word(entry: WordEntry(term: "sześć", translation: "шесть", enteredSide: .term),
                        pair: .polishRussian, workspaceID: nil)
        XCTAssertEqual(ListeningQuestion.question(for: word, among: [word]).answerWithTranslation, "sześć — шесть")
        word.translation = "  "
        XCTAssertEqual(ListeningQuestion.question(for: word, among: [word]).answerWithTranslation, "sześć")
    }

    func testAnswerModeMapsToItsExercise() {
        XCTAssertEqual(ListeningAnswerMode.choices.exercise, .listeningChoice)
        XCTAssertEqual(ListeningAnswerMode.translation.exercise, .typing)
        XCTAssertEqual(ListeningAnswerMode.dictation.exercise, .dictation)
        XCTAssertEqual(ListeningAnswerMode.letters.exercise, .letters)
    }

    func testOnlyAudioAnswersCountAsListeningForAchievements() {
        XCTAssertEqual(ListeningAnswerMode.choices.achievementMode, .listening)
        XCTAssertEqual(ListeningAnswerMode.dictation.achievementMode, .listening)
        XCTAssertEqual(ListeningAnswerMode.letters.achievementMode, .quiz)
        XCTAssertEqual(ListeningAnswerMode.translation.achievementMode, .quiz)
    }

    func testLettersFormatAsksTheTranslationWithAPuzzle() {
        for tier in [0, 3] {
            let words = fourWords(tier: tier)
            let question = ListeningQuestion.question(for: words[0], among: words, format: .letters)
            XCTAssertEqual(question.mode, .letters, "tier \(tier)")
            XCTAssertEqual(question.prompt, words[0].translation)
            XCTAssertEqual(question.correctAnswer, "dom")
            XCTAssertNotNil(question.letters)
            XCTAssertTrue(question.options.isEmpty)
        }
    }

    func testLettersFormatFallsBackToTypingWithoutLetters() {
        let word = makeWord("три", "123")
        let question = ListeningQuestion.question(for: word, among: [word], format: .letters)
        XCTAssertEqual(question.mode, .translation)
        XCTAssertNil(question.letters)
    }

    func testOnlyLettersQuestionsCarryAPuzzle() {
        let words = fourWords(tier: 3)
        for format in [ListeningFormat.audio, .typing, .adaptive] {
            XCTAssertNil(ListeningQuestion.question(for: words[0], among: words, format: format).letters)
        }
    }

    func testKnowledgeAnswerPerMode() {
        let words = fourWords(tier: 0)
        let kot = makeWord("кот", "kot")
        let letters = ListeningQuestion.question(for: kot, among: words, format: .letters)
        XCTAssertEqual(letters.knowledgeAnswer("kot"), .choice(isCorrect: true))
        XCTAssertEqual(letters.knowledgeAnswer(" KOT "), .choice(isCorrect: true))
        XCTAssertEqual(letters.knowledgeAnswer("tok"), .choice(isCorrect: false))
        let choices = ListeningQuestion(wordID: kot.persistentModelID, mode: .choices, prompt: "kot",
                                        correctAnswer: "kot", translation: "кот", options: [])
        XCTAssertEqual(choices.knowledgeAnswer("kot"), .choice(isCorrect: true))
        XCTAssertEqual(choices.knowledgeAnswer("KOT"), .choice(isCorrect: false))
        let typing = ListeningQuestion.question(for: kot, among: words, format: .typing)
        XCTAssertEqual(typing.knowledgeAnswer("kto"), .typed(expected: "kot", submitted: "kto"))
    }
}
