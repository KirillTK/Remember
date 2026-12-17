import Foundation
import UserNotifications

/// The slice of `UNUserNotificationCenter` the reminders use (faked in tests and UI tests).
protocol NotificationCenterClient: AnyObject {
    func authorizationStatus() async -> UNAuthorizationStatus
    func requestAuthorization(options: UNAuthorizationOptions) async throws -> Bool
    func add(_ request: UNNotificationRequest) async throws
    func removePendingNotificationRequests(withIdentifiers identifiers: [String])
}

extension UNUserNotificationCenter: NotificationCenterClient {
    func authorizationStatus() async -> UNAuthorizationStatus {
        await notificationSettings().authorizationStatus
    }
}

struct ReminderSettings: Equatable {
    var enabled = false
    /// Minutes after local midnight.
    var minutes = 20 * 60
}

/// The only code that talks to the notification center. Every reschedule removes our identifiers and
/// adds them again from the stored settings, so pending requests cannot drift from them.
@MainActor
final class ReminderService {
    static let windowDays = 30
    static let identifiers = (0..<windowDays).map { "studyReminder.\($0)" }
    private static let enabledKey = "reminders.enabled"
    private static let minutesKey = "reminders.minutes"
    private static let doneDayKey = "reminders.doneDay"

    private let center: any NotificationCenterClient
    private let defaults: UserDefaults
    private let calendar: Calendar
    private var last: Task<Void, Never>?

    init(center: any NotificationCenterClient, defaults: UserDefaults = .standard,
         calendar: Calendar = .autoupdatingCurrent) {
        self.center = center
        self.defaults = defaults
        self.calendar = calendar
    }

    var settings: ReminderSettings {
        get {
            ReminderSettings(enabled: defaults.bool(forKey: Self.enabledKey),
                             minutes: min(max(defaults.object(forKey: Self.minutesKey) as? Int ?? ReminderSettings().minutes, 0), 1439))
        }
        set {
            defaults.set(newValue.enabled, forKey: Self.enabledKey)
            defaults.set(newValue.minutes, forKey: Self.minutesKey)
        }
    }

    /// Start of the last day whose plan was done on this device.
    var doneDay: Date? {
        get { defaults.object(forKey: Self.doneDayKey) as? Date }
        set { defaults.set(newValue, forKey: Self.doneDayKey) }
    }

    func authorizationStatus() async -> UNAuthorizationStatus { await center.authorizationStatus() }

    /// True when notifications are allowed; asks once while the status is undetermined.
    func requestPermissionIfNeeded() async -> Bool {
        switch await center.authorizationStatus() {
        case .authorized, .provisional:
            return true
        case .notDetermined:
            let granted = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
            AppLog.shared.log(.remindersPermission, [.granted: .bool(granted)])
            return granted
        default:
            return false
        }
    }

    /// Local-day components of the next `windowDays` reminders. Today counts only while its time is ahead
    /// and the plan is not done; otherwise the window starts tomorrow.
    static func triggerComponents(settings: ReminderSettings, now: Date, calendar: Calendar,
                                  skipToday: Bool) -> [DateComponents] {
        let time = calendar.dateComponents([.hour, .minute], from: now)
        let todayAhead = (time.hour ?? 0) * 60 + (time.minute ?? 0) < settings.minutes
        let first = skipToday || !todayAhead ? 1 : 0
        let today = calendar.startOfDay(for: now)
        return (first..<first + windowDays).compactMap { offset in
            calendar.date(byAdding: .day, value: offset, to: today).map {
                var parts = calendar.dateComponents([.year, .month, .day], from: $0)
                parts.hour = settings.minutes / 60
                parts.minute = settings.minutes % 60
                return parts
            }
        }
    }

    /// Calls are chained, so overlapping ones never interleave their remove/add.
    func reschedule(now: Date = .now) async {
        let previous = last
        let task = Task { @MainActor in
            await previous?.value
            await self.apply(now: now)
        }
        last = task
        await task.value
    }

    private func apply(now: Date) async {
        center.removePendingNotificationRequests(withIdentifiers: Self.identifiers)
        let settings = settings
        let status = await center.authorizationStatus()
        guard settings.enabled, status == .authorized || status == .provisional else {
            AppLog.shared.log(.remindersRescheduled, [.enabled: .bool(false), .count: .int(0)])
            return
        }
        let skipToday = doneDay.map { calendar.isDate($0, inSameDayAs: now) } ?? false
        let days = Self.triggerComponents(settings: settings, now: now, calendar: calendar, skipToday: skipToday)
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Time to practice")
        content.body = String(localized: "A few minutes now keeps your words fresh.")
        content.sound = .default
        var added = 0
        for (identifier, components) in zip(Self.identifiers, days) {
            let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            if (try? await center.add(UNNotificationRequest(identifier: identifier, content: content,
                                                            trigger: trigger))) != nil { added += 1 }
        }
        AppLog.shared.log(.remindersRescheduled, [.enabled: .bool(true), .count: .int(added)])
    }
}
