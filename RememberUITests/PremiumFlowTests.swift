import XCTest

/// Premium: the onboarding paywall, the freemium gates (scans, games, languages) and the Account status.
/// Tests launch with `premium:` states and never buy anything: the static backend's purchase succeeds at once.
final class PremiumFlowTests: E2ETestCase {
    @MainActor
    private func tapRow(_ id: String) {
        let row = element(id)
        waitForHittable(row)
        row.tap()
    }

    /// Fresh install, no account: the wizard up to the paywall step.
    @MainActor
    private func reachOnboardingPaywall() {
        launch(.freshInstall, premium: .free)
        tapRow("wizardContinueWithoutAccount")
        tapRow("wizardNextButton")
        tapRow("wizardTranslationNextButton")
        tapRow("wizardStartButton")
        waitForHittable(element("paywallPlan-yearly"))
    }

    @MainActor
    func testOnboardingPaywallNotNowLeavesFreeApp() {
        reachOnboardingPaywall()
        XCTAssertTrue(element("paywallPlan-yearly").isSelected, "yearly is preselected")
        waitForLabel(element("paywallPurchaseButton"), equals: "Попробовать 7 дней бесплатно")
        tapRow("paywallNotNow")
        waitForToday()
        openAccount()
        XCTAssertTrue(element("premiumHeroCard").waitForExistence(timeout: Self.defaultTimeout), "free Account shows the upsell")
    }

    @MainActor
    func testOnboardingMonthlyPurchaseShowsSubscriptionInAccount() {
        reachOnboardingPaywall()
        tapRow("paywallPlan-monthly")
        waitFor(element("paywallPurchaseButton"), "label CONTAINS '/мес'", "the CTA names the monthly price")
        tapRow("paywallPurchaseButton")
        tapRow("paywallSuccessStart")
        waitForToday()
        openAccount()
        let status = element("premiumStatusRow")
        scrollTo(status)
        XCTAssertTrue(status.label.contains("Premium · Месяц"), "status row: \(status.label)")
    }

    @MainActor
    func testScanLimitOpensPaywallAndManualAdd() {
        launch(.basicVocabulary, premium: .scansUsedUp)
        waitForToday()
        let scan = element("todayScanButton")
        waitForValue(scan, equals: "Сегодня осталось сканов: 0 из 5")
        scan.tap()
        XCTAssertTrue(element("paywallFeatureTitle").waitForExistence(timeout: Self.defaultTimeout), "the scan paywall opens")
        XCTAssertFalse(element("closeScannerButton").exists, "the camera never opens without scans")
        tapRow("paywallManualAdd")
        XCTAssertTrue(element("sourceField").waitForExistence(timeout: Self.defaultTimeout), "the add-word sheet opens")
    }

    @MainActor
    func testGamesLockedUntilPurchase() {
        launch(.wordGames, games: .quick, premium: .free)
        waitForToday()
        let entry = element("todayGamesCard")
        scrollTo(entry)
        entry.tap()
        let card = element("gameCard-true_false")
        if !card.waitForExistence(timeout: Self.firstTapRetryDelay), entry.isHittable { entry.tap() }
        waitForHittable(card)
        waitForValue(card, equals: "Требуется Premium")
        card.tap()
        let buy = element("paywallPurchaseButton")
        waitForHittable(buy)
        buy.tap()
        XCTAssertTrue(buy.waitForNonExistence(timeout: Self.defaultTimeout), "the sheet closes after the purchase")
        waitForHittable(card)
        card.tap()
        XCTAssertTrue(element("trueFalseCard").waitForExistence(timeout: Self.defaultTimeout), "the round starts")
    }

    @MainActor
    func testFreeUserSwitchesPairsButNewLanguageNeedsPremium() {
        launch(.multiWorkspace, premium: .free)
        waitForDictionary()
        openTitleMenu("🇵🇱 Польский")
        let german = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Немецкий")).firstMatch
        waitForHittable(german)
        german.tap()
        XCTAssertTrue(app.staticTexts["das Haus"].waitForExistence(timeout: Self.defaultTimeout), "switching pairs stays free")

        openTitleMenu("🇩🇪 Немецкий")
        // Title-menu items drop accessibility ids; the free label also carries the "Premium" subtitle.
        let newLanguage = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Новый язык")).firstMatch
        waitForHittable(newLanguage)
        newLanguage.tap()
        XCTAssertTrue(element("paywallFeatureTitle").waitForExistence(timeout: Self.defaultTimeout), "the title menu hits the gate")
        tapRow("paywallClose")

        openTitleMenu("🇩🇪 Немецкий")
        let manage = app.buttons["Управлять языками"]
        waitForHittable(manage)
        manage.tap()
        tapRow("addWorkspaceButton")
        XCTAssertTrue(element("paywallFeatureTitle").waitForExistence(timeout: Self.defaultTimeout), "Languages hits the gate")
    }

    @MainActor
    func testLowScansShowCaptionAndStillOpenScanner() {
        launch(.basicVocabulary, premium: .scansLow)
        waitForToday()
        let scan = element("todayScanButton")
        waitForValue(scan, equals: "Сегодня осталось сканов: 2 из 5")
        scan.tap()
        XCTAssertTrue(element("closeScannerButton").waitForExistence(timeout: Self.defaultTimeout), "scans left: the scanner opens")
    }

    @MainActor
    func testPaywallWithoutPlansShowsRetryAndCloses() {
        launch(.basicVocabulary, premium: .freeNoPlans)
        waitForDictionary()
        openTitleMenu("🇵🇱 Польский")
        // Title-menu items drop accessibility ids; the free label also carries the "Premium" subtitle.
        let newLanguage = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Новый язык")).firstMatch
        waitForHittable(newLanguage)
        newLanguage.tap()
        XCTAssertTrue(element("paywallRetry").waitForExistence(timeout: Self.defaultTimeout), "a retry is offered")
        XCTAssertFalse(element("paywallPurchaseButton").isEnabled, "nothing can be bought without plans")
        let close = element("paywallClose")
        waitForHittable(close)
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: Self.defaultTimeout), "the paywall closes")
    }

    @MainActor
    func testWizardWithoutPlansSkipsThePaywallAndCreatesTheWorkspace() {
        launch(.freshInstall, premium: .freeNoPlans)
        tapRow("wizardContinueWithoutAccount")
        tapRow("wizardNextButton")
        tapRow("wizardTranslationNextButton")
        tapRow("wizardStartButton")
        waitForToday()
        XCTAssertFalse(element("paywallPlan-yearly").exists, "no paywall step without plans")
    }
}
