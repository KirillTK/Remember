import SwiftUI
import SwiftData

/// The pushed host of the picker flow: snapshots the workspace words, builds the pool, runs
/// `GameRoundView` and swaps in the result. It owns only the tab-bar hiding and the result content; the
/// round view owns the close button and the hidden back button while a round runs.
struct GameScreen: View {
    let kind: GameKind

    private enum Phase {
        case idle
        case playing(UUID)
        case result(GameResult, GameFinish)
        case unplayable(GameSetupError)
    }

    @Environment(GameStore.self) private var games
    @Environment(DailyStudyStore.self) private var dailyStudy
    @Environment(WorkspaceStore.self) private var workspaces
    @Environment(CatalogStore.self) private var catalog
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(FolderLibraryStore.self) private var folders
    @Query private var storedWords: [Word]
    @Query private var storedMemberships: [FolderMembership]

    @State private var phase: Phase = .idle
    @State private var snapshot: [Word] = []
    @State private var pool = GamePool.make(targets: [])
    @State private var config = GameConfig()
    @State private var clock: any GameClock = SystemGameClock()
    @State private var saveError: String?

    var body: some View {
        Group {
            switch phase {
            case .idle:
                Color.appBackground
            case .playing(let id):
                GameRoundView(kind: kind, pool: pool, config: config, clock: clock,
                              onFinish: finish, onClose: close)
                    .id(id)
            case .result(let result, let outcome):
                GameResultView(result: result, finish: outcome, onPlayAgain: start, onOtherGame: { dismiss() })
                    .transition(.opacity)
            case .unplayable(let error):
                GamesEmptyStateView(reason: GameRoundView.reason(error), opensSets: hasSets)
            }
        }
        .animation(reduceMotion ? nil : .smooth(duration: 0.25), value: isResult)
        .background(Color.appBackground)
        .defersSync()
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .errorAlert(title: "Couldn’t save word progress", error: $saveError)
        .onAppear {
            if case .idle = phase { start() }
        }
    }

    private var isResult: Bool {
        if case .result = phase { true } else { false }
    }

    private var hasSets: Bool {
        workspaces.active.map { !catalog.setSummaries(for: $0, storedWords: storedWords).isEmpty } ?? false
    }

    /// Snapshots the words (the pool stays stable during the round) and re-checks playability: words may
    /// have been deleted since the picker was drawn.
    private func start() {
        let words = WorkspaceScope.words(storedWords, workspaceID: workspaces.activeID)
        snapshot = words
        pool = games.pool(for: words, folderID: folders.selectedFolderID, memberships: MembershipIndex(storedMemberships))
        if case .failure(let error) = pool.isPlayable(for: kind) {
            phase = .unplayable(error)
            return
        }
        config = games.config(for: kind)
        clock = games.makeClock()
        games.roundStarted(kind)
        phase = .playing(UUID())
    }

    private func finish(_ result: GameResult) {
        let outcome = games.finish(
            result, poolWords: snapshot, workspaceID: workspaces.activeID ?? WorkspaceID.legacy,
            dayStatus: { dailyStudy.dayStatus(workspaces: workspaces, catalog: catalog, storedWords: storedWords) },
            context: modelContext)
        if outcome.progressSaveFailed { saveError = String(localized: "Couldn’t save word progress") }
        phase = .result(result, outcome)
    }

    private func close(_ abandon: GameAbandon) {
        games.roundAbandoned(abandon)
        dismiss()
    }
}
