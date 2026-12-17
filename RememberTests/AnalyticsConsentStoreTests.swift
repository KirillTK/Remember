import XCTest
@testable import Remember

@MainActor
final class AnalyticsConsentStoreTests: XCTestCase {
    private func withDefaults(_ body: (UserDefaults) -> Void) {
        let name = "AnalyticsConsentStoreTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        body(defaults)
    }

    func testFreshInstallIsOnAndTellsTheSink() {
        withDefaults { defaults in
            let sink = FakeAnalyticsSink()
            let store = AnalyticsConsentStore(defaults: defaults, sink: sink)
            XCTAssertTrue(store.isEnabled)
            XCTAssertEqual(sink.enabledCalls, [true])
        }
    }

    func testSwitchingOffPersistsAndSurvivesARelaunch() {
        withDefaults { defaults in
            let sink = FakeAnalyticsSink()
            let store = AnalyticsConsentStore(defaults: defaults, sink: sink)
            store.isEnabled = false
            XCTAssertEqual(defaults.object(forKey: AnalyticsConsentStore.defaultsKey) as? Bool, false)
            XCTAssertEqual(sink.enabledCalls, [true, false])
            let relaunched = FakeAnalyticsSink()
            XCTAssertFalse(AnalyticsConsentStore(defaults: defaults, sink: relaunched).isEnabled)
            XCTAssertEqual(relaunched.enabledCalls, [false])
        }
    }
}
