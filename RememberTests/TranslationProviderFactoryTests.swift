import XCTest
@testable import Remember

/// Guards the beta provider order (Apple, MyMemory); Google must not reappear unnoticed.
final class TranslationProviderFactoryTests: XCTestCase {
    func testOrderAndProviders() {
        XCTAssertEqual(TranslationProviderFactory.translateOrder, [.apple, .myMemory])
        XCTAssertTrue(TranslationProviderFactory.make(.myMemory) is MyMemoryTranslator)
        XCTAssertTrue(TranslationProviderFactory.make(.apple) is AppleTranslationProvider)
        XCTAssertEqual(TranslationProviderFactory.translationChain().count, 2)
    }
}
