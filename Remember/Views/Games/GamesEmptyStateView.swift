import SwiftUI

/// The standard empty state of the games: too few words, or too few different words for one game.
/// `opensSets` adds the way forward when the pair has a catalog (the host stack registers `CatalogRoute`).
struct GamesEmptyStateView: View {
    enum Reason: Equatable {
        case notEnoughWords(have: Int)
        case boardIncomplete
    }

    let reason: Reason
    var opensSets = false

    @ScaledMetric(relativeTo: .title) private var tile: CGFloat = 64

    var body: some View {
        ScrollView {
            VStack(spacing: AppSpacing.s) {
                IconTile("gamecontroller", size: tile, font: .title, radius: AppRadius.card)
                switch reason {
                case .notEnoughWords(let have):
                    Text("Not enough words for games yet")
                        .font(.title3.bold())
                        .multilineTextAlignment(.center)
                    Text("Games need at least \(GameRules.minimumWords) words in your dictionary. Now: \(have).")
                        .foregroundStyle(Color.subtleText)
                        .multilineTextAlignment(.center)
                case .boardIncomplete:
                    Text("Not enough different words for this game yet")
                        .font(.title3.bold())
                        .multilineTextAlignment(.center)
                }
                if opensSets {
                    NavigationLink(value: CatalogRoute.allSets) {
                        Text("Open sets")
                            .font(.body.bold())
                            .frame(minHeight: 44)
                    }
                    .foregroundStyle(Color.appAccentText)
                    .accessibilityIdentifier("gamesOpenSetsButton")
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(AppSpacing.l)
            .frame(maxWidth: .infinity)
            .containerRelativeFrame(.vertical)
        }
        .background(Color.appBackground)
        .foregroundStyle(Color.appInk)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("gamesEmptyState")
    }
}
