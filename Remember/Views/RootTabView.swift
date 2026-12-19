import SwiftUI

/// Shows the tabs once a workspace exists. Before that: a waiting state while the session is restored
/// or the first pull runs, and the first-launch wizard when the install really has no workspace.
struct RootTabView: View {
    @Environment(WorkspaceStore.self) private var workspaces
    @Environment(AuthStore.self) private var auth
    @Environment(SyncStore.self) private var sync
    @State private var selectedTab = RootTab.today
    @State private var showScanner = false
    /// One timer for loading and waiting together (not restarted between them).
    @State private var timedOut = false
    @State private var timerStarted = false
    /// Set once the wizard has shown; it stays until a workspace exists.
    @State private var setupShown = false

    private var authState: WorkspaceGate.Auth {
        switch auth.state {
        case .unknown: .unknown
        case .signedOut: .signedOut
        case .signedIn: .signedIn
        }
    }

    private var phase: WorkspaceGatePhase {
        let authState = authState
        return WorkspaceGate.phase(
            hasActiveWorkspace: workspaces.activeID != nil, auth: authState,
            syncAvailable: sync.isAvailable, linkedToCurrentAccount: sync.isLinkedToCurrentAccount,
            workspacePullFinished: sync.workspacePullFinished, syncFailed: sync.status == .failed,
            timedOut: timedOut, setupShown: setupShown)
    }

    var body: some View {
        let phase = phase
        Group {
            if phase == .ready {
                tabs
            } else {
                Color.appBackground
                    .ignoresSafeArea()
                    .overlay { if phase.isWaiting { loading } }
            }
        }
        .task(id: phase.isWaiting) {
            guard phase.isWaiting, !timerStarted else { return }
            timerStarted = true
            try? await Task.sleep(for: WorkspaceGate.timeout)
            if !Task.isCancelled { timedOut = true }
        }
        .fullScreenCover(isPresented: Binding(get: { phase == .needsSetup }, set: { _ in })) {
            // Rebuilt as 3 steps if the cover stays up after a sign-in (sync unavailable or mismatch).
            WorkspaceWizardView(presentation: .firstLaunch, offersSignIn: !auth.isSignedIn)
                .id(auth.isSignedIn)
        }
        .onChange(of: authState) { previous, current in
            // A sign-in from the wizard: show the loading gate while the account's first pull runs.
            if WorkspaceGate.restartsWaitAfterSignIn(from: previous, to: current, phase: phase) {
                setupShown = false
                timedOut = false
                timerStarted = false
            }
        }
        .onChange(of: phase == .needsSetup, initial: true) { _, needsSetup in
            if needsSetup { setupShown = true }
        }
    }

    private var loading: some View {
        VStack(spacing: AppSpacing.s) {
            ProgressView()
            Text("Loading dictionary…")
                .font(.subheadline)
                .foregroundStyle(Color.subtleText)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("workspaceLoading")
    }

    private func openScanner(from entry: EntryPoint) {
        AppLog.shared.log(.scanOpened, [.entryPoint: .name(entry)])
        showScanner = true
    }

    private var tabs: some View {
        TabView(selection: $selectedTab) {
            TodayView(openScanner: { openScanner(from: .today) })
                .logsScreen(.today)
                .tabItem { Label("Today", systemImage: "sun.max") }
                .tag(RootTab.today)

            WordListView(openScanner: { openScanner(from: .dictionary) }, openToday: { selectedTab = .today })
                .logsScreen(.dictionary)
                .tabItem { Label("Dictionary", systemImage: "character.book.closed") }
                .tag(RootTab.dictionary)
        }
        .scanFlow(isPresented: $showScanner)
        .tint(.appAccentStrong)
        .background { AchievementTracker() }
        .background { WordSavedHaptic() }
        .achievementBanner()
        .modifier(AppleTranslationHost())
    }
}

private enum RootTab: Hashable {
    case today, dictionary
}

#Preview {
    let resources = AppResources.preview
    RootTabView()
        .modelContainer(resources.container)
        .environment(resources.workspaces)
        .environment(resources.folders)
        .environment(resources.vocabulary)
        .environment(resources.catalog)
        .environment(resources.dailyStudy)
        .environment(resources.achievements)
        .environment(resources.games)
        .environment(resources.auth)
        .environment(resources.sync)
        .environment(QuickActionStore())
}
