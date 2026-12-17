import SwiftUI
import SwiftData

/// The games picker: one card per game with the personal best, or the empty state below the minimum.
struct GamePickerView: View {
    @Environment(GameStore.self) private var games
    @Environment(WorkspaceStore.self) private var workspaces
    @Environment(CatalogStore.self) private var catalog
    @Environment(FolderLibraryStore.self) private var folders
    @Environment(PremiumStore.self) private var premium
    @State private var paywall: PremiumFeature?
    @Query private var storedWords: [Word]
    @Query private var storedMemberships: [FolderMembership]

    var body: some View {
        let words = WorkspaceScope.words(storedWords, workspaceID: workspaces.activeID)
        let pool = games.pool(for: words, folderID: folders.selectedFolderID, memberships: MembershipIndex(storedMemberships))
        Group {
            if pool.count < GameRules.minimumWords {
                GamesEmptyStateView(reason: .notEnoughWords(have: pool.count), opensSets: hasSets)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: AppSpacing.s) {
                        ForEach(GameKind.allCases) { kind in
                            GamePickerCard(kind: kind, record: record(kind),
                                           isPlayable: pool.isPlayable(for: kind).failureReason == nil,
                                           isLocked: !premium.canPlayGames, onLocked: { paywall = .games })
                        }
                    }
                    .padding(AppSpacing.l)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .background(Color.appBackground)
        .foregroundStyle(Color.appInk)
        .navigationTitle("Games")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $paywall) { PaywallView(context: .feature($0)) }
    }

    private var hasSets: Bool {
        workspaces.active.map { !catalog.setSummaries(for: $0, storedWords: storedWords).isEmpty } ?? false
    }

    private func record(_ kind: GameKind) -> GameRecord {
        workspaces.activeID.map { games.record(for: kind, workspaceID: $0) } ?? GameRecord()
    }
}

private extension Result where Success == Void, Failure == GameSetupError {
    var failureReason: GameSetupError? { if case .failure(let error) = self { error } else { nil } }
}

private struct GamePickerCard: View {
    let kind: GameKind
    let record: GameRecord
    let isPlayable: Bool
    let isLocked: Bool
    let onLocked: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .body) private var tile: CGFloat = 48

    private var bestText: String? { record.best.map { GameText.scoreText(kind, $0) } }

    private var valueText: String {
        if isLocked { return String(localized: "Premium required") }
        if !isPlayable { return String(localized: "Not enough different words for this game yet") }
        if let bestText { return String(localized: "Best: \(bestText)") }
        return String(localized: "Not played yet")
    }

    var body: some View {
        let isAX = dynamicTypeSize.isAccessibilitySize
        let layout = isAX
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: AppSpacing.xs))
            : AnyLayout(HStackLayout(alignment: .center, spacing: AppSpacing.s))
        Group {
            if isLocked {
                Button(action: onLocked) { card(layout: layout, isAX: isAX) }
            } else {
                NavigationLink(value: GameRoute.play(kind)) { card(layout: layout, isAX: isAX) }
                    .disabled(!isPlayable)
            }
        }
        .buttonStyle(TileButtonStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(kind.title))
        .accessibilityValue(valueText)
        .accessibilityHint(Text(kind.summary))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("gameCard-\(kind.rawValue)")
    }

    private func card(layout: AnyLayout, isAX: Bool) -> some View {
        layout {
            IconTile(kind.symbol, size: tile, font: .title2)
                .opacity(isPlayable ? 1 : 0.45)
            VStack(alignment: .leading, spacing: AppSpacing.xs) {
                HStack(spacing: AppSpacing.xs) {
                    Text(kind.title).font(.headline).foregroundStyle(Color.appInk)
                        .opacity(isPlayable ? 1 : 0.45)
                    if isLocked {
                        Spacer(minLength: AppSpacing.xs)
                        SoftPill("Premium")
                    }
                }
                Text(kind.summary).font(.subheadline).foregroundStyle(Color.subtleText)
                capsule
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            if !isAX { Spacer(minLength: 0) }
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.subtleText)
                .accessibilityHidden(true)
        }
        .padding(AppSpacing.m)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .cardStyle()
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private var capsule: some View {
        if !isPlayable {
            Text("Not enough different words for this game yet")
                .font(.footnote)
                .foregroundStyle(Color.subtleText)
        } else if let bestText {
            Label(bestText, systemImage: "trophy")
                .font(.footnote.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(Color.appInk)
                .padding(.horizontal, AppSpacing.xs)
                .padding(.vertical, AppSpacing.xxs)
                .background(Color.appSecondarySurface, in: Capsule())
        } else {
            Text("Not played yet")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Color.appInk)
                .padding(.horizontal, AppSpacing.xs)
                .padding(.vertical, AppSpacing.xxs)
                .background(Color.appSecondarySurface, in: Capsule())
        }
    }
}
