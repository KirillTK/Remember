import SwiftUI

/// Marks a practice, game or guided screen as a sync session: change-triggered sync cycles wait
/// until the last such screen disappears (background still syncs).
private struct SyncSessionModifier: ViewModifier {
    @Environment(SyncStore.self) private var sync: SyncStore?
    @State private var token = UUID()

    func body(content: Content) -> some View {
        content
            .onAppear { sync?.sessionDidBegin(token) }
            .onDisappear { sync?.sessionDidEnd(token) }
    }
}

extension View {
    func defersSync() -> some View { modifier(SyncSessionModifier()) }
}
