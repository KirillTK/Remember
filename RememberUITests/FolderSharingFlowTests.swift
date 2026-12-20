import XCTest

/// Opening a shared-folder link (injected at launch by `UITEST_SHARED_FOLDER`) and sharing from the Dictionary.
final class FolderSharingFlowTests: E2ETestCase {
    @MainActor
    func testImportIntoExistingPairCopiesFolder() throws {
        launch(.basicVocabulary, auth: .signedIn, sync: .linkedToTestAccount, sharedFolder: .polishFolder)
        waitForLabel(element("folderPreviewName"), equals: "Shared food")
        XCTAssertTrue(app.staticTexts["3 слова"].waitForExistence(timeout: Self.defaultTimeout))
        let importButton = element("folderPreviewImport")
        waitForHittable(importButton)
        importButton.tap()

        XCTAssertTrue(element("folderPreviewName").waitForNonExistence(timeout: Self.defaultTimeout))
        waitForHittable(element("addWordButton"))
        waitForLabel(element("folderPickerButton"), equals: "Папка: Shared food")
        XCTAssertTrue(app.staticTexts["ser"].waitForExistence(timeout: Self.defaultTimeout))
        XCTAssertTrue(app.staticTexts["ryba"].exists)
        XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "label == 'kot'")).count, 1,
                       "the shared word that already exists is listed once")
    }

    @MainActor
    func testImportAddsMissingPair() throws {
        launch(.basicVocabulary, auth: .signedIn, sync: .linkedToTestAccount, sharedFolder: .germanFolder)
        let add = element("folderPreviewAddPair")
        waitForHittable(add)
        XCTAssertFalse(element("folderPreviewImport").exists)
        add.tap()

        waitForHittable(element("addWordButton"))
        waitForLabel(element("folderPickerButton"), equals: "Папка: Lektion")
        XCTAssertTrue(app.staticTexts["das Haus"].waitForExistence(timeout: Self.defaultTimeout))
        XCTAssertTrue(app.staticTexts["lernen"].exists)
    }

    @MainActor
    func testPreviewAsksGuestToSignIn() throws {
        launch(.basicVocabulary, auth: .signedOut, sharedFolder: .polishFolder)
        XCTAssertTrue(app.buttons["signIn.apple"].waitForExistence(timeout: Self.defaultTimeout))
        XCTAssertFalse(element("folderPreviewImport").exists)
        element("folderPreviewCancel").tap()
        XCTAssertTrue(app.buttons["signIn.apple"].waitForNonExistence(timeout: Self.defaultTimeout))
    }

    @MainActor
    func testBrokenLinkShowsError() throws {
        launch(.basicVocabulary, auth: .signedIn, sync: .linkedToTestAccount, sharedFolder: .missingFolder)
        XCTAssertTrue(element("folderPreviewError").waitForExistence(timeout: Self.defaultTimeout))
        XCTAssertFalse(element("folderPreviewImport").exists)
    }

    @MainActor
    func testLinkWhileSheetOpenShowsPreviewAfterClosing() throws {
        launch(.basicVocabulary, auth: .signedIn, sync: .linkedToTestAccount, sharedFolder: .polishFolder, delaySharedFolderUntilAddWord: true)
        waitForDictionary()
        openAddWord()
        // The link arrives while Add word is up: the preview waits.
        XCTAssertFalse(element("folderPreviewName").waitForExistence(timeout: 3))
        element("addWordCancelButton").tap()
        XCTAssertTrue(element("folderPreviewName").waitForExistence(timeout: Self.defaultTimeout))
    }

    @MainActor
    func testShareButtonOnlyForUserFolders() throws {
        launch(.foldersOrdered, auth: .signedIn, sync: .linkedToTestAccount)
        waitForDictionary()
        XCTAssertFalse(element("shareFolderButton").exists, "no share on All words")
        selectFolder("Урок 1")
        waitForHittable(element("shareFolderButton"))
    }

    @MainActor
    func testShareButtonHiddenForSetFolder() throws {
        launch(.catalogSets, auth: .signedIn, sync: .linkedToTestAccount, catalog: .sample)
        waitForToday()
        tapFolder("set-a1.food")
        waitForDictionary()
        XCTAssertFalse(element("shareFolderButton").exists, "no share on an auto set folder")
    }

    @MainActor
    private func tapFolder(_ id: String) {
        let picker = element("folderPickerButton")
        waitForHittable(picker)
        picker.tap()
        let option = element("folderOption-\(id)")
        waitForHittable(option)
        option.tap()
    }
}
