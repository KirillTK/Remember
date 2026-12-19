import XCTest
@testable import Remember

@MainActor
final class CatalogLoaderTests: XCTestCase {
    private func data(_ text: String) -> Data { Data(text.utf8) }

    private let concepts = """
    {"version":1,"concepts":[{"id":"a.noun","level":"A1","topic":"food","pos":"noun","rank":1},
                             {"id":"b.noun","level":"A1","topic":"home","pos":"noun","rank":2}]}
    """
    private func terms(_ body: String, language: String = "pl") -> Data {
        data("{\"version\":1,\"language\":\"\(language)\",\"entries\":[\(body)]}")
    }
    private func glosses(_ body: String, language: String = "ru") -> Data {
        data("{\"version\":1,\"language\":\"\(language)\",\"entries\":[\(body)]}")
    }

    func testBundledCatalogJoinsEverySelectablePairWithTheSameOrder() throws {
        let bundle = try BundleCatalogSource(bundle: .main).load()
        let translations = ["ru", "uk", "en", "pl", "de", "es"]
        for term in ["pl", "de", "en", "es"] {
            for translation in translations where term != translation {
                let joined = try XCTUnwrap(CatalogLoader.join(bundle, term: term, translation: translation),
                                           "\(term) <- \(translation)")
                XCTAssertGreaterThanOrEqual(joined.entries.count, 350, "\(term) <- \(translation)")
            }
        }
        // Every topic except Other has its own A1 set.
        let topics = Set(bundle.concepts.values.filter { $0.level == .a1 }.map(\.topic))
        XCTAssertEqual(topics, Set(WordCategory.allCases.filter { $0 != .other }))
        for translation in translations {
            let orders = try ["pl", "de", "en", "es"].filter { $0 != translation }.map { term in
                try XCTUnwrap(CatalogLoader.join(bundle, term: term, translation: translation)).entries.map(\.id)
            }
            XCTAssertTrue(orders.dropFirst().allSatisfy { $0 == orders[0] }, "same order for \(translation)")
        }
    }

    func testConceptMissingOnEitherSideIsSkipped() throws {
        let bundle = try CatalogLoader.decode(
            concepts: data(concepts),
            terms: ["pl": terms(#"{"id":"a.noun","term":"woda"},{"id":"b.noun","term":"dom"}"#)],
            glosses: ["ru": glosses(#"{"id":"a.noun","gloss":"вода"}"#)])
        let joined = try XCTUnwrap(CatalogLoader.join(bundle, term: "pl", translation: "ru"))
        XCTAssertEqual(joined.entries.map(\.id), ["a.noun"])
        XCTAssertNil(CatalogLoader.join(bundle, term: "de", translation: "ru"), "a missing language file means no catalog")
        XCTAssertNil(CatalogLoader.join(bundle, term: "pl", translation: "uk"))
    }

    func testTermFileIsTheGlossWhenNoGlossFileExists() throws {
        let bundle = try CatalogLoader.decode(
            concepts: data(concepts),
            terms: ["en": terms(#"{"id":"a.noun","term":"water","example":"Water."}"#, language: "en"),
                    "de": terms(#"{"id":"a.noun","term":"das Wasser","example":"Das Wasser."}"#, language: "de")],
            glosses: [:])
        let entry = try XCTUnwrap(CatalogLoader.join(bundle, term: "en", translation: "de")?.entries.first)
        XCTAssertEqual(entry.gloss, "das Wasser")
        XCTAssertEqual(entry.exampleTranslation, "Das Wasser.")
    }

    func testBundledCatalogCoversTheSymmetricPairs() {
        let store = CatalogStore(source: BundleCatalogSource(bundle: .main))
        for (term, translation) in [(Language.english, Language.german), (.polish, .german),
                                    (.german, .english), (.german, .polish), (.english, .polish), (.polish, .english)] {
            XCTAssertTrue(store.hasCatalog(LanguagePair(term: term, translation: translation)), term.code + translation.code)
        }
    }

    func testExampleTranslationIsDroppedWithoutAnExample() throws {
        let bundle = try CatalogLoader.decode(
            concepts: data(concepts),
            terms: ["pl": terms(#"{"id":"a.noun","term":"woda"},{"id":"b.noun","term":"dom","example":"To dom."}"#)],
            glosses: ["ru": glosses(#"{"id":"a.noun","gloss":"вода","example":"Это вода."},{"id":"b.noun","gloss":"дом","example":"Это дом."}"#)])
        let joined = try XCTUnwrap(CatalogLoader.join(bundle, term: "pl", translation: "ru"))
        XCTAssertNil(joined.entries[0].exampleTranslation)
        XCTAssertEqual(joined.entries[1].exampleTranslation, "Это дом.")
    }

    func testStrictFormatRejectsBadInput() {
        func fails(_ concepts: String? = nil, terms: Data? = nil, _ expected: CatalogError? = nil,
                   file: StaticString = #filePath, line: UInt = #line) {
            XCTAssertThrowsError(try CatalogLoader.decode(concepts: data(concepts ?? self.concepts),
                                                          terms: terms.map { ["pl": $0] } ?? [:], glosses: [:]),
                                 file: file, line: line) { error in
                if let expected { XCTAssertEqual(error as? CatalogError, expected, file: file, line: line) }
            }
        }
        fails(#"{"version":1,"concepts":[{"id":"a.noun","level":"A1","topic":"food","pos":"noun","rank":1,"x":1}]}"#,
              .unknownKey("x"))
        fails(#"{"version":1,"concepts":[{"id":"a.noun","level":"C2","topic":"food","pos":"noun","rank":1}]}"#)
        fails(#"{"version":1,"concepts":[{"id":"a.noun","level":"A1","topic":"sport","pos":"noun","rank":1}]}"#)
        fails(#"{"version":1,"concepts":[{"id":"a.noun","level":"A1","topic":"food","pos":"thing","rank":1}]}"#)
        fails(#"{"version":1,"concepts":[{"id":"a.noun","level":"A1","topic":"food","pos":"noun","rank":0}]}"#)
        fails(#"{"version":1,"concepts":[{"id":"Bad","level":"A1","topic":"food","pos":"noun","rank":1}]}"#)
        fails(#"{"version":2,"concepts":[]}"#, .unsupportedVersion(2))
        fails(#"{"version":1,"concepts":[{"id":"a.noun","level":"A1","topic":"food","pos":"noun","rank":1},{"id":"a.noun","level":"A1","topic":"food","pos":"noun","rank":2}]}"#,
              .duplicateID("a.noun"))
        fails(terms: terms(#"{"id":"a.noun","term":"x"}"#, language: "de"), .languageMismatch("de"))
        fails(terms: terms(#"{"id":"a.noun","term":"   "}"#))
        fails(terms: terms(#"{"id":"a.noun","term":"x","example":""}"#))
        fails(terms: terms(#"{"id":"a.noun","term":"\#(String(repeating: "x", count: 501))"}"#))
        fails(terms: terms(#"{"id":"a.noun","term":"x"},{"id":"a.noun","term":"y"}"#), .duplicateID("a.noun"))
    }

    func testUITestSampleCatalogDecodes() throws {
        let bundle = try UITestCatalogSample().load()
        XCTAssertEqual(bundle.concepts.count, 7)
        XCTAssertNotNil(CatalogLoader.join(bundle, term: "pl", translation: "ru"))
    }

    func testMissingConceptFileThrowsAndTheStoreBehavesAsWithoutCatalog() {
        struct Failing: CatalogSource { func load() throws -> CatalogBundle { throw CatalogError.missingFile("x") } }
        let spy = AppLogSpy()
        let store = CatalogStore(source: Failing(), logger: spy)
        XCTAssertFalse(store.hasCatalog(.polishRussian))
        XCTAssertEqual(spy.events, [.storageFailed])
        XCTAssertEqual(spy.entries[0].properties[.operation], .name("catalog_load"))
    }

    func testIDPatternRejectsATrailingNewline() {
        XCTAssertTrue(CatalogLoader.isValidID("water.noun"))
        XCTAssertFalse(CatalogLoader.isValidID("water.noun\n"), "the server CHECK would reject it")
        XCTAssertFalse(CatalogLoader.isValidID("water.noun\n\n"))
    }

    func testSetKeyAndFolderIDAreDeterministic() {
        XCTAssertEqual(CatalogSetKey(rawValue: "a1.food"), CatalogSetKey(level: .a1, topic: .food))
        XCTAssertNil(CatalogSetKey(rawValue: "a1.sport"))
        XCTAssertNil(CatalogSetKey(rawValue: "a1"))
        XCTAssertEqual(CatalogSetKey(level: .a1, topic: .home).rawValue, "a1.home")
        let workspace = WorkspaceID.legacy
        let first = CatalogFolderID.make(workspaceID: workspace, set: CatalogSetKey(level: .a1, topic: .food))
        XCTAssertEqual(first, CatalogFolderID.make(workspaceID: workspace, setRawValue: "a1.food"))
        XCTAssertNotEqual(first, CatalogFolderID.make(workspaceID: workspace, setRawValue: "a1.home"))
        XCTAssertNotEqual(first, CatalogFolderID.make(workspaceID: WorkspaceID.make(term: "de", translation: "ru"),
                                                       setRawValue: "a1.food"))
    }
}
