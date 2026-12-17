import Foundation

/// The "Build the word" task for one term. Pure and deterministic; rules in letter-tiles-practice.md.
struct LetterTilesPuzzle: Equatable {
    struct Cell: Equatable { let character: Character; let isSlot: Bool }

    static let maxLetters = 16

    let cells: [Cell]
    let tiles: [Character]

    // Tile alphabets and look-alike letters per term language.
    private static let alphabets: [String: String] = [
        "pl": "aąbcćdeęfghijklłmnńoópqrsśtuvwxyzźż",
        "de": "aäbcdefghijklmnoöpqrsßtuüvwxyz",
    ]
    private static let defaultAlphabet = "abcdefghijklmnopqrstuvwxyz"
    private static let twins: [Character: [Character]] = [
        "a": ["ą", "ä"], "ą": ["a"], "ä": ["a"], "c": ["ć"], "ć": ["c"], "e": ["ę"], "ę": ["e"],
        "l": ["ł"], "ł": ["l"], "n": ["ń"], "ń": ["n"], "o": ["ó", "ö"], "ó": ["o", "u"], "ö": ["o"],
        "u": ["ó", "ü"], "ü": ["u"], "s": ["ś", "ß"], "ś": ["s"], "ß": ["s"], "z": ["ż", "ź"],
        "ż": ["z", "ź"], "ź": ["z", "ż"], "i": ["y"], "y": ["i"], "b": ["p"], "p": ["b"], "d": ["t"],
        "t": ["d"], "g": ["k"], "k": ["g"], "w": ["f"], "f": ["w"],
    ]
    private static let filler: [Character] = ["a", "e", "i", "o", "u", "y"]

    init?(term: String, language: Language) {
        let text = term.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping
        let cells = text.map { Cell(character: $0, isSlot: $0.isLetter) }
        let letters = cells.filter(\.isSlot).map { $0.character.lowercased().first ?? $0.character }
        guard !letters.isEmpty, letters.count <= Self.maxLetters else { return nil }

        let alphabet = Array(Self.alphabets[language.code] ?? Self.defaultAlphabet)
        var decoys: [Character] = []
        func take(_ candidate: Character) {
            if alphabet.contains(candidate), !letters.contains(candidate), !decoys.contains(candidate) {
                decoys.append(candidate)
            }
        }
        var seen: [Character] = []
        for letter in letters where !seen.contains(letter) {
            seen.append(letter)
            for twin in Self.twins[letter] ?? [] where decoys.count < 3 { take(twin) }
        }
        for letter in Self.filler where decoys.count < 2 { take(letter) }

        func rank(_ character: Character) -> Int { alphabet.firstIndex(of: character) ?? alphabet.count }
        self.cells = cells
        // Outside the alphabet (an "é" in an English loan word) sorts after it, by its string.
        self.tiles = (letters + decoys).sorted { (rank($0), String($0)) < (rank($1), String($1)) }
    }

    /// Cell indices of the slots, in order.
    var slotCells: [Int] { cells.indices.filter { cells[$0].isSlot } }
    var slotCount: Int { slotCells.count }

    /// `placements`: cell index to tile index. Puts an unused tile into the lowest empty slot.
    func placing(tile: Int, in placements: [Int: Int]) -> [Int: Int] {
        guard tiles.indices.contains(tile), !placements.values.contains(tile),
              let cell = slotCells.first(where: { placements[$0] == nil }) else { return placements }
        var result = placements
        result[cell] = tile
        return result
    }

    func isComplete(_ placements: [Int: Int]) -> Bool { placements.count == slotCount }

    /// The cells with each slot replaced by its tile in the cell's case; empty slots are dropped.
    func assembled(_ placements: [Int: Int]) -> String {
        // A String, not a Character: "ß".uppercased() is "SS".
        var result = ""
        for index in cells.indices {
            guard cells[index].isSlot else { result.append(cells[index].character); continue }
            guard let tile = placements[index] else { continue }
            let letter = String(tiles[tile])
            result += cells[index].character.isUppercase ? letter.uppercased() : letter
        }
        return result
    }

    func isSlotCorrect(_ cell: Int, _ placements: [Int: Int]) -> Bool {
        guard cells.indices.contains(cell), let tile = placements[cell] else { return false }
        return String(tiles[tile]) == cells[cell].character.lowercased()
    }
}
