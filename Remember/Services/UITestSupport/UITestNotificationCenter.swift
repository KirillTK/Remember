#if DEBUG
import UserNotifications

/// In-memory notification center for UI tests: the status comes from the launch configuration, no system alert.
final class UITestNotificationCenter: NotificationCenterClient {
    private var status: UNAuthorizationStatus
    private(set) var pending: [String: UNNotificationRequest] = [:]

    init(_ notifications: UITestNotifications) {
        status = notifications == .granted ? .authorized : .denied
    }

    func authorizationStatus() async -> UNAuthorizationStatus { status }

    func requestAuthorization(options: UNAuthorizationOptions) async throws -> Bool { status == .authorized }

    func add(_ request: UNNotificationRequest) async throws { pending[request.identifier] = request }

    func removePendingNotificationRequests(withIdentifiers identifiers: [String]) {
        identifiers.forEach { pending[$0] = nil }
    }
}
#endif
