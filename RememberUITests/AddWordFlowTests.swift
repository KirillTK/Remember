import XCTest

/// Add-word flows on fixture data: scanner quick-add and manual entry.
final class AddWordFlowTests: E2ETestCase {
    @MainActor
    func testAddRussianWordViaScanQuickAdd() throws {
        launch(.empty, prefill: "привет мир")

        waitForLabel(element("scanTranslationText"), equals: "cześć świecie")

        let chip = element("scanWordChip-привет-0")
        waitForEnabled(chip)
        XCTAssertTrue(chip.label.contains("cześć"), "Chip label '\(chip.label)' lacks the translation")
        chip.tap()

        dismissAchievementBannerIfPresent()
        let done = element("scanDoneButton")
        waitForHittable(done)
        done.tap()

        waitForDictionary()
        XCTAssertTrue(app.staticTexts["привет"].waitForExistence(timeout: 10), "Word missing in list")
        XCTAssertTrue(app.staticTexts["cześć"].waitForExistence(timeout: 10), "Translation missing in list")
    }

    @MainActor
    /// Also picks an alternative translation chip before saving (one launch for both checks).
    func testAddPolishWordManuallyWithAlternativeTranslation() throws {
        launch(.empty)
        waitForDictionary()

        let add = element("addWordButton")
        waitForHittable(add)
        add.tap()

        let source = element("sourceField")
        XCTAssertTrue(source.waitForExistence(timeout: E2ETestCase.defaultTimeout), "sourceField did not appear")
        XCTAssertFalse(element("inputSideControl").exists, "pl ← ru detects the side by script")
        source.tap()
        source.typeText("dom")
        waitForValue(element("translationField"), equals: "дом")

        let option = element("translationOption-жилище")
        waitForHittable(option)
        option.tap()
        waitForValue(element("translationField"), equals: "жилище")

        let save = element("saveWordButton")
        waitForEnabled(save)
        save.tap()
        dismissAchievementBannerIfPresent()

        XCTAssertTrue(app.staticTexts["dom"].waitForExistence(timeout: 10), "Word missing in list")
        XCTAssertTrue(app.staticTexts["жилище"].waitForExistence(timeout: 10), "Chosen translation missing in list")
    }

    @MainActor
    func testAddWordInputsAreLimitedTo55Characters() throws {
        launch(.empty)
        waitForDictionary()
        let add = element("addWordButton")
        waitForHittable(add)
        add.tap()

        let source = element("sourceField")
        XCTAssertTrue(source.waitForExistence(timeout: E2ETestCase.defaultTimeout), "sourceField did not appear")
        source.tap()
        source.typeText("dom")
        let translation = element("translationField")
        waitForValue(translation, equals: "дом") // the machine result must land before typing into the field
        translation.tap()
        // exact clamping is unit-tested; synthetic fast typing drops keystrokes on re-render, so E2E checks the cap only
        translation.typeText(String(repeating: "b", count: 60))
        waitFor(translation, "value.length <= 55", "translation exceeds 55: \((translation.value as? String)?.count ?? -1)")

        source.tap()
        source.typeText(String(repeating: "x", count: 60))
        waitFor(source, "value.length <= 55", "source exceeds 55: \((source.value as? String)?.count ?? -1)")
    }
}
