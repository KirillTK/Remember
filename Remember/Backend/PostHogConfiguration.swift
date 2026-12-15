import Foundation
import PostHog

/// PostHog product analytics setup. The project token is a public client key designed to ship in the
/// app binary, so it is embedded (Archive/TestFlight builds get no scheme environment). The scheme
/// environment variables `POSTHOG_PROJECT_TOKEN` and `POSTHOG_HOST` only override it for local runs.
/// Call sites reach the client as `PostHogSDK.shared`.
enum PostHogConfiguration {
    static let defaultProjectToken = "phc_qWLWqzXMkk9RqmC8sJz9uDYmsXhjR4j2os95ftgWzG95"
    static let defaultHost = "https://eu.i.posthog.com"

    /// Configures `PostHogSDK.shared` once, at launch. Never throws or blocks: a blank value skips setup.
    static func setup(environment: [String: String] = ProcessInfo.processInfo.environment) {
        let token = value(environment["POSTHOG_PROJECT_TOKEN"]) ?? defaultProjectToken
        let host = value(environment["POSTHOG_HOST"]) ?? defaultHost
        guard !token.isEmpty, !host.isEmpty else { return }
        let config = PostHogConfig(projectToken: token, host: host)
        // Global handler for uncaught errors: Mach exceptions, POSIX signals and uncaught NSExceptions.
        config.errorTrackingConfig.autoCapture = true
        // PostHog Logs resource attributes. Only lines sent through `info(_:attributes:)` below are exported.
        config.logs.serviceName = "remember-ios"
        #if DEBUG
        config.logs.environment = "development"
        #else
        config.logs.environment = "production"
        #endif
        PostHogSDK.shared.setup(config)
        info("posthog logs enabled")
    }

    /// Sends one purpose-written line to PostHog Logs. This is the only path into the exporter: the app's
    /// existing logging (`AppLog`, `os_log`, `print`) is not routed there. Pass short identifiers and
    /// counts only, never user content, tokens or emails. Buffered and sent in the background; a no-op
    /// before setup (unit tests, previews).
    static func info(_ message: String, attributes: [String: Any] = [:]) {
        PostHogSDK.shared.logger?.info(message, attributes: attributes)
    }

    /// Ties everything the app reports to the signed-in account (the Supabase user id, never the email;
    /// the email is a person property). A signed-out account resets the identity, but only when one was
    /// set, so an anonymous launch keeps its anonymous id. Safe to call for a restored session: the
    /// same id re-identifies as a no-op merge.
    static func accountDidChange(_ account: AuthAccount?) {
        let posthog = PostHogSDK.shared
        guard let account else {
            if posthog.getDistinctId() != posthog.getAnonymousId() {
                info("account signed out")
                posthog.reset()
            }
            return
        }
        var properties: [String: Any] = [:]
        if let email = account.email { properties["email"] = email }
        if let provider = account.provider { properties["auth_provider"] = provider.rawValue }
        posthog.identify(account.userID.uuidString.lowercased(), userProperties: properties)
        info("account signed in", attributes: ["auth_provider": account.provider?.rawValue ?? "unknown"])
    }

    /// Product events worth analysing, taken from the app's privacy-safe log (`LogEvent`). Failures and
    /// diagnostics (storage, translation, sync errors) stay in the app log only.
    private static let capturedEvents: Set<LogEvent> = [
        .wordAdded, .wordDeleted, .folderCreated, .practiceAnswered, .achievementUnlocked,
        .authSignedIn, .authSignedOut, .authAccountDeleted, .syncLinked, .workspaceCreated,
        .studyPlanChanged, .gameStarted, .gameFinished, .gameAbandoned, .feedbackSent, .studyDayPlanDone,
    ]

    /// Mirrors a product log event to PostHog as a `lower_snake_case` event (`word.added` -> `word_added`).
    /// Log properties are enums, integers, booleans and short identifiers by construction, so they carry
    /// no user content. Attribution comes from the identity set in `accountDidChange`. A no-op before setup.
    static func capture(_ event: LogEvent, properties: [LogKey: LogValue]) {
        guard capturedEvents.contains(event) else { return }
        var payload: [String: Any] = [:]
        for (key, value) in properties {
            switch value.storage {
            case .int(let number): payload[key.rawValue] = number
            case .bool(let flag): payload[key.rawValue] = flag
            case .name(let name): payload[key.rawValue] = name
            }
        }
        let name = event.rawValue.replacingOccurrences(of: ".", with: "_")
        PostHogSDK.shared.capture(name, properties: payload)
    }

    private static func value(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }
}
