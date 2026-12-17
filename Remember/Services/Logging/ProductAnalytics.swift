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
        .wordAdded, .wordDeleted, .wordCategoryChanged, .wordFoldersChanged, .wordPronounced,
        .folderCreated, .folderDeleted, .folderRenamed, .foldersReordered, .practiceSessionFinished,
        .achievementUnlocked, .authSignedIn, .authSignedOut, .authAccountDeleted, .syncLinked,
        .workspaceCreated, .workspaceSwitched, .workspaceDeleted, .workspaceRestored, .studyPlanChanged,
        .studyPlanTopicsChanged, .gameStarted, .gameFinished, .gameAbandoned, .feedbackSent,
        .studyDayPlanDone, .translationPackDownload, .screenViewed, .quickActionUsed, .remindersPermission,
    ]

    /// Events that exist only for analytics: never queued for app_logs.
    static let analyticsOnly: Set<LogEvent> = [.screenViewed, .wordPronounced, .quickActionUsed]

    /// `word.added` -> `word_added`; nil for events that stay in app_logs.
    static func eventName(for event: LogEvent) -> String? {
        events.contains(event) ? event.rawValue.replacingOccurrences(of: ".", with: "_") : nil
    }
}

/// Screens logged with `screen.viewed` (ASCII names).
enum AppScreen: String {
    case today, dictionary, achievements, account
    case catalogSets = "catalog_sets"
}
