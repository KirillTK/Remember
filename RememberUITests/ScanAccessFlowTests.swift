import XCTest

/// Ways into the scanner: Today's camera card, the icon-only buttons on both tabs and the Home Screen quick action.
/// The camera itself is not available in the simulator; these only check that the scanner opens.
final class ScanAccessFlowTests: E2ETestCase {
    @MainActor
    func testScanButtonsOpenScannerOnBothTabs() throws {
        launch(.basicVocabulary)
        waitForToday()

        let card = element("todayCameraCard")
        waitForHittable(card)
        card.tap()
        let closeFromCard = element("closeScannerButton")
        XCTAssertTrue(closeFromCard.waitForExistence(timeout: Self.defaultTimeout),
                      "Scanner did not open from the camera card")
        closeFromCard.tap()

        let todayScan = element("todayScanButton")
        waitForHittable(todayScan)
        XCTAssertEqual(todayScan.label, "Сканировать текст")
        todayScan.tap()
        let close = element("closeScannerButton")
        XCTAssertTrue(close.waitForExistence(timeout: Self.defaultTimeout),
                      "Scanner did not open from the Today scan button")
        close.tap()

        waitForDictionary()
        let scan = element("scanButton")
        waitForHittable(scan)
        XCTAssertEqual(scan.label, "Сканировать текст")
        scan.tap()
        XCTAssertTrue(element("closeScannerButton").waitForExistence(timeout: Self.defaultTimeout),
                      "Scanner did not open from the Dictionary scan button")
    }

    @MainActor
    func testScanQuickActionOpensScannerOnLaunch() throws {
        launch(.basicVocabulary, quickAction: "scan-text")

        XCTAssertTrue(element("closeScannerButton").waitForExistence(timeout: Self.defaultTimeout),
                      "Scanner did not open from the Home Screen quick action")
    }
}
