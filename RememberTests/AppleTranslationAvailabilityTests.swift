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

    func testPackStateMapping() {
        XCTAssertEqual(AppleTranslationAvailability.packState(.installed), .downloaded)
        XCTAssertEqual(AppleTranslationAvailability.packState(.supported), .notDownloaded)
        XCTAssertEqual(AppleTranslationAvailability.packState(.unsupported), .hidden)
    }

    func testPackUIState() {
        XCTAssertEqual(AppleTranslationAvailability.ui(.notDownloaded, requested: false), .offer)
        XCTAssertEqual(AppleTranslationAvailability.ui(.notDownloaded, requested: true), .downloading)
        XCTAssertEqual(AppleTranslationAvailability.ui(.downloaded, requested: true), .downloaded)
        XCTAssertEqual(AppleTranslationAvailability.ui(.downloaded, requested: false), .downloaded)
        XCTAssertEqual(AppleTranslationAvailability.ui(.hidden, requested: true), .offer)
    }

    @MainActor
    func testRequestedDownloadsAreKeyedByPair() {
        let downloads = OfflinePackDownloads()
        downloads.markRequested(from: .polish, to: .russian)
        XCTAssertTrue(downloads.isRequested(from: .polish, to: .russian))
        XCTAssertFalse(downloads.isRequested(from: .russian, to: .polish))
    }

    func testLanguageWithoutAppleIdentifierHidesPack() async throws {
        let language = try XCTUnwrap(Language.all.first(where: { $0.appleIdentifier == nil }))
        let state = await AppleTranslationAvailability.packState(from: language, to: .russian)
        XCTAssertEqual(state, .hidden)
    }

    func testLanguageWithoutAppleIdentifierIsNeverSilent() async throws {
        let language = try XCTUnwrap(Language.all.first(where: { $0.appleIdentifier == nil }))
        let silent = await AppleTranslationAvailability.canTranslateSilently(from: language, to: .russian)
        XCTAssertFalse(silent)
    }
}
