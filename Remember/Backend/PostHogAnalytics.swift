import Foundation
import PostHog

/// Anonymous product analytics in PostHog EU. The only file that imports PostHog. The token is a public
/// client key meant to ship in the binary. There is no identify/alias/reset: the SDK's random per-device
/// id is the only identity, and person profiles are off. Created in release builds only.
@MainActor
final class PostHogAnalytics: ProductAnalyticsSink {
    static let projectToken = "phc_qWLWqzXMkk9RqmC8sJz9uDYmsXhjR4j2os95ftgWzG95"
    static let host = "https://eu.i.posthog.com"

    private var isSetUp = false

    /// The first call sets the SDK up (lazily: an opted-out user never sends a lifecycle event at launch).
    /// Always applying opt-in/out afterwards overrides an SDK-stored state that disagrees with our UserDefaults.
    func setEnabled(_ enabled: Bool) {
        if !isSetUp {
            setup(optOut: !enabled)
            isSetUp = true
        }
        if enabled { PostHogSDK.shared.optIn() } else { PostHogSDK.shared.optOut() }
    }

    func capture(_ name: String, properties: [String: LogValue]) {
        guard isSetUp else { return }
        var payload: [String: Any] = [:]
        for (key, value) in properties {
            switch value.storage {
            case .int(let number): payload[key] = number
            case .bool(let flag): payload[key] = flag
            case .name(let text): payload[key] = text
            }
        }
        PostHogSDK.shared.capture(name, properties: payload)
    }

    private func setup(optOut: Bool) {
        let config = PostHogConfig(projectToken: Self.projectToken, host: Self.host)
        config.optOut = optOut
        config.captureApplicationLifecycleEvents = true
        config.captureScreenViews = false
        config.enableSwizzling = false
        config.capturePushNotificationSubscriptions = false
        config.capturePushNotificationOpened = false
        config.captureElementInteractions = false
        config.captureSwiftUIElementInteractions = false
        config.rageClickConfig.enabled = false
        config.sessionReplay = false
        config.surveys = false
        config.errorTrackingConfig.autoCapture = false
        config.preloadFeatureFlags = false
        config.disableGeoIp = false  // country stats; the client IP is discarded by a project setting
        config.setDefaultPersonProperties = false
        config.personProfiles = .never
        PostHogSDK.shared.setup(config)
    }
}
