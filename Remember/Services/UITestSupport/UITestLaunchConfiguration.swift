#if DEBUG
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// DEBUG-only UI-test mode, activated by launch environment variables.
/// Production (Release) builds contain none of this code.
struct UITestLaunchConfiguration: Equatable, Sendable {
    static let fixtureKey = "UITEST_FIXTURE"
    static let prefillKey = "UITEST_PREFILL"
    static let authKey = "UITEST_AUTH"
    static let syncKey = "UITEST_SYNC"
    /// Simulates a launch from a Home Screen quick action (`QuickAction` raw value).
    static let quickActionKey = "UITEST_QUICK_ACTION"
    /// The bundled catalog source: `none` (default) or `sample` (see `UITestCatalog`).
    static let catalogKey = "UITEST_CATALOG"
    /// Length of the "I already know this" undo window in seconds (1...600).
    static let undoSecondsKey = "UITEST_UNDO_SECONDS"
    /// Word-game rounds: `standard` (default) or `quick` (frozen clock, stable order, short rounds).
    static let gamesKey = "UITEST_GAMES"
    /// The feedback form: `normal` (default), `fullImages` (draft pre-filled with 5 screenshots) or
    /// `failsOnce` (the first row insert fails).
    static let feedbackKey = "UITEST_FEEDBACK"
    /// The Apple language pack status of every pair: `unsupported` (default), `supported` or `installed`.
    static let offlinePackKey = "UITEST_OFFLINE_PACK"
    /// The notification permission: `granted` (default) or `denied`.
    static let notificationsKey = "UITEST_NOTIFICATIONS"
    /// The subscription state: `premium` (default, so existing suites never hit a gate), `free`,
    /// `freeNoPlans`, `scansLow` (2 free scans left) or `scansUsedUp`.
    static let premiumKey = "UITEST_PREMIUM"
    static let defaultsSuite = "Remember.UITest"

    let fixture: UITestFixture
    let prefill: String?
    var auth: UITestAuthState = .signedOut
    var sync: UITestSyncState = .empty
    var quickAction: QuickAction?
    var catalog: UITestCatalog = .none
    var undoSeconds: Int?
    var games: UITestGames = .standard
    var feedback: UITestFeedbackState = .normal
    var offlinePack: UITestOfflinePack = .unsupported
    var notifications: UITestNotifications = .granted
    var premium: UITestPremium = .premium

    enum ParseError: LocalizedError, Equatable {
        case unknownFixture(String)
        case unknownAuthState(String)
        case unknownSyncState(String)
        case unknownQuickAction(String)
        case unknownCatalog(String)
        case invalidUndoSeconds(String)
        case unknownGames(String)
        case unknownFeedback(String)
        case unknownOfflinePack(String)
        case unknownNotifications(String)
        case unknownPremium(String)

        var errorDescription: String? {
            switch self {
            case .unknownAuthState(let name):
                let known = UITestAuthState.allCases.map(\.rawValue).joined(separator: ", ")
                return "Unknown UITEST_AUTH '\(name)'. Known: \(known)"
            case .unknownSyncState(let name):
                let known = UITestSyncState.allCases.map(\.rawValue).joined(separator: ", ")
                return "Unknown UITEST_SYNC '\(name)'. Known: \(known)"
            case .unknownQuickAction(let name):
                let known = QuickAction.allCases.map(\.rawValue).joined(separator: ", ")
                return "Unknown UITEST_QUICK_ACTION '\(name)'. Known: \(known)"
            case .unknownCatalog(let name):
                let known = UITestCatalog.allCases.map(\.rawValue).joined(separator: ", ")
                return "Unknown UITEST_CATALOG '\(name)'. Known: \(known)"
            case .invalidUndoSeconds(let value):
                return "Invalid UITEST_UNDO_SECONDS '\(value)'. Use a whole number from 1 to 600"
            case .unknownGames(let name):
                let known = UITestGames.allCases.map(\.rawValue).joined(separator: ", ")
                return "Unknown UITEST_GAMES '\(name)'. Known: \(known)"
            case .unknownFeedback(let name):
                let known = UITestFeedbackState.allCases.map(\.rawValue).joined(separator: ", ")
                return "Unknown UITEST_FEEDBACK '\(name)'. Known: \(known)"
            case .unknownOfflinePack(let name):
                let known = UITestOfflinePack.allCases.map(\.rawValue).joined(separator: ", ")
                return "Unknown UITEST_OFFLINE_PACK '\(name)'. Known: \(known)"
            case .unknownNotifications(let name):
                let known = UITestNotifications.allCases.map(\.rawValue).joined(separator: ", ")
                return "Unknown UITEST_NOTIFICATIONS '\(name)'. Known: \(known)"
            case .unknownPremium(let name):
                let known = UITestPremium.allCases.map(\.rawValue).joined(separator: ", ")
                return "Unknown UITEST_PREMIUM '\(name)'. Known: \(known)"
            case .unknownFixture(let name):
                let known = UITestFixture.allCases.map(\.rawValue).joined(separator: ", ")
                return "Unknown UITEST_FIXTURE '\(name)'. Known: \(known)"
            }
        }
    }

    /// nil when no key is set (empty strings count as unset).
    /// Prefill, auth, sync or a quick action without a fixture implies fixture `.empty`. Unknown names throw.
    static func parse(_ environment: [String: String]) throws -> UITestLaunchConfiguration? {
        let fixtureName = environment[fixtureKey].flatMap { $0.isEmpty ? nil : $0 }
        let prefill = environment[prefillKey].flatMap { $0.isEmpty ? nil : $0 }
        let authName = environment[authKey].flatMap { $0.isEmpty ? nil : $0 }
        let syncName = environment[syncKey].flatMap { $0.isEmpty ? nil : $0 }
        let quickActionName = environment[quickActionKey].flatMap { $0.isEmpty ? nil : $0 }
        let catalogName = environment[catalogKey].flatMap { $0.isEmpty ? nil : $0 }
        let undoSecondsText = environment[undoSecondsKey].flatMap { $0.isEmpty ? nil : $0 }
        let gamesName = environment[gamesKey].flatMap { $0.isEmpty ? nil : $0 }
        let feedbackName = environment[feedbackKey].flatMap { $0.isEmpty ? nil : $0 }
        let offlinePackName = environment[offlinePackKey].flatMap { $0.isEmpty ? nil : $0 }
        let notificationsName = environment[notificationsKey].flatMap { $0.isEmpty ? nil : $0 }
        let premiumName = environment[premiumKey].flatMap { $0.isEmpty ? nil : $0 }
        guard premiumName != nil || notificationsName != nil || fixtureName != nil || prefill != nil || authName != nil || syncName != nil
                || quickActionName != nil || catalogName != nil || undoSecondsText != nil
                || gamesName != nil || feedbackName != nil || offlinePackName != nil else { return nil }
        var premium = UITestPremium.premium
        if let premiumName {
            guard let known = UITestPremium(rawValue: premiumName) else { throw ParseError.unknownPremium(premiumName) }
            premium = known
        }
        var notifications = UITestNotifications.granted
        if let notificationsName {
            guard let known = UITestNotifications(rawValue: notificationsName) else {
                throw ParseError.unknownNotifications(notificationsName)
            }
            notifications = known
        }
        var offlinePack = UITestOfflinePack.unsupported
        if let offlinePackName {
            guard let known = UITestOfflinePack(rawValue: offlinePackName) else {
                throw ParseError.unknownOfflinePack(offlinePackName)
            }
            offlinePack = known
        }
        var feedback = UITestFeedbackState.normal
        if let feedbackName {
            guard let known = UITestFeedbackState(rawValue: feedbackName) else {
                throw ParseError.unknownFeedback(feedbackName)
            }
            feedback = known
        }
        var games = UITestGames.standard
        if let gamesName {
            guard let known = UITestGames(rawValue: gamesName) else { throw ParseError.unknownGames(gamesName) }
            games = known
        }
        var catalog = UITestCatalog.none
        if let catalogName {
            guard let known = UITestCatalog(rawValue: catalogName) else { throw ParseError.unknownCatalog(catalogName) }
            catalog = known
        }
        var undoSeconds: Int?
        if let undoSecondsText {
            guard let seconds = Int(undoSecondsText), (1...600).contains(seconds) else {
                throw ParseError.invalidUndoSeconds(undoSecondsText)
            }
            undoSeconds = seconds
        }
        var auth = UITestAuthState.signedOut
        if let authName {
            guard let known = UITestAuthState(rawValue: authName) else {
                throw ParseError.unknownAuthState(authName)
            }
            auth = known
        }
        var sync = UITestSyncState.empty
        if let syncName {
            guard let known = UITestSyncState(rawValue: syncName) else {
                throw ParseError.unknownSyncState(syncName)
            }
            sync = known
        }
        var quickAction: QuickAction?
        if let quickActionName {
            guard let known = QuickAction(rawValue: quickActionName) else {
                throw ParseError.unknownQuickAction(quickActionName)
            }
            quickAction = known
        }
        let fixture: UITestFixture
        if let fixtureName {
            guard let known = UITestFixture(rawValue: fixtureName) else {
                throw ParseError.unknownFixture(fixtureName)
            }
            fixture = known
        } else {
            fixture = .empty
        }
        return UITestLaunchConfiguration(fixture: fixture, prefill: prefill, auth: auth, sync: sync,
                                         quickAction: quickAction, catalog: catalog, undoSeconds: undoSeconds,
                                         games: games, feedback: feedback, offlinePack: offlinePack,
                                         notifications: notifications, premium: premium)
    }

    /// The round environment of the app in this mode: `quick` freezes the clock, keeps the pool order and
    /// shortens rounds (True/false 3 answers, Timed pairs 2 matches, Memory 2 pairs).
    func makeEnvironment() -> GameRoundEnvironment {
        switch games {
        case .standard:
            return .live
        case .quick:
            return GameRoundEnvironment(
                makeClock: { FrozenGameClock() },
                overrides: { kind, config in
                    config.order = .stable
                    config.memoryPairs = 2
                    switch kind {
                    case .trueFalse: config.answerLimit = 3
                    case .timedPairs: config.answerLimit = 2
                    case .memory: break
                    }
                },
                seed: { 0 })
        }
    }

    /// Cached for non-throwing call sites (Translator, WordListView). App launch calls
    /// parse(ProcessInfo.processInfo.environment) itself so errors surface.
    static let current: UITestLaunchConfiguration? =
        try? parse(ProcessInfo.processInfo.environment)
}

/// Word-game mode for UI tests.
enum UITestGames: String, CaseIterable, Sendable {
    case standard, quick
}

/// Subscription state for UI tests; always a network-free `StaticSubscriptionBackend`.
enum UITestPremium: String, CaseIterable, Sendable {
    case premium, free, freeNoPlans, scansLow, scansUsedUp

    @MainActor
    func makeBackend() -> StaticSubscriptionBackend {
        switch self {
        case .premium:
            StaticSubscriptionBackend(status: PremiumStatus(period: .year, expiresAt: .now.addingTimeInterval(365 * 86_400),
                                                            willRenew: true, isTrial: false))
        case .freeNoPlans: StaticSubscriptionBackend(failsLoad: true)
        case .free, .scansLow, .scansUsedUp: StaticSubscriptionBackend()
        }
    }

    /// Writes today's used scans through the key `PremiumStore` reads.
    func seedScans(into defaults: UserDefaults, now: Date, calendar: Calendar = .autoupdatingCurrent) {
        let used: Int
        switch self {
        case .scansLow: used = 3
        case .scansUsedUp: used = PremiumRules.freeScansPerDay
        default: return
        }
        let allowance = ScanAllowance(day: calendar.startOfDay(for: now), used: used)
        defaults.set(try? JSONEncoder().encode(allowance), forKey: PremiumStore.allowanceKey)
    }
}

/// Notification permission stub for UI tests (no system alert ever shows).
enum UITestNotifications: String, CaseIterable, Sendable {
    case granted, denied
}

/// Apple language pack status stub for UI tests.
enum UITestOfflinePack: String, CaseIterable, Sendable {
    case unsupported, supported, installed

    var state: OfflinePackState {
        switch self {
        case .unsupported: .hidden
        case .supported: .notDownloaded
        case .installed: .downloaded
        }
    }
}

/// Feedback form state for UI tests; always a network-free `StaticFeedbackBackend`.
enum UITestFeedbackState: String, CaseIterable, Sendable {
    case normal, fullImages, failsOnce

    @MainActor
    func makeBackend() -> StaticFeedbackBackend {
        StaticFeedbackBackend(failsOnceAt: self == .failsOnce ? .create : nil)
    }

    /// Five generated screenshots for `fullImages`; none otherwise.
    func makeAttachments() -> [FeedbackAttachment] {
        guard self == .fullImages else { return [] }
        return (0..<FeedbackLimits.maxImages).compactMap { index in
            Self.solidImage(shade: CGFloat(index) / 5)
                .flatMap { try? FeedbackMediaProcessor.prepareImage($0) }
        }
    }

    private static func solidImage(shade: CGFloat) -> Data? {
        guard let context = CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.setFillColor(CGColor(red: shade, green: 0.5, blue: 0.7, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        guard let image = context.makeImage() else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? output as Data : nil
    }
}

/// Account state for UI tests; always a network-free StaticAuthBackend.
enum UITestAuthState: String, CaseIterable, Sendable {
    case signedOut, signedIn
    /// Signed out, and every sign-in attempt fails (error message path).
    case failing
    /// Signed in as `testAccount`, and deleting the account fails (error and retry path).
    case deleteFailing
    /// Signed in as `testAccount`, and the user cancels the Apple re-auth shown on deletion.
    case deleteReauthCancelled

    @MainActor
    func makeBackend() -> StaticAuthBackend {
        switch self {
        case .signedOut: StaticAuthBackend()
        case .signedIn: StaticAuthBackend(account: StaticAuthBackend.testAccount)
        case .failing: StaticAuthBackend(failsSignIn: true)
        case .deleteFailing: StaticAuthBackend(account: StaticAuthBackend.testAccount, failsDeleteAccount: true)
        case .deleteReauthCancelled: StaticAuthBackend(account: StaticAuthBackend.testAccount, cancelsDeleteReauth: true)
        }
    }
}

/// Deterministic, network-free translation used in UI-test mode.
enum UITestTranslationStub {
    private static let toPolish: [String: String] = [
        "привет": "cześć", "мир": "świat", "привет мир": "cześć świecie", // l10n:data
        "собака": "pies", "кот": "kot", "дом": "dom", "house": "dom", // l10n:data
    ]
    private static let toGerman: [String: String] = ["дом": "das Haus", "учить": "lernen"] // l10n:data
    private static let toEnglish: [String: String] = ["dom": "house"]
    private static let toRussian: [String: String] = [
        "dom": "дом", "kot": "кот", "woda": "вода", "dziękuję": "спасибо", // l10n:data
        "bardzo": "очень", "dziękuję bardzo": "спасибо большое", // l10n:data
    ]

    private static func key(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    static func translate(_ text: String, from source: Language, to target: Language) -> String {
        let key = key(text)
        switch target.code {
        case "pl": return toPolish[key] ?? "słowo"
        case "ru": return toRussian[key] ?? "слово" // l10n:data
        case "de": return toGerman[key] ?? "Wort"
        case "en": return toEnglish[key] ?? "word"
        default: return "word"
        }
    }

    /// Raw candidate groups so the real merge/validation still runs.
    static func alternatives(_ text: String, pair: TranslationPair) -> [[TranslationAlternative]] {
        switch key(text) {
        case "dom":
            return [[TranslationAlternative(text: "дом"), // l10n:data
                     TranslationAlternative(text: "жилище")], []] // l10n:data
        case "собака": // l10n:data
            return [[TranslationAlternative(text: "pies"),
                     TranslationAlternative(text: "psina")], []]
        default:
            return [[], []]
        }
    }
}
#endif
