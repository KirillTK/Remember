import Foundation
import SwiftData

enum ListeningAnswerMode: Equatable {
    case choices
    case translation
    case dictation
    case letters

    var exercise: PracticeExercise {
        switch self {
        case .choices: .listeningChoice
        case .translation: .typing
        case .dictation: .dictation
        case .letters: .letters
        }
    }

    // Only .listening feeds "Sharp ear"; other answers still count as answers (D7).
    var achievementMode: PracticeMode { self == .choices || self == .dictation ? .listening : .quiz }
}

/// How a question is asked. `.adaptive` follows the word's tier (the Listening row); Other practice
/// rows and the guided session force `.typing` (see the translation, type the word), `.audio`
/// (listen: choices or dictation) or `.letters` (build the word from tiles).
enum ListeningFormat: Equatable {
    case adaptive, typing, audio, letters
}

extension ListeningFormat {
    /// The mode of the practice.session_* events for a standalone run.
    var practiceMode: PracticeSessionMode {
        switch self {
        case .letters: .buildWord
        case .typing: .spelling
        case .adaptive, .audio: .listening
        }
    }
}

struct ListeningQuestion {
    let wordID: PersistentIdentifier
    let mode: ListeningAnswerMode
    let prompt: String
    let correctAnswer: String
    let translation: String
    let options: [String]
    var letters: LetterTilesPuzzle? = nil

    /// "term — translation" for the answer feedback; the term alone when the translation is blank.
    var answerWithTranslation: String {
        let translation = translation.trimmingCharacters(in: .whitespacesAndNewlines)
        return translation.isEmpty ? correctAnswer : "\(correctAnswer) — \(translation)"
    }

    static func generate(from words: [Word], count: Int, format: ListeningFormat = .adaptive,
                         termLanguage: Language = .polish) -> [ListeningQuestion] {
        generate(questions: words.shuffled(), pool: words, count: count, format: format, termLanguage: termLanguage)
    }

    /// One question per word of `questions.prefix(count)`, in order; distractors come from `pool`.
    static func generate(questions: [Word], pool: [Word], count: Int,
                         format: ListeningFormat, termLanguage: Language = .polish) -> [ListeningQuestion] {
        questions.prefix(count).map { question(for: $0, among: pool, format: format, termLanguage: termLanguage) }
    }

    static func question(for word: Word, among words: [Word],
                         format: ListeningFormat = .adaptive, termLanguage: Language = .polish) -> ListeningQuestion {
        var mode = mode(for: word, format: format)
        var letters: LetterTilesPuzzle?
        if mode == .letters {
            letters = LetterTilesPuzzle(term: word.term, language: termLanguage)
            if letters == nil { mode = .translation }
        }
        var options: [String] = []
        if mode == .choices {
            options = ([word.term] + distractors(for: word, among: words)).shuffled()
            if options.count < 4 { mode = format == .audio ? .dictation : .translation }
        }

        return ListeningQuestion(
            wordID: word.persistentModelID,
            mode: mode,
            prompt: mode == .translation || mode == .letters ? word.translation : word.term,
            correctAnswer: word.term,
            translation: word.translation,
            options: mode == .choices ? options : [],
            letters: letters
        )
    }

    static func mode(for word: Word, format: ListeningFormat) -> ListeningAnswerMode {
        switch format {
        case .adaptive: return mode(for: word)
        case .typing: return .translation
        case .letters: return .letters
        case .audio: return KnowledgeProgressService.tier(for: word) <= 1 ? .choices : .dictation
        }
    }

    static func mode(for word: Word) -> ListeningAnswerMode {
        return switch KnowledgeProgressService.tier(for: word) {
        case 0...1: .choices
        case 2: .translation
        default: .dictation
        }
    }

    func knowledgeAnswer(_ submitted: String) -> KnowledgeAnswer {
        switch mode {
        case .choices: .choice(isCorrect: submitted == correctAnswer)
        case .letters: .choice(isCorrect: Self.matches(submitted, correctAnswer: correctAnswer))
        case .translation, .dictation: .typed(expected: correctAnswer, submitted: submitted)
        }
    }

    static func matches(_ answer: String, correctAnswer: String) -> Bool {
        normalize(answer) == normalize(correctAnswer)
    }

    private static func distractors(for word: Word, among words: [Word]) -> [String] {
        let correct = normalize(word.term)
        var seen: Set<String> = [correct]
        return words.shuffled().compactMap { candidate in
            let answer = candidate.term
            guard candidate.persistentModelID != word.persistentModelID,
                  seen.insert(normalize(answer)).inserted else { return nil }
            return answer
        }.prefix(3).map { $0 }
    }

    private static func normalize(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
            .precomposedStringWithCanonicalMapping
            .lowercased()
    }
}
