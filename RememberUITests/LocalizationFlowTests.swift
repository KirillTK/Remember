import XCTest

/// The app follows the system language: English, Russian, German (a locale added later, proves
/// runtime resolution of the new locales), an unsupported language (falls back to English) and a
/// preferred-language list (the first supported language wins).
final class LocalizationFlowTests: E2ETestCase {
    @MainActor
    private func exists(_ label: String) -> Bool {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", label)).firstMatch
            .waitForExistence(timeout: 10)
    }

    @MainActor
    private func openLanguagesSheet(menuTitle: String, manage: String, sheetTitle: String) {
        openTitleMenu(menuTitle)
        let item = app.buttons[manage]
        waitForHittable(item)
        item.tap()
        XCTAssertTrue(app.navigationBars[sheetTitle].waitForExistence(timeout: 10), "Missing \(sheetTitle)")
    }

    @MainActor
    func testEnglishLaunchShowsEnglishCopy() {
        launch(.multiWorkspace, language: .english)
        waitForToday()
        XCTAssertTrue(app.tabBars.buttons["Dictionary"].exists)
        XCTAssertTrue(app.tabBars.buttons["Today"].exists)
        XCTAssertTrue(exists("Flashcards"))
        waitForDictionary()
        openLanguagesSheet(menuTitle: "🇵🇱 Polish", manage: "Manage languages", sheetTitle: "Languages")
        XCTAssertTrue(exists("5 words · 1 folder"))
        XCTAssertTrue(exists("2 words · 1 folder"))
    }

    @MainActor
    func testGermanLaunchShowsGermanCopy() {
        launch(.multiWorkspace, language: .german)
        waitForDictionary()
        XCTAssertTrue(app.tabBars.buttons["Wörterbuch"].exists)
        XCTAssertTrue(app.tabBars.buttons["Heute"].exists)
        XCTAssertTrue(app.navigationBars.buttons["🇵🇱 Polnisch"].exists)
        openLanguagesSheet(menuTitle: "🇵🇱 Polnisch", manage: "Sprachen verwalten", sheetTitle: "Sprachen")
        XCTAssertTrue(exists("5 Wörter · 1 Ordner"))
        XCTAssertTrue(exists("2 Wörter · 1 Ordner"))
    }

    @MainActor
    func testUnsupportedSystemLanguageFallsBackToEnglish() {
        launch(.basicVocabulary, language: .japanese)
        waitForDictionary()
        XCTAssertTrue(app.tabBars.buttons["Dictionary"].exists)
        XCTAssertTrue(app.tabBars.buttons["Today"].exists)
        XCTAssertTrue(app.navigationBars.buttons["🇵🇱 Polish"].exists)
    }

    @MainActor
    /// Also covers Russian copy and its plural forms, so there is no separate Russian-launch test.
    func testFirstSupportedPreferredLanguageWins() {
        launch(.multiWorkspace, language: .japaneseThenRussian)
        waitForDictionary()
        XCTAssertTrue(app.tabBars.buttons["Словарь"].exists)
        XCTAssertTrue(app.tabBars.buttons["Сегодня"].exists)
        XCTAssertTrue(app.navigationBars.buttons["🇵🇱 Польский"].exists)
        openLanguagesSheet(menuTitle: "🇵🇱 Польский", manage: "Управлять языками", sheetTitle: "Языки")
        XCTAssertTrue(exists("5 слов · 1 папка"))
        XCTAssertTrue(exists("2 слова · 1 папка"))
    }
}
