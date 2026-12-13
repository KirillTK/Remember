import SwiftUI

/// Root popup: this iPhone holds words the signed-in account does not own. Import them, or replace
/// them with the account's words (a second alert guards unsynced rows). Attach once, at the app root.
private struct LinkChoicePrompt: ViewModifier {
    @Environment(SyncStore.self) private var sync
    /// Lags the sync flag: sign-in closes the Account sheet, and an alert raised under a sheet is dropped.
    @State private var ready = false

    func body(content: Content) -> some View {
        @Bindable var sync = sync
        let words = sync.linkChoice?.words ?? 0
        content
            .alert(sync.linkChoice?.fromOtherAccount == true
                   ? "This iPhone has another account’s words" : "Import words from this iPhone?",
                   isPresented: Binding(get: { ready && sync.isPresentingLinkChoice },
                                         set: { if !$0 { sync.isPresentingLinkChoice = false } })) {
                Button("Import \(words) words") { sync.confirmLinkToCurrentAccount() }
                    .accessibilityIdentifier("linkChoiceImport")
                Button("Don’t import") { sync.declineImport() }
                    .accessibilityIdentifier("linkChoiceDecline")
            } message: {
                Text("Import adds them to this account. Don’t import replaces them with the account’s words.")
            }
            .task(id: sync.isPresentingLinkChoice) {
                guard sync.isPresentingLinkChoice else { return ready = false }
                try? await Task.sleep(for: .milliseconds(700))
                ready = !Task.isCancelled
            }
            .alert("Delete \(words) words from this iPhone?", isPresented: $sync.isConfirmingDiscard) {
                Button("Delete", role: .destructive) { sync.confirmDiscard() }
                    .accessibilityIdentifier("linkChoiceDelete")
                Button("Cancel", role: .cancel) { sync.cancelDiscard() }
                    .accessibilityIdentifier("linkChoiceCancel")
            } message: {
                Text("They are not saved in any account and cannot be restored.")
            }
    }
}

extension View {
    func linkChoicePrompt() -> some View { modifier(LinkChoicePrompt()) }
}
