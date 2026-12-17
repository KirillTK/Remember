import XCTest
import UserNotifications
@testable import Remember

final class FakeNotificationCenter: NotificationCenterClient {
    var status: UNAuthorizationStatus
    var grantsRequest = true
    private(set) var requests = 0
    private(set) var pending: [String: UNNotificationRequest] = [:]
    private(set) var removed: [[String]] = []
    private(set) var log: [String] = []
    var addDelay: Duration?

    init(status: UNAuthorizationStatus) { self.status = status }

    func authorizationStatus() async -> UNAuthorizationStatus { status }

    func requestAuthorization(options: UNAuthorizationOptions) async throws -> Bool {
        requests += 1
        status = grantsRequest ? .authorized : .denied
        return grantsRequest
    }

    func add(_ request: UNNotificationRequest) async throws {
        if let addDelay { try? await Task.sleep(for: addDelay) }
        log.append("add")
        pending[request.identifier] = request
    }

    func removePendingNotificationRequests(withIdentifiers identifiers: [String]) {
        log.append("remove")
        removed.append(identifiers)
        identifiers.forEach { pending[$0] = nil }
    }
}

@MainActor
final class ReminderServiceTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Warsaw")!
        return calendar
    }()
    private let suite = "ReminderServiceTests"

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12, _ min: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    private func makeService(_ center: FakeNotificationCenter) -> ReminderService {
        UserDefaults().removePersistentDomain(forName: suite)
        return ReminderService(center: center, defaults: UserDefaults(suiteName: suite)!, calendar: calendar)
    }

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: suite)
        super.tearDown()
    }

    func testTriggerComponentsStartToday() {
        let settings = ReminderSettings(enabled: true, minutes: 20 * 60)
        let parts = ReminderService.triggerComponents(settings: settings, now: date(2027, 1, 10), calendar: calendar,
                                                      skipToday: false)
        XCTAssertEqual(parts.count, 30)
        XCTAssertEqual(parts.first?.day, 10)
        XCTAssertTrue(parts.allSatisfy { $0.hour == 20 && $0.minute == 0 })
        XCTAssertEqual(Set(parts.map { "\($0.month!)-\($0.day!)" }).count, 30)
        XCTAssertEqual(parts[22].month, 2, "consecutive days roll into the next month")
        XCTAssertEqual(parts[22].day, 1)
    }

    func testTodaySkippedWhenPassedOrDone() {
        let settings = ReminderSettings(enabled: true, minutes: 20 * 60)
        let passed = ReminderService.triggerComponents(settings: settings, now: date(2027, 1, 10, 20, 30),
                                                       calendar: calendar, skipToday: false)
        XCTAssertEqual(passed.first?.day, 11)
        XCTAssertEqual(passed.count, 30)
        let done = ReminderService.triggerComponents(settings: settings, now: date(2027, 1, 10, 9), calendar: calendar,
                                                     skipToday: true)
        XCTAssertEqual(done.first?.day, 11)
        XCTAssertEqual(done.count, 30)
    }

    func testDaylightSavingKeepsChosenTime() {
        let settings = ReminderSettings(enabled: true, minutes: 20 * 60)
        for start in [date(2027, 3, 20), date(2027, 10, 20)] {
            let parts = ReminderService.triggerComponents(settings: settings, now: start, calendar: calendar,
                                                          skipToday: false)
            XCTAssertEqual(parts.count, 30)
            XCTAssertTrue(parts.allSatisfy { $0.hour == 20 && $0.minute == 0 })
            XCTAssertEqual(Set(parts.map { "\($0.month!)-\($0.day!)" }).count, 30)
        }
        let skipped = ReminderService.triggerComponents(settings: ReminderSettings(enabled: true, minutes: 150),
                                                        now: date(2027, 3, 20), calendar: calendar, skipToday: false)
        let gapDay = skipped.first { $0.month == 3 && $0.day == 28 }
        XCTAssertEqual(gapDay?.hour, 2)
        XCTAssertEqual(gapDay?.minute, 30)
        XCTAssertEqual(Set(skipped.map { "\($0.month!)-\($0.day!)" }).count, 30)
    }

    func testRescheduleAddsAllWhenEnabledAndAuthorized() async {
        let center = FakeNotificationCenter(status: .authorized)
        let service = makeService(center)
        service.settings = ReminderSettings(enabled: true, minutes: 20 * 60)
        await service.reschedule(now: date(2027, 1, 10))
        XCTAssertEqual(center.removed.first, ReminderService.identifiers, "removes ours first")
        XCTAssertEqual(center.log.first, "remove")
        XCTAssertEqual(Set(center.pending.keys), Set(ReminderService.identifiers))
        let again = Set(center.pending.keys)
        await service.reschedule(now: date(2027, 1, 10))
        XCTAssertEqual(Set(center.pending.keys), again, "running twice gives the same set")
    }

    func testRescheduleAddsNothingWhenDisabledOrDenied() async {
        let center = FakeNotificationCenter(status: .authorized)
        let service = makeService(center)
        await service.reschedule(now: date(2027, 1, 10))
        XCTAssertTrue(center.pending.isEmpty, "disabled")
        service.settings = ReminderSettings(enabled: true, minutes: 20 * 60)
        await service.reschedule(now: date(2027, 1, 10))
        XCTAssertEqual(center.pending.count, 30)
        center.status = .denied
        await service.reschedule(now: date(2027, 1, 10))
        XCTAssertTrue(center.pending.isEmpty, "denied clears what was pending")
    }

    func testDoneDayDropsTodayFromPending() async {
        let center = FakeNotificationCenter(status: .authorized)
        let service = makeService(center)
        service.settings = ReminderSettings(enabled: true, minutes: 20 * 60)
        service.doneDay = calendar.startOfDay(for: date(2027, 1, 10))
        await service.reschedule(now: date(2027, 1, 10, 9))
        let first = center.pending["studyReminder.0"]?.trigger as? UNCalendarNotificationTrigger
        XCTAssertEqual(first?.dateComponents.day, 11)
    }

    func testOverlappingReschedulesDoNotInterleave() async {
        let center = FakeNotificationCenter(status: .authorized)
        center.addDelay = .milliseconds(1)
        let service = makeService(center)
        service.settings = ReminderSettings(enabled: true, minutes: 20 * 60)
        let now = date(2027, 1, 10)
        async let first: Void = service.reschedule(now: now)
        async let second: Void = service.reschedule(now: now)
        _ = await (first, second)
        XCTAssertEqual(center.log.filter { $0 == "remove" }.count, 2)
        XCTAssertEqual(center.log.firstIndex(of: "remove"), 0)
        XCTAssertEqual(center.log.lastIndex(of: "remove"), 31, "the second run starts after the first added all 30")
        XCTAssertEqual(center.pending.count, 30)
    }

    func testSettingsPersist() {
        let service = makeService(FakeNotificationCenter(status: .authorized))
        XCTAssertEqual(service.settings, ReminderSettings(enabled: false, minutes: 20 * 60), "off by default")
        service.settings = ReminderSettings(enabled: true, minutes: 7 * 60 + 5)
        let other = ReminderService(center: FakeNotificationCenter(status: .authorized),
                                    defaults: UserDefaults(suiteName: suite)!, calendar: calendar)
        XCTAssertEqual(other.settings, ReminderSettings(enabled: true, minutes: 425))
    }
}
