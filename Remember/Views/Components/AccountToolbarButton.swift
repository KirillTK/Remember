import SwiftUI

/// The trailing "Account" toolbar button and the Account sheet it opens (Today and Dictionary).
private struct AccountToolbarButton: ViewModifier {
    @Environment(AuthStore.self) private var auth
    @State private var showAccount = false

    func body(content: Content) -> some View {
        content
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showAccount = true } label: {
                        AsyncImage(url: auth.account?.avatarURL) { image in
                            image.resizable().scaledToFill().frame(width: 28, height: 28).clipShape(Circle())
                        } placeholder: {
                            Image(systemName: "person.crop.circle")
                        }
                    }
                    .accessibilityLabel("Account")
                    .tint(Color.appAccentText)
                        .accessibilityIdentifier("accountButton")
                }
            }
            .sheet(isPresented: $showAccount) { AccountView().reportsModal() }
    }
}

extension View {
    func accountToolbarButton() -> some View { modifier(AccountToolbarButton()) }
}
