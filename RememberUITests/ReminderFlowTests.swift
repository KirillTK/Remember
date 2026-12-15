import XCTest

/// The daily study reminder: the wizard's Daily load step and Account › Reminders.
final class ReminderFlowTests: E2ETestCase {
    @MainActor
    private func tapRow(_ id: String) {
        let row = element(id)
        waitForHittable(row)
        row.tap()
    }

    @MainActor
    private func openDailyLoad() {
        tapRow("wizardContinueWithoutAccount")
        tapRow("wizardNextButton")
        tapRow("wizardTranslationNextButton")
        waitForHittable(element("dailyLoad-10"))
    }

    @MainActor
    func testWizardReminderTimeShowsInAccount() {
        launch(.freshInstall, language: .english)
        openDailyLoad()
        XCTAssertTrue(element("reminderToggle").exists)
        scrollTo(element("reminderTime"))
        scrollTo(element("reminderCaption"))
        waitForLabel(element("reminderCaption"), equals: "Every day at 8:00 PM")
        tapRow("wizardStartButton")
        waitForToday()
        openAccount()
        let caption = element("reminderCaption")
        scrollTo(caption)
        XCTAssertEqual(caption.label, "Every day at 8:00 PM")
    }

    @MainActor
    func testDeniedWizardShowsNoticeThenFinishes() {
        launch(.freshInstall, notifications: .denied)
        openDailyLoad()
        tapRow("wizardStartButton")
        scrollTo(element("reminderOpenSettings"))
        XCTAssertFalse(element("todayTitle").exists, "the wizard stays on the step")
        tapRow("wizardStartButton")
        waitForToday()
    }
}
