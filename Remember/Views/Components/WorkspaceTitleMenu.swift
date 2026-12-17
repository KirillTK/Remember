import SwiftUI
import SwiftData

/// Large title with the workspace menu (“🇵🇱 Polish” plus the system chevron): switches the active
/// workspace, adds a language and opens the “Languages” sheet. Owns the wizard and manager presentation.
private struct WorkspaceTitleMenu: ViewModifier {
    /// All stored words; counts are grouped by workspace here.
    let words: [Word]

    @Environment(WorkspaceStore.self) private var workspaces
    @Environment(PremiumStore.self) private var premium
    @Query private var storedWorkspaces: [Workspace]
    @State private var paywall: PremiumFeature?
    @State private var showNewLanguage = false
    @State private var showManager = false

    private var title: String {
        workspaces.active.map { WorkspaceLabels.title(of: $0, among: workspaces.options) } ?? String(localized: "Dictionary")
    }

    /// Free users with one pair cannot open the wizard, unless a deleted pair can come back.
    private var canAddLanguage: Bool {
        premium.canOpenAddWorkspace(activeCount: workspaces.options.count,
                                    hasDeletedPairs: storedWorkspaces.contains { !$0.isActive })
    }

    func body(content: Content) -> some View {
        let counts = WorkspaceScope.wordCounts(words)
        content
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)  // O1: the large-title menu shows no chevron on iOS 26
            .toolbarTitleMenu {
                Picker("Language", selection: Binding(
                    get: { workspaces.activeID ?? UUID() },
                    set: { workspaces.select(id: $0) }
                )) {
                    ForEach(workspaces.options) { option in
                        // A second Text inside a picker option becomes a second row, so the count shares one Text.
                        Text(verbatim: "\(WorkspaceLabels.menuLabel(of: option))\n\(WorkspaceLabels.wordCount(counts[option.id] ?? 0))")
                            .tag(option.id)
                    }
                }
                .pickerStyle(.inline)
                Divider()
                Button {
                    if canAddLanguage { showNewLanguage = true } else { paywall = .languages }
                } label: {
                    Label("New language…", systemImage: "plus")
                    // The menu renders a second Text as the item's subtitle.
                    if !canAddLanguage { Text("Premium") }
                }
                Button("Manage languages", systemImage: "gearshape") { showManager = true }
            }
            .sheet(isPresented: $showNewLanguage) {
                WorkspaceWizardView(presentation: .sheet)
            }
            .sheet(isPresented: $showManager) {
                WorkspaceManagerView()
            }
            .sheet(item: $paywall) { PaywallView(context: .feature($0)) }
    }
}

extension View {
    /// Replaces the fixed navigation title with the workspace title and its switching menu.
    func workspaceTitleMenu(words: [Word]) -> some View {
        modifier(WorkspaceTitleMenu(words: words))
    }
}
