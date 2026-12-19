import XCTest
@testable import Remember

@MainActor
final class QuickActionTests: XCTestCase {
    func testShortcutTypeRoundTrips() {
        for action in QuickAction.allCases {
            XCTAssertEqual(QuickAction(shortcutType: action.shortcutType), action)
        }
    }

    func testUnknownShortcutTypesAreRejected() {
        XCTAssertNil(QuickAction(shortcutType: "scan-text"))
        XCTAssertNil(QuickAction(shortcutType: "Remember.quickAction.unknown"))
        XCTAssertNil(QuickAction(shortcutType: "other.app.quickAction.scan-text"))
    }

    func testShortcutItemUsesTheActionTypeAndLocalizedTitle() {
        let item = QuickAction.scanText.shortcutItem
        XCTAssertEqual(item.type, QuickAction.scanText.shortcutType)
        XCTAssertEqual(item.localizedTitle, String(localized: "Scan text"))
        XCTAssertFalse(item.localizedTitle.isEmpty)
        XCTAssertEqual(QuickAction.scanText.symbolName, "text.viewfinder")
    }

    func testScanRequestOpensTheScannerOnceFromAnyTab() {
        let store = QuickActionStore()
        XCTAssertTrue(store.handle(shortcutType: QuickAction.scanText.shortcutType))
        XCTAssertEqual(store.pending, .scanText)

        XCTAssertTrue(store.takeScanRequest(isPresenting: false))
        XCTAssertNil(store.pending)
        XCTAssertFalse(store.takeScanRequest(isPresenting: false))
    }

    func testScanRequestLogsScanOpenedOnlyWhenTheScannerOpens() {
        let previous = AppLog.shared
        let spy = AppLogSpy()
        AppLog.shared = spy
        defer { AppLog.shared = previous }
        let store = QuickActionStore()
        XCTAssertFalse(store.takeScanRequest(isPresenting: false))
        store.handle(shortcutType: QuickAction.scanText.shortcutType)
        XCTAssertFalse(store.takeScanRequest(isPresenting: true))
        XCTAssertTrue(spy.entries.isEmpty)
        store.handle(shortcutType: QuickAction.scanText.shortcutType)
        XCTAssertTrue(store.takeScanRequest(isPresenting: false))
        XCTAssertEqual(spy.entries.map(\.event), [.scanOpened])
        XCTAssertEqual(spy.entries[0].properties, [.entryPoint: .name("quick_action")])
    }

    func testScanRequestIsKeptUntilTaken() {
        let store = QuickActionStore()
        store.handle(shortcutType: QuickAction.scanText.shortcutType)
        store.handle(shortcutType: QuickAction.scanText.shortcutType)

        XCTAssertEqual(store.pending, .scanText, "kept until the root scan host takes it")
        XCTAssertTrue(store.takeScanRequest(isPresenting: false))
        XCTAssertNil(store.pending)
        XCTAssertFalse(store.takeScanRequest(isPresenting: false))
    }

    func testScanRequestIsDroppedWhileSomethingIsPresented() {
        let store = QuickActionStore()
        store.handle(shortcutType: QuickAction.scanText.shortcutType)

        XCTAssertFalse(store.takeScanRequest(isPresenting: true))
        XCTAssertNil(store.pending, "an open sheet is not interrupted and the action does not fire later")
    }

    func testStoreIgnoresUnknownShortcutTypes() {
        let store = QuickActionStore()
        XCTAssertFalse(store.handle(shortcutType: "Remember.quickAction.unknown"))
        XCTAssertNil(store.pending)
        XCTAssertFalse(store.takeScanRequest(isPresenting: false))
    }
}
