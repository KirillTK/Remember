import SwiftUI

extension CatalogSetSummary {
    /// "3 of 6 in dictionary, 1 known, 2 learning": the VoiceOver value of rows, tiles and the header.
    var accessibilityValueText: String {
        String(localized: "\(met) of \(total) in dictionary, \(known) known, \(learning) learning")
    }

    /// The three-segment knowledge bar of the set (known / learning / not met).
    var barSegments: [ProgressSegmentsBar.Segment] {
        ProgressSegmentsBar.Segment.knowledge(learned: known, learning: learning, new: new)
    }
}

/// One set in the folder sheet and the sets list: topic tile, title, "3 of 6 in dictionary", a thin
/// knowledge bar and a chevron. The caller passes the action (a push) and the identifier.
struct CatalogSetRow: View {
    let summary: CatalogSetSummary
    let identifier: String
    let action: () -> Void

    var body: some View {
        Button(action: action) { CatalogSetRowLabel(summary: summary) }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(summary.set.topic.title)
            .accessibilityValue(summary.accessibilityValueText)
            .accessibilityHint("Open the set")
            .accessibilityIdentifier(identifier)
    }
}

/// The visible content of a set row; also used inside `NavigationLink`s of the sets list.
struct CatalogSetRowLabel: View {
    let summary: CatalogSetSummary

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .body) private var tile: CGFloat = 32

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: AppSpacing.xs))
            : AnyLayout(HStackLayout(alignment: .center, spacing: AppSpacing.s))
        layout {
            IconTile(summary.set.topic.catalogSymbol, size: tile, font: .body)
            VStack(alignment: .leading, spacing: AppSpacing.xxs) {
                Text(verbatim: summary.set.topic.title)
                    .font(.body)
                    .foregroundStyle(Color.appInk)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Text("\(summary.met) of \(summary.total) in dictionary")
                    .font(.footnote)
                    .monospacedDigit()
                    .foregroundStyle(Color.subtleText)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                ProgressSegmentsBar(segments: summary.barSegments, height: 4)
            }
            if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 0) }
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.subtleText)
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
    }
}
