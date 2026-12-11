import XCTest
import Translation
@testable import Remember

/// Bug fix: a missing language pack made the Translation framework present its download sheet,
/// which crashed the app (`_setSheetConfiguration:` unrecognized selector) while Add Word was up.
/// Only installed packs may reach the Apple session; everything else goes to the web providers.
final class AppleTranslationAvailabilityTests: XCTestCase {
    func testOnlyInstalledPacksTranslateSilently() throws {
        XCTAssertTrue(AppleTranslationAvailability.canTranslateSilently(.installed))
        XCTAssertFalse(AppleTranslationAvailability.canTranslateSilently(.supported))
        XCTAssertFalse(AppleTranslationAvailability.canTranslateSilently(.unsupported))
    }

    func testLanguageWithoutAppleIdentifierIsNeverSilent() async throws {
        let language = try XCTUnwrap(Language.all.first(where: { $0.appleIdentifier == nil }))
        let silent = await AppleTranslationAvailability.canTranslateSilently(from: language, to: .russian)
        XCTAssertFalse(silent)
    }
}
