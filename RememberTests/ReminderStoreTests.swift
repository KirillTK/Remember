import XCTest
import UserNotifications
@testable import Remember

@MainActor
final class ReminderStoreTests: XCTestCase {
    private let suite = "ReminderStoreTests"
    private var defaults: UserDefaults!
    private var calendar = Calendar(identifier: .gregorian)

    override func setUp() {
        super.setUp()
        UserDefaults().removePersistentDomain(forName: suite)
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: suite)
        super.tearDown()
    }

    private func makeStore(_ center: FakeNotificationCenter, notifications: NotificationCenter = NotificationCenter())
        -> ReminderStore {
        ReminderStore(service: ReminderService(center: center, defaults: defaults, calendar: calendar),
                      calendar: calendar, notificationCenter: notifications)
    }

    func testEnablingAsksOnceAndPersists() async {
        let center = FakeNotificationCenter(status: .notDetermined)
        let store = makeStore(center)
        let granted = await store.update(ReminderSettings(enabled: true, minutes: 9 * 60), source: .account)
        XCTAssertTrue(granted)
        XCTAssertEqual(center.requests, 1)
        _ = await store.update(ReminderSettings(enabled: true, minutes: 10 * 60), source: .account)
        XCTAssertEqual(center.requests, 1, "asked once")
        XCTAssertEqual(makeStore(center).settings, ReminderSettings(enabled: true, minutes: 600))
        XCTAssertEqual(center.pending.count, 30)
    }

    func testTogglingRemindersLogsOnlyWhenTheFlagFlips() async {
        let previous = AppLog.shared
        let spy = AppLogSpy()
        AppLog.shared = spy
        defer { AppLog.shared = previous }
        let store = makeStore(FakeNotificationCenter(status: .notDetermined))
        _ = await store.update(ReminderSettings(enabled: true, minutes: 540), source: .wizard)
        _ = await store.update(ReminderSettings(enabled: true, minutes: 600), source: .account)
        _ = await store.update(ReminderSettings(enabled: false, minutes: 600), source: .account)
        XCTAssertEqual(spy.entries.filter { $0.event == .remindersToggled }.map(\.properties), [
            [.enabled: .bool(true), .source: .name("wizard")],
            [.enabled: .bool(false), .source: .name("account")],
        ])
    }

    func testDeniedAndDisabled() async {
        let center = FakeNotificationCenter(status: .notDetermined)
        center.grantsRequest = false
        let store = makeStore(center)
        let granted = await store.update(ReminderSettings(enabled: true, minutes: 600), source: .account)
        XCTAssertFalse(granted)
        XCTAssertTrue(store.isDenied)
        XCTAssertTrue(center.pending.isEmpty)
        let off = await store.update(ReminderSettings(enabled: false, minutes: 600), source: .account)
        XCTAssertTrue(off, "off never needs permission")
        XCTAssertFalse(store.isDenied)
    }

    func testColdLaunchUsesPersistedDoneDay() async {
        let now = Date.now
        let minutes = 23 * 60 + 59
        let first = FakeNotificationCenter(status: .authorized)
        let seed = ReminderService(center: first, defaults: defaults, calendar: calendar)
        seed.settings = ReminderSettings(enabled: true, minutes: minutes)
        seed.doneDay = calendar.startOfDay(for: now)
        let skipping = FakeNotificationCenter(status: .authorized)
        await makeStore(skipping).refresh()
        let day = calendar.component(.day, from: now)
        let todayTrigger = skipping.pending["studyReminder.0"]?.trigger as? UNCalendarNotificationTrigger
        XCTAssertNotEqual(todayTrigger?.dateComponents.day, day, "today is skipped after a cold launch")

        seed.doneDay = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: now))
        let including = FakeNotificationCenter(status: .authorized)
        await makeStore(including).refresh()
        let trigger = including.pending["studyReminder.0"]?.trigger as? UNCalendarNotificationTrigger
        let nowParts = calendar.dateComponents([.hour, .minute], from: now)
        let ahead = (nowParts.hour! * 60 + nowParts.minute!) < minutes
        XCTAssertEqual(trigger?.dateComponents.day == day, ahead, "yesterday's done day keeps today")
    }

    func testPlanNoLongerDoneClearsTodayOnly() async {
        let center = FakeNotificationCenter(status: .authorized)
        let service = ReminderService(center: center, defaults: defaults, calendar: calendar)
        let store = makeStore(center)
        await store.markPlanDone(true)
        XCTAssertEqual(service.doneDay, calendar.startOfDay(for: .now))
        await store.markPlanDone(false)
        XCTAssertNil(service.doneDay)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: .now))
        service.doneDay = yesterday
        await store.markPlanDone(false)
        XCTAssertEqual(service.doneDay, yesterday, "an older done day stays")
    }

    func testDayAndTimeZoneChangesReschedule() async {
        let center = FakeNotificationCenter(status: .authorized)
        let notifications = NotificationCenter()
        let store = makeStore(center, notifications: notifications)
        _ = store
        for name in [Notification.Name.NSCalendarDayChanged, .NSSystemTimeZoneDidChange] {
            let before = center.removed.count
            notifications.post(name: name, object: nil)
            for _ in 0..<50 where center.removed.count == before { try? await Task.sleep(for: .milliseconds(20)) }
            XCTAssertEqual(center.removed.count, before + 1, "\(name.rawValue) reschedules")
        }
    }
}
