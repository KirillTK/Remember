import XCTest
@testable import Remember

/// Review finding: `translation.failed` is logged only when every web provider failed and the
/// request was not cancelled; the text itself never reaches the log.
@MainActor
final class TranslatorLoggingTests: XCTestCase {
    private var spy: AppLogSpy!
    private var previous: (any AppLogging)!

    override func setUp() {
        super.setUp()
        previous = AppLog.shared
        spy = AppLogSpy()
        AppLog.shared = spy
    }

    override func tearDown() {
        AppLog.shared = previous
        super.tearDown()
    }

    private struct ProviderDown: Error {}

    private final class Calls: @unchecked Sendable { var order: [Int] = [] }

    private struct FakeProvider: TranslationService {
        let id: Int
        let calls: Calls
        let result: @Sendable () throws -> String
        func translate(_ text: String, from source: Language, to target: Language) async throws -> String {
            calls.order.append(id)
            return try result()
        }
    }

    private func run(_ calls: Calls, from: Language = .russian, to: Language = .polish,
                     _ results: [@Sendable () throws -> String]) async throws -> String {
        let chain: [any TranslationService] = results.enumerated().map { FakeProvider(id: $0.offset, calls: calls, result: $0.element) }
        return try await Translator.translate("x", from: from, to: to, chain: chain)
    }

    func testFirstSuccessSkipsRestAndLogsNothing() async throws {
        let calls = Calls()
        let result = try await run(calls, [{ "kot" }, { "unused" }])
        XCTAssertEqual(result, "kot")
        XCTAssertEqual(calls.order, [0])
        XCTAssertTrue(spy.entries.isEmpty)
    }

    func testFallsBackToNextProviderWithoutLogging() async throws {
        let calls = Calls()
        let result = try await run(calls, [{ throw ProviderDown() }, { "kot" }])
        XCTAssertEqual(result, "kot")
        XCTAssertEqual(calls.order, [0, 1])
        XCTAssertTrue(spy.entries.isEmpty)
    }

    func testAllFailingLogsLanguagesAndCodeOnceAndRethrowsLast() async {
        let calls = Calls()
        do {
            _ = try await run(calls, [{ throw ProviderDown() }, { throw UserTextError(text: "кот") }])
            XCTFail("expected an error")
        } catch { XCTAssertTrue(error is UserTextError) }
        XCTAssertEqual(spy.events, [.translationFailed])
        XCTAssertEqual(spy.entries[0].properties[.language], .name("ru"))
        XCTAssertEqual(spy.entries[0].properties[.targetLanguage], .name("pl"))
        XCTAssertNil(spy.entries[0].properties[.operation])
        XCTAssertFalse(spy.loggedNames.contains { $0.contains("кот") })
    }

    func testLogsLanguageCodesOfAnyPair() async {
        _ = try? await run(Calls(), from: .german, to: .ukrainian, [{ throw ProviderDown() }])
        XCTAssertEqual(spy.entries[0].properties[.language], .name("de"))
        XCTAssertEqual(spy.entries[0].properties[.targetLanguage], .name("uk"))
    }

    func testCancellationPropagatesWithoutFallbackOrLog() async {
        let calls = Calls()
        do {
            _ = try await run(calls, [{ throw CancellationError() }, { "unused" }])
            XCTFail("expected cancellation")
        } catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertEqual(calls.order, [0])
        XCTAssertTrue(spy.entries.isEmpty)
    }
}
