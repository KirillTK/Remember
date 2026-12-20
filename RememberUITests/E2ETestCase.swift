import XCTest

/// Shared base for fixture-based E2E tests. The app runs in DEBUG UI-test mode:
/// in-memory store seeded from a named fixture, stubbed translation, isolated defaults.
/// Typed text must be ASCII (Cyrillic typing is unreliable); Cyrillic sources come from prefill.
class E2ETestCase: XCTestCase {
    /// Mirrors the app-side `UITestFixture` (names are pinned by a unit test).
    enum Fixture: String {
        case empty, basicVocabulary, dueForReview, foldersOrdered, freshInstall, multiWorkspace, sameScriptWorkspace, syncedVocabulary, studyProgress, dailyPlan, catalogStart, catalogSets, guidedSession, guidedCatalog, todayBatches, folderPlanDone, offPlanDue, wordGames, streakHistory, buildWord
    }

    /// Mirrors the app-side `UITestAuthState` (a network-free auth backend).
    enum AuthState: String {
        case signedOut, signedIn, failing, deleteFailing, deleteReauthCancelled
    }

    /// Mirrors the app-side `UITestSyncState` (a network-free sync server model).
    enum SyncState: String {
        case empty, remoteVocabulary, failsOnce, linkedToOtherAccount, linkedToTestAccount, linkedFailsOnce, linkedToOtherAccountSynced, syncedThenRemoteChanges, remoteWorkspaces, deletedPairOnServer
    }

    /// Mirrors the app-side `UITestCatalog` (the bundled word catalog source; default none).
    enum CatalogState: String {
        case none, sample
    }

    /// Mirrors the app-side `UITestGames`: `quick` freezes the game clock, keeps the pool order and shortens rounds.
    enum GamesMode: String {
        case quick
    }

    /// Mirrors the app-side `UITestFeedbackState` (a network-free feedback backend).
    enum FeedbackState: String {
        case normal, fullImages, failsOnce
    }

    /// Mirrors the app-side `UITestOfflinePack` (the Apple language pack status of every pair).
    enum OfflinePackState: String {
        case unsupported, supported, installed
    }

    /// Mirrors the app-side `UITestNotifications` (the notification permission; default granted).
    enum NotificationsState: String {
        case granted, denied
    }

    /// Mirrors the app-side `UITestSharedFolder`: a shared-folder link opened at launch.
    enum SharedFolder: String {
        case polishFolder, germanFolder, missingFolder
    }

    /// Text size a test launches with (`-UIPreferredContentSizeCategoryName`).
    enum ContentSize: String {
        /// AX5, the largest accessibility size.
        case accessibility5 = "UICTContentSizeCategoryAccessibilityXXXL"
    }

    /// Undo window for tests that tap "I already know this": longer than any CI tap latency
    /// (4–5 s per tap), so undo is never raced by the commit timer.
    static let catalogUndoSeconds = 120

    /// How long `openAccount` waits for the sheet before it taps once more: right after a tab switch
    /// the first tap can be swallowed on a slow CI simulator, and the retry must come before the full timeout.
    static let firstTapRetryDelay: TimeInterval = 5

    /// Language the app launches in (launch arguments override the simulator's language).
    enum UILanguage {
        case russian, english, german, japanese, japaneseThenRussian

        var appleLanguages: String {
            switch self {
            case .russian: return "(ru)"
            case .english: return "(en)"
            case .german: return "(de)"
            case .japanese: return "(ja)"
            case .japaneseThenRussian: return "(ja, ru)"
            }
        }

        var appleLocale: String {
            switch self {
            case .russian: return "ru_RU"
            case .english: return "en_US"
            case .german: return "de_DE"
            case .japanese, .japaneseThenRussian: return "ja_JP"
            }
        }
    }

    var app: XCUIApplication!

    /// Default wait for helpers. Shared CI runners are slow (the first launch on a cold
    /// simulator took over a minute and a screen missed a 10 s wait), so allow more.
    static let defaultTimeout: TimeInterval = 20

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    @discardableResult
    func launch(_ fixture: Fixture, prefill: String? = nil, auth: AuthState? = nil,
                sync: SyncState? = nil, quickAction: String? = nil,
                language: UILanguage = .russian, catalog: CatalogState? = nil, undoSeconds: Int? = nil,
                contentSize: ContentSize? = nil, games: GamesMode? = nil,
                feedback: FeedbackState? = nil, offlinePack: OfflinePackState? = nil,
                notifications: NotificationsState = .granted, sharedFolder: SharedFolder? = nil,
                delaySharedFolderUntilAddWord: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", language.appleLanguages, "-AppleLocale", language.appleLocale]
        if let contentSize {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", contentSize.rawValue]
        }
        app.launchEnvironment["UITEST_FIXTURE"] = fixture.rawValue
        if let auth {
            app.launchEnvironment["UITEST_AUTH"] = auth.rawValue
        }
        if let sync {
            app.launchEnvironment["UITEST_SYNC"] = sync.rawValue
        }
        if let prefill {
            app.launchEnvironment["UITEST_PREFILL"] = prefill
        }
        if let quickAction {
            app.launchEnvironment["UITEST_QUICK_ACTION"] = quickAction
        }
        if let catalog {
            app.launchEnvironment["UITEST_CATALOG"] = catalog.rawValue
        }
        if let games {
            app.launchEnvironment["UITEST_GAMES"] = games.rawValue
        }
        if let feedback {
            app.launchEnvironment["UITEST_FEEDBACK"] = feedback.rawValue
        }
        if let offlinePack {
            app.launchEnvironment["UITEST_OFFLINE_PACK"] = offlinePack.rawValue
        }
        app.launchEnvironment["UITEST_NOTIFICATIONS"] = notifications.rawValue
        if let sharedFolder {
            app.launchEnvironment["UITEST_SHARED_FOLDER"] = sharedFolder.rawValue
        }
        if delaySharedFolderUntilAddWord {
            app.launchEnvironment["UITEST_SHARED_FOLDER_DELAY"] = "addWord"
        }
        if let undoSeconds {
            app.launchEnvironment["UITEST_UNDO_SECONDS"] = String(undoSeconds)
        }
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 60), "App did not reach the foreground")
        self.app = app
        return app
    }

    @MainActor
    func element(_ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    @MainActor
    func waitFor(_ element: XCUIElement, _ format: String, timeout: TimeInterval = E2ETestCase.defaultTimeout,
                 _ message: @autoclosure () -> String, file: StaticString = #filePath, line: UInt = #line) {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: format), object: element)
        let result = XCTWaiter.wait(for: [expectation], timeout: timeout)
        XCTAssertEqual(result, .completed, message(), file: file, line: line)
    }

    @MainActor
    func waitForHittable(_ element: XCUIElement, timeout: TimeInterval = E2ETestCase.defaultTimeout,
                         file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: timeout),
                      "Element \(element) did not appear", file: file, line: line)
        // Ask `isHittable` only once the element has a laid-out frame: on an element that
        // exists but is still mid-layout (a toolbar button right after launch), XCTest records
        // "Failed to determine hittability … Activation point invalid" as a test failure
        // instead of returning false (seen on CI). A frame alone is not enough: a toolbar button can
        // have one while its bar is still off screen (after the loading gate), so also wait for its
        // centre to be inside the app window.
        let app: XCUIApplication = app
        let hittable = NSPredicate { object, _ in
            guard let element = object as? XCUIElement, element.exists else { return false }
            let frame = element.frame
            guard !frame.isEmpty, app.frame.contains(CGPoint(x: frame.midX, y: frame.midY)) else {
                return false
            }
            return element.isHittable
        }
        let expectation = XCTNSPredicateExpectation(predicate: hittable, object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: timeout), .completed,
                       "Element \(element) is not hittable", file: file, line: line)
    }

    @MainActor
    func waitForEnabled(_ element: XCUIElement, timeout: TimeInterval = E2ETestCase.defaultTimeout,
                        file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: timeout),
                      "Element \(element) did not appear", file: file, line: line)
        waitFor(element, "isEnabled == true", timeout: timeout, "Element \(element) is not enabled",
                file: file, line: line)
    }

    @MainActor
    func waitForLabel(_ element: XCUIElement, equals expected: String, timeout: TimeInterval = E2ETestCase.defaultTimeout,
                      file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: timeout),
                      "Element \(element) did not appear", file: file, line: line)
        let matches = NSPredicate { object, _ in
            (object as? XCUIElement)?.label == expected
        }
        let expectation = XCTNSPredicateExpectation(predicate: matches, object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: timeout), .completed,
                       "Label of \(element) is '\(element.label)', expected '\(expected)'",
                       file: file, line: line)
    }

    @MainActor
    func waitForValue(_ element: XCUIElement, equals expected: String, timeout: TimeInterval = E2ETestCase.defaultTimeout,
                      file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: timeout),
                      "Element \(element) did not appear", file: file, line: line)
        let matches = NSPredicate { object, _ in
            guard let element = object as? XCUIElement else { return false }
            return (element.value as? String) == expected
        }
        let expectation = XCTNSPredicateExpectation(predicate: matches, object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: timeout), .completed,
                       "Value of \(element) is '\(element.value as? String ?? "nil")', expected '\(expected)'",
                       file: file, line: line)
    }

    /// The app opens on Today. Selects the Dictionary tab (the second tab, whatever its language) and
    /// waits for its add button (its title is the workspace name).
    @MainActor
    func waitForDictionary(timeout: TimeInterval = E2ETestCase.defaultTimeout,
                           file: StaticString = #filePath, line: UInt = #line) {
        let tab = app.tabBars.buttons.element(boundBy: 1)
        waitForHittable(tab, timeout: timeout, file: file, line: line)
        tab.tap()
        waitForHittable(element("addWordButton"), timeout: timeout, file: file, line: line)
    }

    /// Today is on screen (its heading carries a stable id).
    @MainActor
    func waitForToday(timeout: TimeInterval = E2ETestCase.defaultTimeout,
                      file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element("todayTitle").waitForExistence(timeout: timeout),
                      "Today did not appear", file: file, line: line)
    }

    /// Swipes up until the element is hittable.
    @MainActor
    func scrollTo(_ element: XCUIElement) {
        XCTAssertTrue(element.waitForExistence(timeout: E2ETestCase.defaultTimeout), "\(element) did not appear")
        // Same bar as `waitForHittable`: a tall row whose top edge peeks out is "hittable" but its centre is off screen.
        for _ in 0..<6 where !(element.exists && !element.frame.isEmpty
                               && app.frame.contains(CGPoint(x: element.frame.midX, y: element.frame.midY))
                               && element.isHittable) {
            app.swipeUp()
        }
        waitForHittable(element)
    }

    /// Selects a folder in Today's folder picker.
    @MainActor
    func selectFolder(_ name: String) {
        let picker = element("folderPickerButton")
        waitForHittable(picker)
        picker.tap()
        let option = element("folderOption-\(name)")
        waitForHittable(option)
        option.tap()
        waitForLabel(element("folderPickerButton"), equals: "Папка: \(name)")
    }

    /// The Today tab button. Practice screens hide the tab bar, so it must be hittable on the root
    /// screens and not hittable on a practice screen.
    @MainActor
    var todayTab: XCUIElement { app.tabBars.buttons["Сегодня"] }

    @MainActor
    func waitForTabBarHidden(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(todayTab.wait(for: \.isHittable, toEqual: false, timeout: Self.defaultTimeout),
                      "tab bar still visible", file: file, line: line)
    }

    @MainActor
    func openTitleMenu(_ title: String) {
        let button = app.navigationBars.buttons[title]
        waitForHittable(button)
        button.tap()
    }

    /// Opens the Account sheet from the current tab's toolbar button.
    @MainActor
    func openAccount() {
        let button = app.navigationBars.buttons["accountButton"]
        let sheet = app.navigationBars["Аккаунт"]
        waitForHittable(button)
        button.tap()
        // Right after a tab switch the first tap can be swallowed on a slow CI simulator; tap once more.
        if !sheet.waitForExistence(timeout: Self.firstTapRetryDelay), button.isHittable { button.tap() }
        XCTAssertTrue(sheet.waitForExistence(timeout: E2ETestCase.defaultTimeout), "Account sheet did not open")
    }

    /// Opens the add-word sheet from the Dictionary toolbar and returns its source field.
    @MainActor
    @discardableResult
    func openAddWord() -> XCUIElement {
        let button = element("addWordButton")
        let source = element("sourceField")
        waitForHittable(button)
        button.tap()
        // On a cold CI simulator (the shard's first test) the first tap can be swallowed; tap once more.
        if !source.waitForExistence(timeout: Self.firstTapRetryDelay), button.isHittable { button.tap() }
        XCTAssertTrue(source.waitForExistence(timeout: E2ETestCase.defaultTimeout), "sourceField did not appear")
        return source
    }

    /// Leaves a pushed screen through its back button (the first navigation-bar button).
    @MainActor
    func goBack(file: StaticString = #filePath, line: UInt = #line) {
        let back = app.navigationBars.buttons.firstMatch
        waitForHittable(back, file: file, line: line)
        back.tap()
    }

    /// The kicker is drawn uppercase, so VoiceOver and XCUITest may report it that way.
    @MainActor
    func kicker(_ text: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label ==[c] %@", text)).firstMatch
    }

    @MainActor
    func openTab(_ title: String) {
        let tab = app.tabBars.buttons[title]
        waitForHittable(tab)
        tab.tap()
    }

    /// Taps the trailing edge so the caret sits at the end, deletes the old text, types the new one.
    @MainActor
    func replaceText(in field: XCUIElement, with text: String,
                     file: StaticString = #filePath, line: UInt = #line) {
        waitForHittable(field, file: file, line: line)
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        let current = (field.value as? String) ?? ""
        let deletes = String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count + 5)
        field.typeText(deletes)
        field.typeText(text)
        waitForValue(field, equals: text, file: file, line: line)
    }

    /// Achievement banner display time (AchievementStore, 4 s) plus its slide-out.
    static let achievementBannerTimeout: TimeInterval = 6

    /// Achievement banners (4 s overlay) can cover top-area controls; several can queue.
    /// Waits for each banner to hide itself instead of tapping it: on CI a tap takes about as
    /// long as the banner is shown, so the tap could land after it hid and fail with
    /// "No matches found".
    @MainActor
    func dismissAchievementBannerIfPresent() {
        let banner = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH 'Достижение получено' OR label BEGINSWITH 'Achievement unlocked'"))
            .firstMatch
        let gone = NSPredicate(format: "exists == false")
        for _ in 0..<5 {
            guard banner.waitForExistence(timeout: 1) else { return }
            _ = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: gone, object: banner)],
                               timeout: Self.achievementBannerTimeout)
        }
    }
}
