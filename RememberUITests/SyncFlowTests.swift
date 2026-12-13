import XCTest

/// Sync with the network-free `UITEST_SYNC` server models. The real Supabase transport and
/// real sign-in are manual device checks.
final class SyncFlowTests: E2ETestCase {
    @MainActor
    private func closeAccount() {
        app.navigationBars["Аккаунт"].buttons["Готово"].tap()
        waitForDictionary()
    }

    /// Taps a button of the root link-choice alert (system alerts expose labels, not ids).
    @MainActor
    private func tapAlert(_ label: String) {
        let button = app.alerts.buttons[label].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: Self.defaultTimeout), "No alert button '\(label)'")
        button.tap()
    }

    /// Signs in as a guest with words; the Account sheet closes and the import popup shows.
    @MainActor
    private func signInAsGuestWithWords() {
        launch(.basicVocabulary, auth: .signedOut, sync: .remoteVocabulary)
        openAccount()
        let google = element("signIn.google")
        waitForHittable(google)
        google.tap()
        XCTAssertTrue(app.alerts["Импортировать слова с этого iPhone?"].waitForExistence(timeout: Self.defaultTimeout))
    }

    /// Polls the status line (label) until it contains `text`.
    @MainActor
    private func waitForStatus(containing text: String, file: StaticString = #filePath, line: UInt = #line) {
        let status = element("syncStatus")
        XCTAssertTrue(status.waitForExistence(timeout: Self.defaultTimeout), "No sync status", file: file, line: line)
        waitFor(status, "label CONTAINS %@".replacingOccurrences(of: "%@", with: "'\(text)'"),
                "Sync status is '\(status.label)', expected to contain '\(text)'", file: file, line: line)
    }

    @MainActor
    func testSignInDownloadsAccountWords() {
        signInAsGuestWithWords()
        tapAlert("Импортировать 5 слов")
        waitForDictionary()

        XCTAssertTrue(app.staticTexts["мост"].waitForExistence(timeout: 20), "Account word missing")
        XCTAssertTrue(app.staticTexts["сыр"].waitForExistence(timeout: 20), "Account word missing")
        // `kot` exists locally and on the account under another id: adopted, shown once.
        XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "label == 'кот'")).count, 1)
        let picker = element("folderPickerButton")
        waitForHittable(picker)
        picker.tap()
        // A membership row on the account (`word_folders`) puts one cloud word into the cloud folder:
        // the filter keeps it and hides the other cloud word.
        let option = element("folderOption-Из облака")
        XCTAssertTrue(option.waitForExistence(timeout: 10), "Account folder missing")
        option.tap()
        XCTAssertTrue(app.staticTexts["мост"].waitForExistence(timeout: 10), "The member word must stay")
        XCTAssertTrue(app.staticTexts["сыр"].waitForNonExistence(timeout: Self.defaultTimeout),
                      "A word outside the folder is still shown")
    }

    @MainActor
    func testGuestDontImportDeletesLocalWordsAfterConfirmation() {
        signInAsGuestWithWords()
        tapAlert("Не импортировать")
        XCTAssertTrue(app.alerts["Удалить 5 слов с этого iPhone?"].waitForExistence(timeout: Self.defaultTimeout))
        tapAlert("Удалить")
        waitForDictionary()
        XCTAssertTrue(app.staticTexts["мост"].waitForExistence(timeout: 20), "Account word missing")
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"),
                                             object: app.staticTexts["дом"])
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: Self.defaultTimeout), .completed, "`дом` is still shown")
    }

    @MainActor
    func testCancellingDeletionKeepsLocalWords() {
        signInAsGuestWithWords()
        tapAlert("Не импортировать")
        XCTAssertTrue(app.alerts["Удалить 5 слов с этого iPhone?"].waitForExistence(timeout: Self.defaultTimeout))
        tapAlert("Отмена")
        XCTAssertTrue(app.alerts["Импортировать слова с этого iPhone?"].waitForExistence(timeout: Self.defaultTimeout))
        tapAlert("Импортировать 5 слов")
        waitForDictionary()
        XCTAssertTrue(app.staticTexts["мост"].waitForExistence(timeout: 20), "Account word missing")
        XCTAssertTrue(app.staticTexts["дом"].exists, "Local word was lost")
    }


    @MainActor
    func testPulledUpdateAndDeleteChangeOpenDictionary() {
        launch(.syncedVocabulary, auth: .signedIn, sync: .syncedThenRemoteChanges)
        waitForDictionary()
        XCTAssertTrue(app.staticTexts["дом"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.staticTexts["кот"].waitForExistence(timeout: 20))
        let before = app.cells.count

        openAccount()
        // The launch cycle finished: the scripted server changes are armed, the button is enabled.
        waitForStatus(containing: "Синхронизировано")
        let syncNow = element("syncNowButton")
        waitForEnabled(syncNow)
        syncNow.tap()
        waitForStatus(containing: "Синхронизировано")
        closeAccount()

        let removed = NSPredicate(format: "exists == false")
        let gone = XCTNSPredicateExpectation(predicate: removed, object: app.staticTexts["дом"])
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: Self.defaultTimeout), .completed, "`дом` is still shown")
        XCTAssertTrue(app.staticTexts["котик"].waitForExistence(timeout: Self.defaultTimeout), "`котик` is missing")
        XCTAssertEqual(app.cells.count, before - 1)
    }

    @MainActor
    func testFailedSyncRecoversWithManualSync() {
        launch(.basicVocabulary, auth: .signedIn, sync: .linkedFailsOnce)
        openAccount()
        waitForStatus(containing: "Не удалось синхронизировать")
        let syncNow = element("syncNowButton")
        waitForEnabled(syncNow)
        syncNow.tap()
        waitForStatus(containing: "Синхронизировано")
    }

    /// A restored session with another account's words shows the popup over the tabs.
    @MainActor
    func testOtherLinkedAccountAsksBeforeImporting() {
        launch(.basicVocabulary, auth: .signedIn, sync: .linkedToOtherAccount)
        XCTAssertTrue(app.alerts["На этом iPhone слова другого аккаунта"].waitForExistence(timeout: Self.defaultTimeout))
        tapAlert("Импортировать 5 слов")
        openAccount()
        waitForStatus(containing: "Синхронизировано")
    }

    /// The account deleted pl ← ru; a guest who imports keeps the pair, and its old live cloud word returns.
    @MainActor
    func testImportKeepsPairDeletedInAccount() {
        launch(.basicVocabulary, auth: .signedOut, sync: .deletedPairOnServer)
        openAccount()
        let google = element("signIn.google")
        waitForHittable(google)
        google.tap()
        XCTAssertTrue(app.alerts["Импортировать слова с этого iPhone?"].waitForExistence(timeout: Self.defaultTimeout))
        tapAlert("Импортировать 5 слов")
        openAccount()
        waitForStatus(containing: "Синхронизировано")
        closeAccount()
        waitForDictionary()
        XCTAssertTrue(app.staticTexts["дом"].waitForExistence(timeout: Self.defaultTimeout), "Local word `дом` is hidden")
        XCTAssertTrue(app.staticTexts["мост"].waitForExistence(timeout: Self.defaultTimeout), "Old cloud word `мост` missing")
    }

    /// Every local row is already on the other account's server: no deletion warning.
    @MainActor
    func testOtherSyncedAccountReplacesWithoutConfirmation() {
        launch(.syncedVocabulary, auth: .signedIn, sync: .linkedToOtherAccountSynced)
        XCTAssertTrue(app.alerts["На этом iPhone слова другого аккаунта"].waitForExistence(timeout: Self.defaultTimeout))
        tapAlert("Не импортировать")
        waitForDictionary()
        XCTAssertFalse(app.alerts["Удалить 5 слов с этого iPhone?"].waitForExistence(timeout: 2))
        XCTAssertTrue(app.staticTexts["мост"].waitForExistence(timeout: 20), "Account word missing")
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"),
                                             object: app.staticTexts["дом"])
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: Self.defaultTimeout), .completed, "`дом` is still shown")
    }

}
