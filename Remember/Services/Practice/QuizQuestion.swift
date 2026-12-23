import Foundation
import SwiftData

struct QuizQuestion {
    let wordID: PersistentIdentifier
    let prompt: String
    let promptSide: WordSide
    let correctAnswer: String
    let options: [String]

    static func generate(from words: [Word], count: Int, known: [Word] = []) -> [QuizQuestion] {
        generate(questions: words.shuffled(), pool: words, count: count, known: known)
    }

    /// One question per word of `questions.prefix(count)`, in order, with distractors from `pool`; a word
    /// with no valid distractor is skipped. Needs a pool of at least four words. `known` words are never
    /// offered, but their translations also count as correct.
    static func generate(questions: [Word], pool: [Word], count: Int, known: [Word] = []) -> [QuizQuestion] {
        guard pool.count >= 4 else { return [] }
        // Built once per call: normalizing a large dictionary for every question is slow.
        let terms = (pool + known).map { meanings($0.term) }
        let translations = (pool + known).map { meanings($0.translation) }
        return questions.prefix(count).compactMap { word in
            let promptSide: WordSide = Bool.random() ? .translation : .term
            let answerSide = promptSide.other
            let correct = word.text(on: answerSide)
            let (prompts, answers) = promptSide == .term ? (terms, translations) : (translations, terms)
            let promptMeanings = meanings(word.text(on: promptSide))
            // Every known answer to this prompt, not only this word's own.
            var correctMeanings = meanings(correct)
            for (prompt, answer) in zip(prompts, answers) where !prompt.isDisjoint(with: promptMeanings) {
                correctMeanings.formUnion(answer)
            }
            var seen: Set<Set<String>> = [meanings(correct)]
            var distractors: [String] = []
            for index in pool.indices.shuffled() where distractors.count < 3 {
                if answers[index].isDisjoint(with: correctMeanings), seen.insert(answers[index]).inserted {
                    distractors.append(pool[index].text(on: answerSide))
                }
            }
            guard !distractors.isEmpty else { return nil }
            return QuizQuestion(
                wordID: word.persistentModelID,
                prompt: word.text(on: promptSide),
                promptSide: promptSide,
                correctAnswer: correct,
                options: ([correct] + distractors).shuffled()
            )
        }
    }

    /// Whitespace is dropped so texts that differ only by spaces match; "/" separates variants.
    private static func meanings(_ text: String) -> Set<String> {
        GameMeaning.set(text.filter { !$0.isWhitespace }.replacingOccurrences(of: "/", with: ","))
    }
}
