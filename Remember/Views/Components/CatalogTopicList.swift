import SwiftUI

/// The catalog topics as one card of selectable rows. Account mode starts with an "All topics" row
/// (selected when nothing is chosen) and shows progress ("2 of 5 in dictionary"); wizard mode shows
/// the entry count of each topic. A tap calls `toggle` with the topic, or nil for "All topics".
struct CatalogTopicList: View {
    enum Mode { case account, wizard }

    let mode: Mode
    let summaries: [CatalogStore.TopicSummary]
    let selection: Set<WordCategory>
    let toggle: (WordCategory?) -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .body) private var tile: CGFloat = 40

    var body: some View {
        VStack(spacing: 0) {
            if mode == .account {
                row(symbol: WordCategory.other.catalogSymbol, title: String(localized: "All topics"),
                    subtitle: String(localized: "by frequency"), isSelected: selection.isEmpty,
                    identifier: "catalogTopic-all") { toggle(nil) }
            }
            ForEach(summaries) { summary in
                if mode == .account || summary.id != summaries.first?.id { divider }
                row(symbol: summary.topic.catalogSymbol, title: summary.topic.title,
                    subtitle: subtitle(summary), isSelected: selection.contains(summary.topic),
                    identifier: "catalogTopic-\(summary.topic.stableID)") { toggle(summary.topic) }
            }
        }
        .cardStyle(cornerRadius: AppRadius.card)
        .sensoryFeedback(.selection, trigger: selection)
    }

    private func subtitle(_ summary: CatalogStore.TopicSummary) -> String {
        switch mode {
        case .account:
            summary.met > 0
                ? String(localized: "\(summary.met) of \(summary.total) in dictionary")
                : String(localized: "\(summary.met) of \(summary.total)")
        case .wizard:
            WorkspaceLabels.wordCount(summary.total)
        }
    }

    private var divider: some View {
        Rectangle()
            .fill(Color.appBorder)
            .frame(height: 1)
            .padding(.leading, dynamicTypeSize.isAccessibilitySize ? 0 : AppSpacing.m + tile + AppSpacing.s)
            .accessibilityHidden(true)
    }

    private func row(symbol: String, title: String, subtitle: String, isSelected: Bool, identifier: String,
                     action: @escaping () -> Void) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: AppSpacing.xs))
            : AnyLayout(HStackLayout(spacing: AppSpacing.s))
        return Button(action: action) {
            HStack(spacing: AppSpacing.s) {
                layout {
                    IconTile(symbol, size: tile, font: .body)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .font(.body.weight(.semibold))
                            .foregroundStyle(Color.appInk)
                        Text(subtitle)
                            .font(.footnote)
                            .monospacedDigit()
                            .foregroundStyle(Color.subtleText)
                    }
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: AppSpacing.xs)
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.body.bold())
                        .foregroundStyle(Color.appAccentStrong)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, AppSpacing.m)
            .padding(.vertical, AppSpacing.xs)
            .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(title + ", " + subtitle)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier(identifier)
    }
}
