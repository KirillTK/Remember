import SwiftUI
import SwiftData

struct WordListView: View {
    let openScanner: () -> Void
    let openToday: () -> Void

    @Query(sort: \Word.createdAt, order: .reverse) private var storedWords: [Word]
    private var words: [Word] { WorkspaceScope.words(storedWords, workspaceID: workspaces.activeID) }

    @Query private var storedMemberships: [FolderMembership]
    private var memberships: MembershipIndex { MembershipIndex(storedMemberships) }

    @Environment(WorkspaceStore.self) private var workspaces
    @Environment(FolderLibraryStore.self) private var folderLibrary
    @Environment(VocabularyStore.self) private var vocabulary
    @Environment(CatalogStore.self) private var catalog
    @Environment(FolderShareStore.self) private var shares
    @Environment(AuthStore.self) private var auth
    private var selectedFolderID: UUID? { folderLibrary.selectedFolderID }
    /// Catalog screens pushed on this tab (see `CatalogRoute`).
    @State private var path = NavigationPath()
    @State private var showDeleteFolder = false
    @State private var deletionError: String?
    @State private var folderError: String?
    @State private var selectedCategory: WordCategory?
    @State private var searchText = ""
    @State private var showAddSheet = false
    @State private var showSignInToShare = false

    private var filteredWords: [Word] {
        let query = searchText.lowercased()
        return FolderStore.words(words, in: selectedFolderID, memberships: memberships).filter { word in
            (selectedCategory == nil || word.category == selectedCategory)
                && (query.isEmpty || word.translation.lowercased().contains(query)
                    || word.term.lowercased().contains(query))
        }
    }

    /// A user folder (never an auto set) with at least one word.
    private var canShareSelectedFolder: Bool {
        selectedFolderID != nil && folderLibrary.userOptions.contains { $0.id == selectedFolderID }
            && !FolderStore.words(words, in: selectedFolderID, memberships: memberships).isEmpty
    }

    private var signInToShare: some View {
        NavigationStack {
            VStack(spacing: AppSpacing.m) {
                Text("Sign in to share folders").font(.title3.bold()).foregroundStyle(Color.appInk)
                SignInButtons()
            }
            .padding(AppSpacing.l)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.appBackground)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { showSignInToShare = false }
                }
            }
        }
        .tint(.appAccentText)
        .presentationDetents([.medium])
        .onChange(of: auth.isSignedIn) { _, signedIn in if signedIn { showSignInToShare = false } }
    }

    private var shareButton: some View {
        Button {
            guard auth.isSignedIn else {
                showSignInToShare = true
                return
            }
            guard let workspace = workspaces.context,
                  let name = folderLibrary.options.first(where: { $0.id == selectedFolderID })?.name else { return }
            let folderWords = FolderStore.words(words, in: selectedFolderID, memberships: memberships)
            Task { await shares.share(name: name, workspace: workspace, words: folderWords) }
        } label: {
            if shares.isPublishing {
                ProgressView()
            } else {
                Label("Share folder", systemImage: "square.and.arrow.up")
            }
        }
        .disabled(shares.isPublishing)
        .accessibilityLabel("Share folder")
        .accessibilityIdentifier("shareFolderButton")
    }

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if words.isEmpty {
                    ScrollView {
                        categoryFilters
                        EmptyStateView(icon: "character.book.closed", title: "Your words will be here",
                                       message: "Scan a text with the camera button or add a word with “+”. You learn them on the Today tab.") {
                            Button("Open Today") { openToday() }
                                .font(.body.weight(.bold))
                                .frame(minHeight: 44)
                                .accessibilityIdentifier("openTodayButton")
                        }
                        .frame(maxWidth: .infinity)
                        .containerRelativeFrame(.vertical, alignment: .center)
                    }
                    .floatingActionsBottomMargin()
                } else {
                    List {
                        categoryFilters
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                        if filteredWords.isEmpty {
                            EmptyStateView(icon: "magnifyingglass", title: "No matching words",
                                           message: "Check the selected folder, category and search query.") {
                                Button("Show all words") {
                                    folderLibrary.selectedFolderID = nil
                                    selectedCategory = nil
                                    searchText = ""
                                }
                                .font(.body.weight(.bold))
                                .frame(minHeight: 44)
                            }
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                        }
                        let index = memberships
                        ForEach(filteredWords) { word in
                            WordRow(word: word, folderIDs: word.uuid.map { index.folderIDs(of: $0) } ?? [])
                                .listRowBackground(Color.clear)
                                .listRowInsets(EdgeInsets(top: AppSpacing.xs, leading: AppSpacing.l, bottom: AppSpacing.xs, trailing: AppSpacing.l))
                                .listRowSeparatorTint(Color.appBorder)
                                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                    Button(role: .destructive) {
                                        deleteWord(word)
                                    } label: {
                                        Label("Delete", systemImage: "trash")
                                    }
                                    .tint(.red)
                                }
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                    .floatingActionsBottomMargin()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .searchable(text: $searchText, prompt: "Find a word")
            .catalogDestinations()
            .background(Color.appBackground)
            .foregroundStyle(Color.appInk)
            .floatingActionButtons(.dictionary, onScan: openScanner, onAdd: { showAddSheet = true })
            .workspaceTitleMenu(words: storedWords)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    // A set folder is a system folder: it cannot be deleted.
                    if selectedFolderID != nil, folderLibrary.userOptions.contains(where: { $0.id == selectedFolderID }) {
                        Button("Delete folder", systemImage: "folder.badge.minus") { showDeleteFolder = true }
                    }
                }
                ToolbarItem(placement: .topBarLeading) {
                    if canShareSelectedFolder { shareButton }
                }
            }
            .accountToolbarButton()
            .sensoryFeedback(.selection, trigger: selectedCategory)
            .confirmationDialog("Delete folder “\(folderLibrary.options.first { $0.id == selectedFolderID }?.name ?? "")”? Words stay in the dictionary.", isPresented: $showDeleteFolder, titleVisibility: .visible) {
                Button("Delete folder", role: .destructive) {
                    guard let id = selectedFolderID else { return }
                    do {
                        try folderLibrary.delete(id: id)
                    } catch { folderError = error.localizedDescription }
                }
            }
            .errorAlert(title: "Couldn’t change the folder", error: $folderError)
            .errorAlert(title: "Couldn’t share the folder", error: Binding(get: { shares.shareError },
                                                                            set: { shares.shareError = $0 }))
            .sheet(item: Binding(get: { shares.shareItem }, set: { shares.shareItem = $0 })) { item in
                ActivityView(text: item.text).reportsModal()
            }
            .sheet(isPresented: $showSignInToShare) { signInToShare.reportsModal() }
            .errorAlert(title: "Couldn’t delete the word", error: $deletionError)
            .sheet(isPresented: $showAddSheet) {
                AddWordView(initialFolderID: folderLibrary.userOptions.contains { $0.id == selectedFolderID }
                                ? selectedFolderID : nil, pair: workspaces.pair,
                           inputSide: workspaces.activeInputSide, entryPoint: .dictionary)
                    .reportsModal()
            }
            .onChange(of: workspaces.activeID) {
                // Sheets and filters were built for the previous workspace's pair and folders.
                showAddSheet = false
                path = NavigationPath()
                selectedCategory = nil
                searchText = ""
            }
        }
        .tint(.appAccentText)
    }

    private var categoryFilters: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: AppSpacing.xs) {
                FolderPicker(selectedFolderID: Binding(get: { folderLibrary.selectedFolderID }, set: { folderLibrary.selectedFolderID = $0 }), allowsAll: true, compact: true,
                             sets: workspaces.active.map { catalog.setSummaries(for: $0, storedWords: storedWords) } ?? [],
                             openSet: { path.append(CatalogRoute.set($0)) })
                Rectangle()
                    .fill(Color.appBorder)
                    .frame(width: 1, height: 24)
                    .padding(.horizontal, 4)
                    .accessibilityHidden(true)
                categoryFilter(nil, title: String(localized: "All topics"), count: FolderStore.words(words, in: selectedFolderID, memberships: memberships).count)
                let inFolder = FolderStore.words(words, in: selectedFolderID, memberships: memberships)
                ForEach(WordCategory.allCases) { category in
                    let count = inFolder.filter { $0.category == category }.count
                    if count > 0 || selectedCategory == category {
                        categoryFilter(category, title: category.title, count: count)
                    }
                }
            }
            .padding(.horizontal, AppSpacing.l)
            .padding(.bottom, AppSpacing.xs)
        }
        .accessibilityLabel("Folder and topic filter")
    }

    private func categoryFilter(_ category: WordCategory?, title: String, count: Int) -> some View {
        let isSelected = selectedCategory == category
        return Button {
            selectedCategory = category
        } label: {
            HStack(spacing: 6) {
                Text(title)
                Text(count.formatted())
                    .monospacedDigit()
            }
            .chipStyle(isSelected: isSelected)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: "\(title), words: \(count)"))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func deleteWord(_ word: Word) {
        do {
            try vocabulary.deleteWord(word)
        } catch { deletionError = error.localizedDescription }
    }
}

/// Empty/no-result state: soft-yellow icon tile, title, explanation and an optional text action.
private struct EmptyStateView<Actions: View>: View {
    let icon: String
    let title: LocalizedStringKey
    let message: LocalizedStringKey
    @ViewBuilder var actions: Actions
    @ScaledMetric(relativeTo: .title) private var tile: CGFloat = 64

    var body: some View {
        VStack(spacing: AppSpacing.xs) {
            IconTile(icon, size: tile, font: .title, radius: AppRadius.hero - 4)
                .padding(.bottom, AppSpacing.xxs)
            Text(title)
                .font(.title3.weight(.bold))
                .foregroundStyle(Color.appInk)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(Color.subtleText)
            actions
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, AppSpacing.xl)
        .padding(.top, AppSpacing.xxl)
    }
}

extension EmptyStateView where Actions == EmptyView {
    init(icon: String, title: LocalizedStringKey, message: LocalizedStringKey) {
        self.init(icon: icon, title: title, message: message) { EmptyView() }
    }
}

private struct WordRow: View {
    let word: Word
    let folderIDs: Set<UUID>
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(FolderLibraryStore.self) private var folderLibrary
    @Environment(VocabularyStore.self) private var vocabulary
    @Environment(WorkspaceStore.self) private var workspaces
    @State private var folderError: String?
    @State private var categoryError: String?

    @ScaledMetric(relativeTo: .body) private var iconSize: CGFloat = 44

    private var userFolderIDs: Set<UUID> { folderIDs.intersection(folderLibrary.userOptions.map(\.id)) }

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: AppSpacing.xs) {
                    topicMenu
                    wordText
                    translation
                    HStack(spacing: AppSpacing.xs) {
                        ring
                        PronounceButton(text: word.term, language: workspaces.pair.term)
                    }
                }
            } else {
                HStack(spacing: AppSpacing.s) {
                    topicMenu
                    VStack(alignment: .leading, spacing: 2) {
                        wordText
                        translation
                    }
                    Spacer(minLength: 0)
                    ring
                    PronounceButton(text: word.term, language: workspaces.pair.term)
                }
            }
        }
        .padding(.vertical, 2)
        .contextMenu { rowMenuContent }
        .errorAlert(title: "Couldn’t change the folder", error: $folderError)
        .errorAlert(title: "Couldn’t change the category", error: $categoryError)
    }

    private var wordText: some View {
        Text(word.term)
            .font(.body.weight(.bold))
            .foregroundStyle(Color.appInk)
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var translation: some View {
        Text(word.translation)
            .font(.subheadline)
            .foregroundStyle(Color.subtleText)
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var ring: some View {
        KnowledgeTierBadge(word: word, level: KnowledgeProgressService.tier(for: word))
    }

    private var categoryBinding: Binding<WordCategory> {
        Binding(
            get: { word.category },
            set: { newCategory in
                do { try vocabulary.setCategory(newCategory, for: word) }
                catch { categoryError = error.localizedDescription }
            }
        )
    }

    private var topicMenu: some View {
        Menu { rowMenuContent } label: {
            Image(systemName: word.category.symbol)
                .font(.body)
                .fontWeight(.medium)
                .foregroundStyle(Color.subtleText)
                .frame(width: iconSize, height: iconSize)
                .contentShape(Rectangle())
        }
        .accessibilityIdentifier("wordTopicMenu-\(word.term)")
        .accessibilityLabel(userFolderIDs.isEmpty
                            ? String(localized: "\(word.term): topic \(word.category.title)")
                            : String(localized: "\(word.term): topic \(word.category.title), in folders"))
        .accessibilityHint("Change topic or folders")
    }

    @ViewBuilder
    private var rowMenuContent: some View {
        Picker("Category", selection: categoryBinding) {
            ForEach(WordCategory.allCases) { category in
                Text(category.title).tag(category)
            }
        }
        // Only user folders: set folders are filled by the catalog and never edited by hand.
        let userFolders = folderLibrary.userOptions
        if !userFolders.isEmpty {
            Section {
                ForEach(userFolders) { folder in
                    let included = userFolderIDs.contains(folder.id)
                    Button {
                        do {
                            try vocabulary.setMembership(of: word, folderID: folder.id, included: !included)
                        } catch { folderError = error.localizedDescription }
                    } label: {
                        Label(folder.name, systemImage: included ? "checkmark" : "folder")
                    }
                }
                if !userFolderIDs.isEmpty {
                    Button(role: .destructive) {
                        do {
                            try vocabulary.removeFromAllFolders(word)
                        } catch { folderError = error.localizedDescription }
                    } label: {
                        Label("Remove from all folders", systemImage: "folder.badge.minus")
                    }
                }
            }
        }
    }
}

#Preview {
    let resources = AppResources.preview
    WordListView(openScanner: {}, openToday: {})
        .modelContainer(resources.container)
        .environment(resources.workspaces)
        .environment(resources.folders)
        .environment(resources.vocabulary)
        .environment(resources.dailyStudy)
        .environment(resources.achievements)
        .environment(resources.auth)
        .environment(resources.shares)
        .environment(QuickActionStore())
}
