import XCTest

/// Folder ordering, filtering and creation on the `foldersOrdered` fixture, in one launch.
final class FoldersFlowTests: E2ETestCase {
    @MainActor
    func testFolderOrderFilteringAndCreation() throws {
        launch(.foldersOrdered)
        waitForDictionary()

        let picker = element("folderPickerButton")
        waitForHittable(picker)
        picker.tap()

        let lesson1 = element("folderOption-Урок 1")
        let lesson2 = element("folderOption-Урок 2")
        let lesson3 = element("folderOption-Урок 3")
        for option in [lesson1, lesson2, lesson3] {
            XCTAssertTrue(option.waitForExistence(timeout: 10), "Folder option missing: \(option)")
        }
        XCTAssertLessThan(lesson1.frame.minY, lesson2.frame.minY)
        XCTAssertLessThan(lesson2.frame.minY, lesson3.frame.minY)

        lesson1.tap()

        XCTAssertTrue(app.staticTexts["kot"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["dom"].exists)
        XCTAssertFalse(app.staticTexts["woda"].exists, "Word outside the folder is visible")
        waitForLabel(element("folderPickerButton"), equals: "Папка: Урок 1")

        // Creating a folder in the same launch: it becomes the selected folder.
        waitForHittable(picker)
        picker.tap()
        let create = element("createFolderButton")
        waitForHittable(create)
        create.tap()

        let name = element("folderNameField")
        XCTAssertTrue(name.waitForExistence(timeout: 10))
        name.tap()
        name.typeText("Lekcja")
        waitForValue(name, equals: "Lekcja")
        element("confirmCreateFolderButton").tap()

        waitForLabel(element("folderPickerButton"), equals: "Папка: Lekcja")
        XCTAssertTrue(app.buttons["Показать все слова"].waitForExistence(timeout: 10),
                      "Empty-folder state is missing")
    }

    /// One folder selection is shared by Practice and Dictionary, in both directions.
    @MainActor
    func testFolderSelectionIsSharedBetweenPracticeAndDictionary() throws {
        launch(.foldersOrdered)
        waitForToday()

        let picker = element("folderPickerButton")
        waitForHittable(picker)
        picker.tap()
        let lesson1 = element("folderOption-Урок 1")
        XCTAssertTrue(lesson1.waitForExistence(timeout: Self.defaultTimeout), "Folder option missing: \(lesson1)")
        lesson1.tap()
        waitForLabel(picker, equals: "Папка: Урок 1")

        waitForDictionary()
        waitForLabel(element("folderPickerButton"), equals: "Папка: Урок 1")
        XCTAssertTrue(app.staticTexts["kot"].waitForExistence(timeout: Self.defaultTimeout), "Folder word missing")
        XCTAssertFalse(app.staticTexts["woda"].exists, "Word outside the folder is visible")

        element("folderPickerButton").tap()
        let all = element("folderOption-all")
        XCTAssertTrue(all.waitForExistence(timeout: Self.defaultTimeout), "All option missing")
        all.tap()
        openTab("Сегодня")
        waitForToday()
        XCTAssertFalse(element("folderPickerButton").label.hasPrefix("Папка: Урок"), "Practice kept the folder")
    }

    /// Deleting from the folder edit list keeps the confirmation open (the row's rename button used to fire too).
    @MainActor
    func testDeleteFolderFromEditList() throws {
        launch(.foldersOrdered)
        waitForDictionary()

        let picker = element("folderPickerButton")
        waitForHittable(picker)
        picker.tap()
        let edit = element("editFoldersButton")
        waitForHittable(edit)
        edit.tap()

        let delete = element("deleteFolder-Урок 1")
        waitForHittable(delete)
        delete.tap()
        let confirm = element("confirmDeleteFolderButton")
        waitForHittable(confirm)
        confirm.tap()

        XCTAssertTrue(delete.waitForNonExistence(timeout: Self.defaultTimeout), "Folder was not deleted")
        XCTAssertTrue(element("deleteFolder-Урок 2").exists, "Another folder disappeared")
    }
}
