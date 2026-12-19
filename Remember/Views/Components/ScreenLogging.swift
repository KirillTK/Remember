import SwiftUI

extension View {
    /// Logs `screen.viewed` on every appearance (tab switch, sheet opening, or returning from a pushed screen;
    /// the over-count on return is accepted), not per redraw.
    func logsScreen(_ screen: AppScreen, _ properties: [LogKey: LogValue] = [:]) -> some View {
        onAppear { AppLog.shared.log(.screenViewed, [.screen: .name(screen)].merging(properties) { $1 }) }
    }
}
