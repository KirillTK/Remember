import Foundation
import Observation

/// The quick action the user launched the app with, kept until the screen that handles it consumes it
/// (the tabs may not exist yet while the session is restored or the first-launch wizard is shown).
@MainActor
@Observable
final class QuickActionStore {
    private(set) var pending: QuickAction?

    /// Returns false for a shortcut type this build does not know.
    @discardableResult
    func handle(shortcutType: String) -> Bool {
        guard let action = QuickAction(shortcutType: shortcutType) else { return false }
        pending = action
        return true
    }

    /// Whether the root scan host should open the scanner now (taken once the tabs exist, over whichever
    /// tab is showing). Drops the action while something is presented: a sheet with a draft or an alert
    /// keeps the app coming forward without interruption, as a full-screen cover cannot open over it anyway.
    func takeScanRequest(isPresenting: Bool) -> Bool {
        guard pending == .scanText else { return false }
        pending = nil
        guard !isPresenting else { return false }
        AppLog.shared.log(.scanOpened, [.entryPoint: .name(EntryPoint.quickAction)])
        return true
    }
}
