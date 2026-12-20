import Foundation

/// Destination for anonymous product analytics (no identity API by design). Implemented by Backend/PostHogAnalytics.swift.
@MainActor
protocol ProductAnalyticsSink: AnyObject {
    func capture(_ name: String, properties: [String: LogValue])
    /// The user's "Share anonymous usage statistics" choice; applied immediately.
    func setEnabled(_ enabled: Bool)
}

enum ProductAnalytics {
    /// Product events forwarded to analytics. Failures and diagnostics stay in app_logs only.
    static let events: Set<LogEvent> = [
        .wordAdded, .wordDeleted, .wordRemoved, .wordCategoryChanged, .wordFoldersChanged, .wordPronounced,
        .folderCreated, .folderDeleted, .folderRenamed, .foldersReordered, .practiceSessionFinished,
        .achievementUnlocked, .authSignedIn, .authSignedOut, .authAccountDeleted, .syncLinked,
        .workspaceCreated, .workspaceSwitched, .workspaceDeleted, .workspaceRestored, .studyPlanChanged,
        .studyPlanTopicsChanged, .gameStarted, .gameFinished, .gameAbandoned, .feedbackSent,
        .studyDayPlanDone, .translationPackDownload, .screenViewed, .remindersPermission,
        .translationCompleted, .scanOpened, .scanTextSelected, .practiceSessionStarted, .remindersToggled,
        .folderShared, .folderImported,
    ]

    /// Events that exist only for analytics: never queued for app_logs.
    static let analyticsOnly: Set<LogEvent> = [
        .screenViewed, .wordPronounced, .translationCompleted, .scanOpened, .scanTextSelected, .practiceSessionStarted,
    ]

    /// `word.added` -> `word_added`; nil for events that stay in app_logs.
    static func eventName(for event: LogEvent) -> String? {
        events.contains(event) ? event.rawValue.replacingOccurrences(of: ".", with: "_") : nil
    }
}

/// Screens logged with `screen.viewed` (ASCII names).
enum AppScreen: String {
    case today, dictionary, achievements, account
    case catalogSets = "catalog_sets"
    case addWord = "add_word"
    case games
    case catalogSet = "catalog_set"
    /// Only a `screen` value of `translation.completed`, never passed to `logsScreen`.
    case scanResult = "scan_result"
}

/// Where the user started an action (log value of entry_point).
enum EntryPoint: String {
    case today, dictionary
    case scanResult = "scan_result"
    case quickAction = "quick_action"
}
