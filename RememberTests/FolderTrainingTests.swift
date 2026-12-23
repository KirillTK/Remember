import XCTest
@testable import Remember

final class FolderTrainingTests: XCTestCase {
    @MainActor
    func testQuizPromptsAndDistractorsStayInsideSelectedFolder() {
        let folderID = UUID()
        let pairs = [("вода", "woda"), ("хлеб", "chleb"), ("чай", "herbata"), ("кофе", "kawa")]
        let members = pairs.map { russian, polish in
            let word = Word(russian: russian, polish: polish, side: .term)
            return word
        }
        let outsider = Word(russian: "поезд", polish: "pociąg", side: .term)
        let index = MembershipIndex.linking(members, to: folderID)
        let scoped = FolderStore.words(members + [outsider], in: folderID, memberships: index)
        let questions = QuizQuestion.generate(from: scoped, count: 10)
        XCTAssertEqual(questions.count, 4)
        for question in questions {
            let sourceWord = members.first { $0.persistentModelID == question.wordID }
            XCTAssertNotNil(sourceWord)
            XCTAssertEqual(sourceWord?.text(on: question.promptSide), question.prompt)
            XCTAssertEqual(sourceWord?.text(on: question.promptSide.other), question.correctAnswer)
            XCTAssertTrue(members.map { $0.text(on: question.promptSide) }.contains(question.prompt))
            let allowedAnswers = Set(members.map { $0.text(on: question.promptSide.other) })
            XCTAssertTrue(Set(question.options).isSubset(of: allowedAnswers))
            XCTAssertTrue(question.options.contains(question.correctAnswer))
        }
        XCTAssertTrue(QuizQuestion.generate(from: FolderStore.words(members, in: UUID(), memberships: index), count: 10).isEmpty)
    }

    @MainActor
    func testGuidedQuizMakesOneQuestionPerWordInOrderWithDistractorsFromThePool() {
        let pairs = [("вода", "woda"), ("хлеб", "chleb"), ("чай", "herbata"), ("кофе", "kawa"), ("сыр", "ser")]
        let pool = pairs.map { Word(russian: $0.0, polish: $0.1, side: .term) }
        let asked = [pool[3], pool[0]]
        let questions = QuizQuestion.generate(questions: asked, pool: pool, count: 10)
        XCTAssertEqual(questions.map(\.wordID), asked.map(\.persistentModelID))
        for (question, word) in zip(questions, asked) {
            XCTAssertEqual(word.text(on: question.promptSide), question.prompt)
            XCTAssertEqual(word.text(on: question.promptSide.other), question.correctAnswer)
            XCTAssertEqual(question.options.count, 4)
            XCTAssertEqual(question.options.filter { $0 == question.correctAnswer }.count, 1)
            let allowed = Set(pool.map { $0.text(on: question.promptSide.other) })
            XCTAssertTrue(Set(question.options).isSubset(of: allowed))
        }
        XCTAssertEqual(QuizQuestion.generate(questions: asked, pool: pool, count: 1).count, 1)
    }

    @MainActor
    func testGuidedQuizNeedsAPoolOfFour() {
        let pool = [("вода", "woda"), ("хлеб", "chleb"), ("чай", "herbata")]
            .map { Word(russian: $0.0, polish: $0.1, side: .term) }
        XCTAssertTrue(QuizQuestion.generate(questions: pool, pool: pool, count: 10).isEmpty)
    }

    // MARK: - Quiz options

    /// Enough repeats for the random prompt side to cover both sides.
    private let promptSideRepeats = 64

    @MainActor
    func testQuizNeverOffersAHomonymsOtherTranslation() {
        let pool = quizWords([("zamek", "замок"), ("zamek", "молния"), ("kot", "кот"), ("dom", "дом")])
        assertQuizOptions(for: pool[0], pool: pool, term: ["замок", "кот", "дом"], translation: ["zamek", "kot", "dom"])
        assertQuizOptions(for: pool[1], pool: pool, term: ["молния", "кот", "дом"], translation: ["zamek", "kot", "dom"])
    }

    @MainActor
    func testQuizNeverOffersASynonymDirectlyOrThroughAnotherRow() {
        let pool = quizWords([("zamek", "замок"), ("zamek", "молния"), ("zip", "молния"), ("kot", "кот"), ("dom", "дом")])
        assertQuizOptions(for: pool[0], pool: pool,
                          term: ["замок", "кот", "дом"], translation: ["zamek", "zip", "kot", "dom"])
        assertQuizOptions(for: pool[1], pool: pool,
                          term: ["молния", "кот", "дом"], translation: ["zamek", "kot", "dom"])
        assertQuizOptions(for: pool[2], pool: pool,
                          term: ["молния", "замок", "кот", "дом"], translation: ["zip", "kot", "dom"])
    }

    @MainActor
    func testQuizTreatsOneSharedMeaningAsAConflict() {
        let pool = quizWords([("zamek", "замок, молния"), ("zip", "Молния "), ("pić / wypić", "пить"),
                              ("wypić", "выпить"), ("kot", "кот")])
        assertQuizOptions(for: pool[0], pool: pool,
                          term: ["замок, молния", "пить", "выпить", "кот"],
                          translation: ["zamek", "pić / wypić", "wypić", "kot"])
        assertQuizOptions(for: pool[2], pool: pool,
                          term: ["пить", "замок, молния", "Молния ", "кот"],
                          translation: ["pić / wypić", "zamek", "zip", "kot"])
    }

    @MainActor
    func testQuizOptionsNeverDifferOnlyByCaseOrSpaces() {
        let pool = quizWords([("dom", "дом"), ("budynek", " ДОМ"), ("stacja metra", "станция метро"),
                              ("Stacja  metra ", "Станция  метро "), ("kot", "кот")])
        let compact: (String) -> String = { $0.lowercased().filter { !$0.isWhitespace } }
        assertQuizOptions(for: pool[0], pool: pool, comparedBy: compact,
                          term: ["дом", "станцияметро", "кот"], translation: ["dom", "stacjametra", "kot"])
        assertQuizOptions(for: pool[4], pool: pool, comparedBy: compact,
                          term: ["кот", "дом", "станцияметро"], translation: ["kot", "dom", "budynek", "stacjametra"])
    }

    @MainActor
    func testQuizGivesFewerOptionsWhenDistractorsRunOut() {
        let pool = quizWords([("zamek", "замок"), ("zamek", "молния"), ("zamek", "застёжка"), ("kot", "кот")])
        assertQuizOptions(for: pool[0], pool: pool, term: ["замок", "кот"], translation: ["zamek", "kot"])
    }

    @MainActor
    func testQuizSkipsAWordWithoutDistractorsAndKeepsTheOrder() {
        let pool = quizWords([("zamek", "замок"), ("zip", "молния"), ("zamek", "молния"), ("zip", "замок"),
                              ("kłódka", "висячий"), ("zamek", "висячий"), ("kłódka", "замок")])
        let zip = pool[1], padlock = pool[4]
        for _ in 0..<promptSideRepeats {
            let questions = QuizQuestion.generate(questions: [zip, pool[0], padlock], pool: pool, count: 3)
            XCTAssertEqual(questions.map(\.wordID), [zip, padlock].map(\.persistentModelID))
            for question in questions {
                XCTAssertEqual(question.options.sorted(),
                               question.promptSide == .term ? ["висячий", "молния"] : ["kłódka", "zip"])
            }
        }
        let homonyms = quizWords([("zamek", "замок"), ("zamek", "молния"), ("zamek", "застёжка"), ("zamek", "крепость")])
        XCTAssertTrue(QuizQuestion.generate(questions: homonyms, pool: homonyms, count: 10).isEmpty)
    }

    @MainActor
    func testQuizNeverOffersATranslationKnownOnlyOutsideTheFolder() {
        let folder = quizWords([("zamek", "замок"), ("zip", "молния"), ("kot", "кот"), ("dom", "дом")])
        let workspace = folder + quizWords([("zamek", "молния"), ("pies", "собака")])
        assertQuizOptions(for: folder[0], pool: folder, known: workspace,
                          term: ["замок", "кот", "дом"], translation: ["zamek", "zip", "kot", "dom"])
        assertQuizOptions(for: folder[1], pool: folder, known: workspace,
                          term: ["молния", "замок", "кот", "дом"], translation: ["zip", "kot", "dom"])
    }

    /// Texts are assigned after creation because `Word.init` trims and lowercases them.
    private func quizWords(_ pairs: [(term: String, translation: String)]) -> [Word] {
        pairs.map { pair in
            let word = Word(russian: pair.translation, polish: pair.term, side: .term)
            word.term = pair.term
            word.translation = pair.translation
            return word
        }
    }

    /// The prompt side is random: asks `word` `promptSideRepeats` times and checks every question against the options
    /// expected for its side.
    @MainActor
    private func assertQuizOptions(for word: Word, pool: [Word], known: [Word] = [],
                                   comparedBy form: (String) -> String = { $0 },
                                   term: [String], translation: [String],
                                   file: StaticString = #filePath, line: UInt = #line) {
        let questions = QuizQuestion.generate(questions: Array(repeating: word, count: promptSideRepeats), pool: pool,
                                              count: promptSideRepeats, known: known)
        XCTAssertEqual(questions.count, promptSideRepeats, file: file, line: line)
        XCTAssertEqual(Set(questions.map(\.promptSide)).count, 2, "both prompt sides", file: file, line: line)
        for question in questions {
            let answerSide = question.promptSide.other
            XCTAssertEqual(question.correctAnswer, word.text(on: answerSide), file: file, line: line)
            XCTAssertEqual(question.options.filter { $0 == question.correctAnswer }.count, 1, file: file, line: line)
            XCTAssertTrue(Set(question.options).isSubset(of: pool.map { $0.text(on: answerSide) }), file: file, line: line)
            XCTAssertEqual(question.options.map(form).sorted(),
                           (question.promptSide == .term ? term : translation).sorted(), file: file, line: line)
        }
    }
}
