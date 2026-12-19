import Foundation
import Observation
import UserNotifications

/// Reminder settings and notification permission for the views; all scheduling goes through `ReminderService`.
@Observable @MainActor
final class ReminderStore {
    /// Where a reminders change came from (log value).
    enum ReminderChangeSource: String {
        case wizard, account
    }

    private(set) var settings: ReminderSettings
    private(set) var authorization: UNAuthorizationStatus = .notDetermined
    @ObservationIgnored private let service: ReminderService
    @ObservationIgnored private let calendar: Calendar

    init(service: ReminderService, calendar: Calendar = .autoupdatingCurrent,
         notificationCenter: NotificationCenter = .default) {
        self.service = service
        self.calendar = calendar
        settings = service.settings
        for name in [Notification.Name.NSCalendarDayChanged, .NSSystemTimeZoneDidChange] {
            // The store lives as long as the app, so the observers are never removed.
            notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in await self?.refresh() }
            }
        }
    }

    /// True when reminders are on but iOS notifications are denied.
    var isDenied: Bool { settings.enabled && authorization == .denied }

    /// Saves, asks for permission when reminders are on, reschedules. Returns whether notifications are allowed.
    @discardableResult
    func update(_ new: ReminderSettings, source: ReminderChangeSource) async -> Bool {
        let wasEnabled = settings.enabled
        settings = new
        service.settings = new
        if new.enabled != wasEnabled {
            AppLog.shared.log(.remindersToggled, [.enabled: .bool(new.enabled), .source: .name(source)])
        }
        let granted = new.enabled ? await service.requestPermissionIfNeeded() : true
        await refresh()
        return granted
    }

    func refresh() async {
        authorization = await service.authorizationStatus()
        await service.reschedule()
    }

    func markPlanDone(_ done: Bool) async {
        let today = calendar.startOfDay(for: .now)
        if done {
            service.doneDay = today
        } else if service.doneDay == today {
            // The plan grew again today (a new word, a new folder): today's reminder is back.
            service.doneDay = nil
        }
        await refresh()
    }
}
