import XCTest

/// Dictionary row topic menu on the `foldersOrdered` fixture: the search field is present, the icon menu
/// changes the topic and the folder membership, and the folder filter then shows the word.
final class DictionaryRowMenuFlowTests: E2ETestCase {
    @MainActor
    func testRowMenuChangesTopicAndFolder() throws {
        launch(.foldersOrdered)
        waitForDictionary()
        XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: E2ETestCase.defaultTimeout),
                      "Search field is missing")

        // "chleb" has no user folder in the fixture.
        let menu = element("wordTopicMenu-chleb")
        waitForHittable(menu)
        menu.tap()
        let health = app.buttons["Здоровье"]
        waitForHittable(health)
        health.tap()
        waitForLabel(menu, equals: "chleb: тема Здоровье")

        waitForHittable(menu)
        menu.tap()
        let lesson = app.buttons["Урок 1"]
        // Menu items report an invalid activation point while the menu animates in.
        XCTAssertTrue(lesson.waitForExistence(timeout: E2ETestCase.defaultTimeout), "Folder item missing")
        lesson.tap()
        waitForLabel(menu, equals: "chleb: тема Здоровье, в папках")

        selectFolder("Урок 1")
        XCTAssertTrue(app.staticTexts["chleb"].waitForExistence(timeout: E2ETestCase.defaultTimeout),
                      "Word added to the folder is not listed")
    }
}
