import XCTest

/// Account sheet with the network-free UI-test auth backend. The real Apple/Google sheets
/// (ASWebAuthenticationSession via supabase-swift) are a manual device check.
final class AccountFlowTests: E2ETestCase {
    @MainActor
    private func signOut() {
        let button = element("signOutButton")
        scrollTo(button)
        button.tap()
        scrollToTop(element("signIn.google"))
    }

    /// The sheet keeps its scroll offset when the layout changes: swipe down until the element is hittable.
    @MainActor
    private func scrollToTop(_ element: XCUIElement) {
        XCTAssertTrue(element.waitForExistence(timeout: E2ETestCase.defaultTimeout), "\(element) did not appear")
        for _ in 0..<6 where !(element.exists && !element.frame.isEmpty && element.isHittable) {
            app.swipeDown()
        }
        waitForHittable(element)
    }

    /// After a successful sign-in the sheet closes by itself, back to the dictionary.
    @MainActor
    private func waitForSheetToClose() {
        waitForDictionary()
        let sheetGone = NSPredicate(format: "exists == false")
        let closed = expectation(for: sheetGone, evaluatedWith: app.navigationBars["Аккаунт"])
        wait(for: [closed], timeout: 10)
    }

    @MainActor
    func testSignInWithGoogleClosesSheetThenSignOut() {
        launch(.basicVocabulary, auth: .signedOut)
        openAccount()

        waitForHittable(element("signIn.apple"))
        let google = element("signIn.google")
        waitForHittable(google)
        XCTAssertFalse(element("accountCard").exists)
        XCTAssertFalse(element("deleteAccountButton").exists, "no delete row when signed out")
        google.tap()
        waitForSheetToClose()

        openAccount()
        let card = element("accountCard")
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        XCTAssertTrue(card.label.contains("tester@example.com"), card.label)
        XCTAssertTrue(card.label.contains("Google"), card.label)
        XCTAssertFalse(element("signIn.google").exists)

        signOut()
        XCTAssertFalse(element("accountCard").exists)
    }

    @MainActor
    func testSignInWithAppleShowsAppleProvider() {
        launch(.empty, auth: .signedOut)
        openAccount()
        let apple = element("signIn.apple")
        waitForHittable(apple)
        apple.tap()
        waitForSheetToClose()
        openAccount()
        let card = element("accountCard")
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        XCTAssertTrue(card.label.contains("Apple"), card.label)
    }

    @MainActor
    func testFailedSignInShowsMessageAndStaysSignedOut() {
        launch(.empty, auth: .failing)
        openAccount()
        let apple = element("signIn.apple")
        waitForHittable(apple)
        apple.tap()
        let error = element("accountError")
        XCTAssertTrue(error.waitForExistence(timeout: 10))
        XCTAssertTrue(error.label.contains("Не удалось войти"), error.label)
        waitForEnabled(element("signIn.google"))
        XCTAssertFalse(element("accountCard").exists)
    }

    @MainActor
    func testExistingSessionShowsAccountAndDoneCloses() {
        launch(.basicVocabulary, auth: .signedIn)
        openAccount()
        XCTAssertTrue(element("accountCard").waitForExistence(timeout: 10))
        XCTAssertFalse(element("signIn.apple").exists)
        app.navigationBars["Аккаунт"].buttons["Готово"].tap()
        waitForDictionary()
    }

    /// Signing out must not touch the local dictionary.
    @MainActor
    func testSignOutKeepsWords() {
        launch(.basicVocabulary, auth: .signedIn)
        waitForDictionary()
        // Review finding: count only after the seeded list has rendered (not 0 == 0).
        XCTAssertTrue(app.staticTexts["кот"].waitForExistence(timeout: 10), "Seeded word missing")
        let wordCountBefore = app.cells.count
        openAccount()
        signOut()
        app.navigationBars["Аккаунт"].buttons["Готово"].tap()
        waitForDictionary()
        XCTAssertTrue(app.staticTexts["кот"].waitForExistence(timeout: 10), "Words survive sign-out")
        XCTAssertEqual(app.cells.count, wordCountBefore)
        XCTAssertGreaterThan(wordCountBefore, 0)
    }

    /// Opens the delete dialog from the signed-in Account sheet and confirms it.
    @MainActor
    private func deleteAccountConfirmingDialog() {
        let delete = element("deleteAccountButton")
        scrollTo(delete)
        delete.tap()
        XCTAssertTrue(app.staticTexts["Удалить аккаунт?"].wait(for: \.exists, toEqual: true,
                                                              timeout: E2ETestCase.defaultTimeout),
                      "Delete dialog title did not appear")
        let confirm = app.buttons["Удалить навсегда"]
        waitForHittable(confirm)
        confirm.tap()
    }

    /// Deleting the account signs out in place with a calm notice and keeps the local words.
    @MainActor
    func testDeleteAccountSignsOutAndKeepsWords() {
        launch(.basicVocabulary, auth: .signedIn)
        waitForDictionary()
        XCTAssertTrue(app.staticTexts["кот"].wait(for: \.exists, toEqual: true, timeout: E2ETestCase.defaultTimeout),
                      "Seeded word missing")
        openAccount()
        deleteAccountConfirmingDialog()

        let notice = element("accountDeletedNotice")
        XCTAssertTrue(notice.wait(for: \.exists, toEqual: true, timeout: E2ETestCase.defaultTimeout),
                      "accountDeletedNotice did not appear")
        scrollToTop(element("signIn.apple"))
        XCTAssertTrue(element("accountCard").waitForNonExistence(timeout: E2ETestCase.defaultTimeout),
                      "accountCard is still shown")

        app.navigationBars["Аккаунт"].buttons["Готово"].tap()
        waitForDictionary()
        XCTAssertTrue(app.staticTexts["кот"].wait(for: \.exists, toEqual: true, timeout: E2ETestCase.defaultTimeout),
                      "Words survive the account deletion")
    }

    /// A failed deletion keeps the account and leaves the row enabled for a retry.
    @MainActor
    func testFailedAccountDeletionKeepsAccount() {
        launch(.empty, auth: .deleteFailing)
        openAccount()
        deleteAccountConfirmingDialog()

        let error = element("accountError")
        XCTAssertTrue(error.wait(for: \.exists, toEqual: true, timeout: E2ETestCase.defaultTimeout),
                      "accountError did not appear")
        XCTAssertTrue(error.label.contains("Не удалось удалить аккаунт"), error.label)
        XCTAssertTrue(element("accountCard").exists, "the account must stay signed in")
        waitForEnabled(element("deleteAccountButton"))
    }

    /// Closing the Apple re-auth shown on deletion keeps the account without an error.
    @MainActor
    func testDeleteAccountReauthCancelledKeepsAccount() {
        launch(.empty, auth: .deleteReauthCancelled)
        openAccount()
        deleteAccountConfirmingDialog()

        waitForEnabled(element("deleteAccountButton"))
        XCTAssertTrue(element("accountCard").exists, "the account must stay signed in")
        XCTAssertFalse(element("accountError").exists, "a cancelled re-auth shows no error")
        XCTAssertFalse(element("accountDeletedNotice").exists, "nothing was deleted")
    }
}
