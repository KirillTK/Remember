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
        launch(.freshInstall)
        openDailyLoad()
        XCTAssertTrue(element("reminderToggle").exists)
        scrollTo(element("reminderTime"))
        scrollTo(element("reminderCaption"))
        // Russian launch: openAccount waits for the Russian Account bar; 24-hour time has no AM/PM spacing quirk.
        let expected = "Каждый день в 20:00"
        waitForLabel(element("reminderCaption"), equals: expected)
        tapRow("wizardStartButton")
        waitForToday()
        openAccount()
        let caption = element("reminderCaption")
        scrollTo(caption)
        waitForLabel(caption, equals: expected)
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
