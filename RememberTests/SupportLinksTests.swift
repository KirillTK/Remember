import XCTest
@testable import Remember

final class SupportLinksTests: XCTestCase {
    func testPrivacyPolicyFollowsUILanguage() {
        XCTAssertEqual(SupportLinks.privacyPolicy(preferredLocalization: "ru").absoluteString,
                       "https://kirilltk.github.io/Remember/ru/privacy.html")
        for language in ["en", "de", "pl", "uk", "es", nil] {
            XCTAssertEqual(SupportLinks.privacyPolicy(preferredLocalization: language).absoluteString,
                           "https://kirilltk.github.io/Remember/privacy.html", language ?? "nil")
        }
    }
}
