import XCTest
@testable import Remember

@MainActor
final class AddWordDraftTests: XCTestCase {
    private final class TranslatorStub {
        var texts: [String] = []
        var pairs: [TranslationPair] = []
        var requests: [CheckedContinuation<String, Error>] = []
        func translate(_ text: String, pair: TranslationPair) async throws -> String {
            texts.append(text)
            pairs.append(pair)
            return try await withCheckedThrowingContinuation { requests.append($0) }
        }
    }

    private final class AlternativesStub {
        var calls: [(text: String, pair: TranslationPair)] = []
        var requests: [CheckedContinuation<[[TranslationAlternative]], Never>] = []
        func fetch(_ text: String, pair: TranslationPair) async -> [[TranslationAlternative]] {
            calls.append((text, pair))
            return await withCheckedContinuation { requests.append($0) }
        }
    }

    private func makeDraft(
        pair: LanguagePair = .polishRussian, inputSide: WordSide? = nil,
        translate: @escaping (String, TranslationPair) async throws -> String,
        alternatives: @escaping (String, TranslationPair) async -> [[TranslationAlternative]] = { _, _ in [] }
    ) -> AddWordDraft {
        AddWordDraft(pair: pair, inputSide: inputSide, debounce: .zero, translate: translate,
                     alternatives: alternatives)
    }

    private func settle() async {
        for _ in 0..<30 { await Task.yield() }
    }

    private func waitForAlternatives(_ count: Int, in stub: AlternativesStub) async {
        for _ in 0..<1000 {
            if stub.requests.count >= count { return }
            await Task.yield()
        }
        XCTFail("Alternatives did not start")
    }

    private func alt(_ text: String) -> TranslationAlternative {
        TranslationAlternative(text: text)
    }

    private func waitForRequests(_ count: Int, in stub: TranslatorStub) async {
        for _ in 0..<1000 {
            if stub.requests.count >= count { return }
            await Task.yield()
        }
        XCTFail("Translation did not start")
    }

    func testOnlyTheFirstSuccessfulTranslationIsLogged() async {
        let previous = AppLog.shared
        let spy = AppLogSpy()
        AppLog.shared = spy
        defer { AppLog.shared = previous }
        let stub = TranslatorStub()
        let draft = makeDraft(translate: stub.translate)
        draft.setSource("kot")
        await waitForRequests(1, in: stub)
        stub.requests[0].resume(throwing: NSError(domain: "x", code: 1))
        await settle()
        XCTAssertTrue(spy.entries.isEmpty, "a failed translation logs nothing")
        draft.setSource("pies")
        await waitForRequests(2, in: stub)
        stub.requests[1].resume(returning: "собака")
        await settle()
        draft.setSource("dom")
        await waitForRequests(3, in: stub)
        stub.requests[2].resume(returning: "дом")
        await settle()
        XCTAssertEqual(spy.entries.map(\.event), [.translationCompleted])
        XCTAssertEqual(spy.entries[0].properties, [.screen: .name("add_word"), .language: .name("pl"),
                                                   .targetLanguage: .name("ru")])
    }

    func testLogPropertiesCarryTheEntryPoint() {
        let draft = AddWordDraft(pair: .polishRussian, entryPoint: .scanResult)
        XCTAssertEqual(draft.entryPoint, .scanResult)
        XCTAssertEqual(draft.logProperties[.entryPoint], .name("scan_result"))
    }

    func testLogPropertiesTellWhereTheTranslationCameFrom() async {
        let stub = TranslatorStub()
        let alts = AlternativesStub()
        let draft = makeDraft(translate: stub.translate, alternatives: alts.fetch)
        draft.setSource("kot")
        await waitForRequests(1, in: stub)
        await waitForAlternatives(1, in: alts)
        stub.requests[0].resume(returning: "кот")
        alts.requests[0].resume(returning: [[alt("кошка")]])
        await settle()
        XCTAssertEqual(draft.logProperties, [.translation: .name("auto"), .dictated: .bool(false),
                                             .entryPoint: .name("today")])
        draft.select(alt("кошка"))
        XCTAssertEqual(draft.logProperties[.translation], .name("alternative"))
        draft.setTranslation("my own")
        XCTAssertEqual(draft.logProperties[.translation], .name("manual"))
        draft.commitDictation("dog")
        XCTAssertEqual(draft.logProperties[.dictated], .bool(true))
    }

    func testIdenticalDictationRestartsPendingTranslationOnlyOnceAndRejectsStaleError() async {
        let stub = TranslatorStub()
        let draft = makeDraft(translate: stub.translate)
        draft.setSource("kot")
        await waitForRequests(1, in: stub)
        draft.beginDictation()
        XCTAssertFalse(draft.isTranslating)
        draft.commitDictation("kot")
        draft.endDictation()
        await waitForRequests(2, in: stub)
        stub.requests[1].resume(returning: "кот")
        for _ in 0..<20 { await Task.yield() }
        stub.requests[0].resume(throwing: NSError(domain: "old request", code: 1))
        for _ in 0..<20 { await Task.yield() }
        XCTAssertEqual(stub.texts, ["kot", "kot"])
        XCTAssertEqual(draft.translatedText, "кот")
        XCTAssertNil(draft.translationError)
        XCTAssertFalse(draft.isTranslating)
    }

    func testChangedDictationSchedulesOnceAndRejectsStaleSuccess() async {
        let stub = TranslatorStub()
        let draft = makeDraft(translate: stub.translate)
        draft.setSource("kot")
        await waitForRequests(1, in: stub)
        draft.beginDictation()
        draft.commitDictation("pies")
        draft.endDictation()
        await waitForRequests(2, in: stub)
        stub.requests[0].resume(returning: "кот")
        stub.requests[1].resume(returning: "собака")
        for _ in 0..<20 { await Task.yield() }
        XCTAssertEqual(stub.texts, ["kot", "pies"])
        XCTAssertEqual(draft.translatedText, "собака")
    }

    func testCancellationOrFailureResumesMissingTranslation() async {
        let stub = TranslatorStub()
        let draft = makeDraft(translate: stub.translate)
        draft.setSource("kot")
        await waitForRequests(1, in: stub)
        draft.beginDictation()
        draft.endDictation()
        await waitForRequests(2, in: stub)
        stub.requests[0].resume(returning: "старый")
        stub.requests[1].resume(returning: "кот")
        for _ in 0..<20 { await Task.yield() }
        XCTAssertEqual(draft.sourceText, "kot")
        XCTAssertEqual(draft.translatedText, "кот")
    }

    func testCancellationPreservesCompletedEditableTranslation() async {
        let stub = TranslatorStub()
        let draft = makeDraft(translate: stub.translate)
        draft.setSource("kot")
        await waitForRequests(1, in: stub)
        stub.requests[0].resume(returning: "кот")
        for _ in 0..<20 { await Task.yield() }
        draft.translatedText = "мой перевод"
        draft.beginDictation()
        draft.endDictation()
        for _ in 0..<20 { await Task.yield() }
        XCTAssertEqual(stub.texts, ["kot"])
        XCTAssertEqual(draft.translatedText, "мой перевод")
    }

    func testCancellationPreservesManualTranslationWhileRequestWasPending() async {
        let stub = TranslatorStub()
        let draft = makeDraft(translate: stub.translate)
        draft.setSource("kot")
        await waitForRequests(1, in: stub)
        draft.translatedText = "мой перевод"
        draft.beginDictation()
        draft.endDictation()
        stub.requests[0].resume(returning: "кот")
        for _ in 0..<20 { await Task.yield() }
        XCTAssertEqual(stub.texts, ["kot"])
        XCTAssertEqual(draft.translatedText, "мой перевод")
    }

    func testReappearanceResumesCancelledTranslationAndRejectsStaleResponse() async {
        let stub = TranslatorStub()
        let draft = makeDraft(translate: stub.translate)
        draft.setSource("kot")
        await waitForRequests(1, in: stub)
        draft.cancelTranslation()
        draft.resumeTranslationIfNeeded()
        draft.resumeTranslationIfNeeded()
        await waitForRequests(2, in: stub)
        stub.requests[1].resume(returning: "кот")
        for _ in 0..<20 { await Task.yield() }
        stub.requests[0].resume(returning: "старый перевод")
        for _ in 0..<20 { await Task.yield() }
        XCTAssertEqual(stub.texts, ["kot", "kot"])
        XCTAssertEqual(draft.translatedText, "кот")
    }

    func testDismissalCancellationRejectsLateFailure() async {
        let stub = TranslatorStub()
        let draft = makeDraft(translate: stub.translate)
        draft.setSource("kot")
        await waitForRequests(1, in: stub)
        draft.cancelTranslation()
        stub.requests[0].resume(throwing: NSError(domain: "dismissed", code: 1))
        for _ in 0..<20 { await Task.yield() }
        XCTAssertNil(draft.translationError)
        XCTAssertFalse(draft.isTranslating)
        XCTAssertTrue(draft.translatedText.isEmpty)
    }

    // MARK: Alternatives

    func testAlternativesDoNotDelayPrimaryAndAppearAfterward() async {
        let stub = TranslatorStub()
        let alts = AlternativesStub()
        let draft = makeDraft(translate: stub.translate, alternatives: alts.fetch)
        draft.setSource("zamek")
        await waitForRequests(1, in: stub)
        await waitForAlternatives(1, in: alts)
        XCTAssertEqual(alts.calls[0].pair, TranslationPair(source: .polish, target: .russian))
        stub.requests[0].resume(returning: "замок")
        await settle()
        XCTAssertEqual(draft.translatedText, "замок")
        XCTAssertTrue(draft.translationOptions.isEmpty)
        alts.requests[0].resume(returning: [[alt("замок"), alt("застёжка"), alt("zamek")]])
        await settle()
        XCTAssertEqual(draft.translationOptions, [alt("замок"), alt("застёжка")])
    }

    func testSelectingAlternativeUpdatesTranslationWithoutRetranslating() async {
        let stub = TranslatorStub()
        let alts = AlternativesStub()
        let draft = makeDraft(translate: stub.translate, alternatives: alts.fetch)
        draft.setSource("zamek")
        await waitForRequests(1, in: stub)
        await waitForAlternatives(1, in: alts)
        stub.requests[0].resume(returning: "замок")
        alts.requests[0].resume(returning: [[alt("застёжка")]])
        await settle()
        let options = draft.translationOptions
        draft.select(options[1])
        await settle()
        XCTAssertEqual(draft.translatedText, "застёжка")
        XCTAssertFalse(draft.isSelected(options[0]))
        XCTAssertTrue(draft.isSelected(options[1]))
        XCTAssertEqual(stub.texts.count, 1)
        draft.select(options[0])
        XCTAssertEqual(draft.translatedText, "замок")
    }

    func testStaleAlternativesAreIgnoredAfterSourceChange() async {
        let stub = TranslatorStub()
        let alts = AlternativesStub()
        let draft = makeDraft(translate: stub.translate, alternatives: alts.fetch)
        draft.setSource("kot")
        await waitForAlternatives(1, in: alts)
        draft.setSource("pies")
        await waitForAlternatives(2, in: alts)
        await waitForRequests(2, in: stub)
        stub.requests[1].resume(returning: "собака")
        alts.requests[1].resume(returning: [[alt("пёс")]])
        await settle()
        alts.requests[0].resume(returning: [[alt("кошка")]])
        stub.requests[0].resume(returning: "кот")
        await settle()
        XCTAssertEqual(draft.translatedText, "собака")
        XCTAssertEqual(draft.translationOptions, [alt("собака"), alt("пёс")])
    }

    func testPrimaryFailureStillShowsAlternatives() async {
        let stub = TranslatorStub()
        let alts = AlternativesStub()
        let draft = makeDraft(translate: stub.translate, alternatives: alts.fetch)
        draft.setSource("kot")
        await waitForRequests(1, in: stub)
        await waitForAlternatives(1, in: alts)
        stub.requests[0].resume(throwing: NSError(domain: "fail", code: 1))
        alts.requests[0].resume(returning: [[alt("кот"), alt("кошка")]])
        await settle()
        XCTAssertNotNil(draft.translationError)
        XCTAssertTrue(draft.translatedText.isEmpty)
        XCTAssertEqual(draft.translationOptions, [alt("кот"), alt("кошка")])
        draft.select(draft.translationOptions[0])
        XCTAssertEqual(draft.translatedText, "кот")
    }

    func testLongInputSkipsAlternativesFetch() async {
        let stub = TranslatorStub()
        let alts = AlternativesStub()
        let draft = makeDraft(translate: stub.translate, alternatives: alts.fetch)
        draft.setSource("jeden dwa trzy cztery pięć")
        await waitForRequests(1, in: stub)
        stub.requests[0].resume(returning: "один два три четыре пять")
        await settle()
        XCTAssertTrue(alts.calls.isEmpty)
        XCTAssertTrue(draft.translationOptions.isEmpty)
    }

    func testDismissClearsAlternativesAndRejectsLateResponse() async {
        let stub = TranslatorStub()
        let alts = AlternativesStub()
        let draft = makeDraft(translate: stub.translate, alternatives: alts.fetch)
        draft.setSource("kot")
        await waitForRequests(1, in: stub)
        await waitForAlternatives(1, in: alts)
        stub.requests[0].resume(returning: "кот")
        alts.requests[0].resume(returning: [[alt("кошка")]])
        await settle()
        XCTAssertFalse(draft.translationOptions.isEmpty)
        draft.cancelTranslation()
        XCTAssertTrue(draft.translationOptions.isEmpty)

        draft.setSource("pies")
        await waitForRequests(2, in: stub)
        await waitForAlternatives(2, in: alts)
        draft.cancelTranslation()
        alts.requests[1].resume(returning: [[alt("пёс")]])
        stub.requests[1].resume(returning: "собака")
        await settle()
        XCTAssertTrue(draft.translationOptions.isEmpty)
    }

    func testDictationClearsVisibleAlternativesOnlyWhenTextChanges() async {
        let stub = TranslatorStub()
        let alts = AlternativesStub()
        let draft = makeDraft(translate: stub.translate, alternatives: alts.fetch)
        draft.setSource("kot")
        await waitForRequests(1, in: stub)
        await waitForAlternatives(1, in: alts)
        stub.requests[0].resume(returning: "кот")
        alts.requests[0].resume(returning: [[alt("кошка")]])
        await settle()
        let options = draft.translationOptions
        draft.beginDictation()
        XCTAssertEqual(draft.translationOptions, options)
        draft.endDictation()
        await settle()
        XCTAssertEqual(draft.translationOptions, options)
        XCTAssertEqual(stub.texts.count, 1)

        draft.beginDictation()
        draft.commitDictation("pies")
        XCTAssertTrue(draft.translationOptions.isEmpty)
        await waitForAlternatives(2, in: alts)
        XCTAssertEqual(alts.calls[1].text, "pies")
    }

    func testFailedPrimaryWithVisibleChipsSurvivesCancelledDictation() async {
        let stub = TranslatorStub()
        let alts = AlternativesStub()
        let draft = makeDraft(translate: stub.translate, alternatives: alts.fetch)
        draft.setSource("kot")
        await waitForRequests(1, in: stub)
        await waitForAlternatives(1, in: alts)
        stub.requests[0].resume(throwing: NSError(domain: "fail", code: 1))
        alts.requests[0].resume(returning: [[alt("кот")]])
        await settle()
        let options = draft.translationOptions
        XCTAssertFalse(options.isEmpty)
        draft.beginDictation()
        draft.endDictation()
        await settle()
        XCTAssertEqual(stub.texts.count, 1)
        XCTAssertEqual(alts.calls.count, 1)
        XCTAssertEqual(draft.translationOptions, options)
        XCTAssertNotNil(draft.translationError)
    }

    func testPendingAlternativesSurviveCancelledDictation() async {
        let stub = TranslatorStub()
        let alts = AlternativesStub()
        let draft = makeDraft(translate: stub.translate, alternatives: alts.fetch)
        draft.setSource("kot")
        await waitForRequests(1, in: stub)
        await waitForAlternatives(1, in: alts)
        stub.requests[0].resume(returning: "кот")
        await settle()
        draft.beginDictation()
        draft.endDictation()
        alts.requests[0].resume(returning: [[alt("кошка")]])
        await settle()
        XCTAssertEqual(draft.translationOptions, [alt("кот"), alt("кошка")])
        XCTAssertEqual(stub.texts.count, 1)
    }

    func testResumeDuringPendingAlternativesDoesNotRestart() async {
        let stub = TranslatorStub()
        let alts = AlternativesStub()
        let draft = makeDraft(translate: stub.translate, alternatives: alts.fetch)
        draft.setSource("kot")
        await waitForRequests(1, in: stub)
        await waitForAlternatives(1, in: alts)
        stub.requests[0].resume(throwing: NSError(domain: "fail", code: 1))
        await settle()
        draft.resumeTranslationIfNeeded()
        draft.resumeTranslationIfNeeded()
        await settle()
        XCTAssertEqual(stub.texts.count, 1)
        alts.requests[0].resume(returning: [[alt("кот")]])
        await settle()
        XCTAssertEqual(draft.translationOptions, [alt("кот")])
    }

    func testDifferentScriptPairDetectsTheSideAndTranslatesToTheOther() async {
        let stub = TranslatorStub()
        let draft = makeDraft(translate: stub.translate)
        draft.setSource("kot")
        XCTAssertEqual(draft.resolvedSide, .term)
        await waitForRequests(1, in: stub)
        XCTAssertEqual(stub.pairs.last, TranslationPair(source: .polish, target: .russian))
        stub.requests[0].resume(returning: "кот")
        await settle()

        draft.setSource("кот")
        XCTAssertEqual(draft.resolvedSide, .translation)
        await waitForRequests(2, in: stub)
        XCTAssertEqual(stub.pairs.last, TranslationPair(source: .russian, target: .polish))
        stub.requests[1].resume(returning: "kot")
        await settle()
    }

    func testExplicitInputSideWinsOverDetection() async {
        let stub = TranslatorStub()
        let draft = makeDraft(pair: LanguagePair(term: .english, translation: .polish), inputSide: .translation,
                              translate: stub.translate)
        draft.setSource("dom")
        XCTAssertEqual(draft.resolvedSide, .translation)
        await waitForRequests(1, in: stub)
        XCTAssertEqual(stub.pairs[0], TranslationPair(source: .polish, target: .english))
        stub.requests[0].resume(returning: "house")
        await settle()
        XCTAssertEqual(draft.translatedText, "house")
    }

    func testSameScriptPairWithoutInputSideDefaultsToTerm() {
        let draft = makeDraft(pair: LanguagePair(term: .english, translation: .polish),
                              translate: { _, _ in "" })
        draft.setSource("dom")
        XCTAssertEqual(draft.resolvedSide, .term)
    }

    func testSetInputSideReTranslatesTheSameText() async {
        let stub = TranslatorStub()
        let draft = makeDraft(pair: LanguagePair(term: .english, translation: .polish), inputSide: .term,
                              translate: stub.translate)
        draft.setSource("dom")
        await waitForRequests(1, in: stub)
        XCTAssertEqual(stub.pairs[0], TranslationPair(source: .english, target: .polish))
        stub.requests[0].resume(returning: "x")
        await settle()

        draft.setInputSide(.translation)
        XCTAssertEqual(draft.resolvedSide, .translation)
        XCTAssertEqual(draft.translatedText, "")
        await waitForRequests(2, in: stub)
        XCTAssertEqual(stub.texts, ["dom", "dom"])
        XCTAssertEqual(stub.pairs[1], TranslationPair(source: .polish, target: .english))
        stub.requests[1].resume(returning: "house")
        await settle()
        XCTAssertEqual(draft.translatedText, "house")
    }

    func testSourceAndTranslationInputAreClampedTo55Characters() async {
        let stub = TranslatorStub()
        let draft = makeDraft(translate: stub.translate)
        let long = String(repeating: "a", count: 60)
        draft.setSource(long)
        await settle() // the field resync holds the raw text for one turn
        XCTAssertEqual(draft.sourceText, String(long.prefix(55)))
        draft.commitDictation(long)
        await settle()
        XCTAssertEqual(draft.sourceText.count, 55)
        draft.setTranslation(long)
        await settle()
        XCTAssertEqual(draft.translatedText, String(long.prefix(55)))
        draft.setTranslation("short")
        XCTAssertEqual(draft.translatedText, "short")
    }

    func testTypingPastLimitKeepsTranslationAndDoesNotRefetch() async {
        let stub = TranslatorStub()
        let draft = makeDraft(translate: stub.translate)
        let full = String(repeating: "a", count: 55)
        draft.setSource(full)
        await waitForRequests(1, in: stub)
        stub.requests[0].resume(returning: "tr")
        await settle()
        draft.setSource(full + "b")
        await settle()
        XCTAssertEqual(draft.translatedText, "tr")
        XCTAssertEqual(stub.texts.count, 1)
    }

    func testMultiScalarCharactersCountAsOne() async {
        let draft = makeDraft(translate: { _, _ in "" })
        draft.setSource(String(repeating: "👨‍👩‍👧", count: 60))
        await settle()
        XCTAssertEqual(draft.sourceText.count, 55)
    }
}
