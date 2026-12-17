import Foundation
import Observation

/// The "Share anonymous usage statistics" choice (default on), persisted in UserDefaults and pushed to the
/// analytics sink immediately.
@MainActor
@Observable
final class AnalyticsConsentStore {
    static let defaultsKey = "analytics.enabled"

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let sink: (any ProductAnalyticsSink)?

    var isEnabled: Bool {
        didSet {
            defaults.set(isEnabled, forKey: Self.defaultsKey)
            sink?.setEnabled(isEnabled)
        }
    }

    init(defaults: UserDefaults, sink: (any ProductAnalyticsSink)?) {
        self.defaults = defaults
        self.sink = sink
        isEnabled = defaults.object(forKey: Self.defaultsKey) as? Bool ?? true
        sink?.setEnabled(isEnabled)
    }
}
