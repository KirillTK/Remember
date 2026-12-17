import SwiftUI

/// A soft yellow state pill ("Premium", "Active"); the text says the state, never colour alone.
struct SoftPill: View {
    let text: LocalizedStringKey

    init(_ text: LocalizedStringKey) { self.text = text }

    var body: some View {
        Text(text)
            .font(.caption.weight(.heavy))
            .foregroundStyle(Color.appAccentText)
            .padding(.horizontal, AppSpacing.xs)
            .padding(.vertical, AppSpacing.xxs)
            .background(Color.appAccentSoft, in: Capsule())
    }
}
