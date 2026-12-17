import XCTest
@testable import Remember

final class LetterTilesPuzzleTests: XCTestCase {
    private func puzzle(_ term: String, _ language: Language = .polish) -> LetterTilesPuzzle {
        LetterTilesPuzzle(term: term, language: language)!
    }

    private func tiles(_ term: String, _ language: Language = .polish) -> String {
        String(puzzle(term, language).tiles)
    }

    func testKotHasThreeSlotsAndLookAlikeDecoys() {
        XCTAssertEqual(puzzle("kot").slotCount, 3)
        XCTAssertEqual(puzzle("kot").tiles, ["d", "g", "k", "o", "ó", "t"])
    }

    func testDecoysFollowLetterOrderThenTableOrder() {
        XCTAssertEqual(puzzle("jabłko").tiles, ["a", "ą", "b", "j", "k", "l", "ł", "o", "p"])
    }

    func testDecoysPadFromVowels() {
        XCTAssertEqual(tiles("mama"), "aaąemm")
        XCTAssertEqual(tiles("w"), "afw")
    }

    func testNonLettersAreFixedCells() {
        let phrase = puzzle("dzień dobry")
        XCTAssertEqual(phrase.slotCount, 10)
        XCTAssertEqual(phrase.slotCells, [0, 1, 2, 3, 4, 6, 7, 8, 9, 10])
        XCTAssertEqual(String(phrase.tiles), "bddeińorty" + "zźż")
        XCTAssertEqual(puzzle("e-mail").slotCount, 5)
        XCTAssertEqual(puzzle("co?").slotCount, 2)
    }

    func testDecoysUseOnlyTheTermLanguage() {
        XCTAssertEqual(tiles("Haus", .german), "aähsßuü")
        XCTAssertEqual(tiles("cat", .english), "acdet")
        XCTAssertTrue(puzzle("cat", .english).tiles.allSatisfy { ("a"..."z").contains($0) })
    }

    func testUppercaseIsLowercasedTileAndAssembledKeepsCase() {
        let word = puzzle("Łódź")
        XCTAssertEqual(String(word.tiles), "dlłoóuź")
        var placements: [Int: Int] = [:]
        for letter in "łódź" { placements = word.placing(tile: word.tiles.firstIndex(of: letter)!, in: placements) }
        XCTAssertEqual(word.assembled(placements), "Łódź")
    }

    func testNoLettersOrTooManyGivesNil() {
        for term in ["", " ", "123", "?!", String(repeating: "a", count: 17)] {
            XCTAssertNil(LetterTilesPuzzle(term: term, language: .polish), term)
        }
        XCTAssertNotNil(LetterTilesPuzzle(term: "przedsiębiorstwo", language: .polish))
    }

    func testPlacingFillsLowestEmptySlotIgnoresUsedTilesAndFullPuzzle() {
        let phrase = puzzle("dzień dobry")
        var placements: [Int: Int] = [:]
        for _ in 0..<5 { placements = phrase.placing(tile: placements.count, in: placements) }
        XCTAssertEqual(placements.keys.sorted(), [0, 1, 2, 3, 4])
        placements = phrase.placing(tile: 5, in: placements)
        XCTAssertNotNil(placements[6], "the space (cell 5) is skipped")
        XCTAssertNil(placements[5])
        XCTAssertEqual(phrase.placing(tile: 5, in: placements), placements, "a used tile is ignored")
        placements[2] = nil
        XCTAssertEqual(phrase.placing(tile: 12, in: placements)[2], 12, "the freed cell is refilled")
        XCTAssertFalse(phrase.isComplete(placements))
        var full: [Int: Int] = [:]
        for tile in 0..<phrase.slotCount { full = phrase.placing(tile: tile, in: full) }
        XCTAssertTrue(phrase.isComplete(full))
        XCTAssertEqual(phrase.placing(tile: 12, in: full), full)
    }

    func testDuplicateLettersAcceptEitherTile() {
        let word = puzzle("mama")   // tiles a a ą e m m
        for (first, second) in [(0, 1), (1, 0)] {
            let placements = [0: 4, 1: first, 2: 5, 3: second]
            XCTAssertTrue((0..<4).allSatisfy { word.isSlotCorrect($0, placements) })
            XCTAssertEqual(word.assembled(placements), "mama")
        }
        XCTAssertFalse(word.isSlotCorrect(1, [1: 2]))
    }

    func testAssembledDoesNotTrapOnAnUppercasingLetterInACapitalCell() {
        let word = puzzle("Sack", .german)
        let sharpS = word.tiles.firstIndex(of: "ß")!
        let assembled = word.assembled([0: sharpS])
        XCTAssertEqual(assembled, "SS")
        XCTAssertNotEqual(assembled, "Sack")
    }

    func testSameTermGivesSamePuzzle() {
        XCTAssertEqual(puzzle("jabłko"), puzzle("jabłko"))
    }
}
