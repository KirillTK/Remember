import SwiftUI

/// The floating pair at the bottom trailing edge of both tabs: an icon-only scan button and the "+" add button.
struct FloatingActionButtons: View {
    enum Screen { case today, dictionary }

    let screen: Screen
    let onScan: () -> Void
    let onAdd: () -> Void
    @Environment(PremiumStore.self) private var premium
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .title2) private var fabScaled: CGFloat = 56

    private var fabSize: CGFloat { min(fabScaled, 72) }
    private var scanID: String { screen == .today ? "todayScanButton" : "scanButton" }
    private var addID: String { screen == .today ? "todayAddWordButton" : "addWordButton" }

    /// Icon only, or the icon with "Scan" and "N of 5 left" once few free scans remain.
    @ViewBuilder
    private func scanLabel(_ caption: (left: Int, total: Int)?) -> some View {
        let icon = Image(systemName: "text.viewfinder")
            .font(.title2)
            .fontWeight(.medium)
            .foregroundStyle(Color.appInk)
        // At accessibility sizes the caption would clip: icon only (the VoiceOver value keeps the count).
        if let caption, !dynamicTypeSize.isAccessibilitySize {
            HStack(spacing: AppSpacing.xs) {
                icon
                VStack(alignment: .leading, spacing: 0) {
                    Text("Scan")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(Color.appInk)
                    Text("\(caption.left) of \(caption.total) left")
                        .font(.caption2.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(Color.subtleText)
                }
            }
            .padding(.horizontal, AppSpacing.s)
            .frame(minHeight: fabSize - 4)
            .fixedSize()
        } else {
            icon.frame(width: fabSize - 4, height: fabSize - 4)
        }
    }

    var body: some View {
        HStack(alignment: .center, spacing: AppSpacing.s) {
            let caption = premium.scanCaption(now: .now)
            Button(action: onScan) {
                scanLabel(caption)
                    .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: AppRadius.button, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: AppRadius.button, style: .continuous)
                            .strokeBorder(Color.appCardEdge, lineWidth: 1)
                    }
                    .shadow(color: .black.opacity(0.12), radius: 8, y: 4)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Scan text")
            .accessibilityValue(caption.map { Text("\($0.left) of \($0.total) scans left today") } ?? Text(verbatim: ""))
            .accessibilityIdentifier(scanID)
            Button(action: onAdd) {
                Image(systemName: "plus")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(Color.appOnAccent)
                    .frame(width: fabSize, height: fabSize)
                    .background(Color.appAccent, in: RoundedRectangle(cornerRadius: AppRadius.button, style: .continuous))
                    .shadow(color: .black.opacity(0.18), radius: 10, y: 6)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Add word")
            .accessibilityIdentifier(addID)
        }
        .padding(.trailing, AppSpacing.l)
        .padding(.bottom, AppSpacing.m)
        .ignoresSafeArea(.keyboard)
    }
}

extension View {
    /// Overlays the floating scan and add buttons at the bottom trailing edge.
    func floatingActionButtons(_ screen: FloatingActionButtons.Screen, onScan: @escaping () -> Void,
                               onAdd: @escaping () -> Void) -> some View {
        overlay(alignment: .bottomTrailing) {
            FloatingActionButtons(screen: screen, onScan: onScan, onAdd: onAdd)
        }
    }

    /// Bottom scroll margin so the last row scrolls fully clear of the floating buttons. Apply it directly
    /// to the scroll view (List / ScrollView): on an ancestor it would also pad nested horizontal scrollers.
    func floatingActionsBottomMargin() -> some View {
        modifier(FloatingActionsBottomMargin())
    }
}

private struct FloatingActionsBottomMargin: ViewModifier {
    @ScaledMetric(relativeTo: .title2) private var fabScaled: CGFloat = 56

    func body(content: Content) -> some View {
        content.contentMargins(.bottom, min(fabScaled, 72) + AppSpacing.m * 2, for: .scrollContent)
    }
}
