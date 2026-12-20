import Observation
import SwiftUI

/// Counts the sheets and full-screen covers currently up, so a shared-folder link opened meanwhile
/// waits until the user closes them (`FolderShareStore.shouldPresentPreview`).
@MainActor
@Observable
final class ModalPresence {
    private(set) var count = 0

    func opened() { count += 1 }
    func closed() { count = max(0, count - 1) }
}

private struct ReportsModal: ViewModifier {
    @Environment(ModalPresence.self) private var presence

    func body(content: Content) -> some View {
        content
            .onAppear { presence.opened() }
            .onDisappear { presence.closed() }
    }
}

extension View {
    /// Put on the root content of every sheet and cover (except the shared-folder preview).
    func reportsModal() -> some View { modifier(ReportsModal()) }
}
