import SwiftUI
import SwiftData

struct FolderPicker: View {
    @Binding var selectedFolderID: UUID?
    var allowsAll = false
    var compact = false
    /// Learned/learning/new counts per folder (nil = all folders). Set only where the sheet should
    /// show progress (Today).
    var progress: ((UUID?) -> StudyProgress.Breakdown)? = nil
    /// The catalog sets listed as navigation rows (Today and Dictionary filters): a tap closes the sheet
    /// and calls `openSet`; a set is never a filter. Pickers that choose a target for words (Add Word,
    /// scanner) pass none.
    var sets: [CatalogSetSummary] = []
    var openSet: ((CatalogSetKey) -> Void)? = nil
    /// Grows with Dynamic Type so the title is not truncated at accessibility sizes.
    @ScaledMetric(relativeTo: .subheadline) private var compactMaxWidth: CGFloat = 220

    @Environment(FolderLibraryStore.self) private var library
    @State private var showFolders = false
    /// The set tapped in the sheet; opened after the sheet is gone.
    @State private var pendingSet: CatalogSetKey?
    @State private var showCreateFolder = false
    @State private var folderName = ""
    @State private var creationError: String?
    @State private var isEditingFolders = false
    @State private var folderToRename: FolderLibraryStore.Option?
    @State private var renameName = ""
    @State private var renameError: String?
    @State private var pendingDeletion: FolderLibraryStore.Option?
    @State private var deletionError: String?
    @State private var managementError: String?

    private var emptyTitle: String { allowsAll ? String(localized: "All folders") : String(localized: "No folder") }

    private var selectionTitle: String {
        library.userOptions.first { $0.id == selectedFolderID }?.name ?? emptyTitle
    }

    /// Sets grouped by level, in level order.
    private var setSections: [(level: CatalogLevel, sets: [CatalogSetSummary])] {
        CatalogLevel.allCases.compactMap { level in
            let inLevel = sets.filter { $0.set.level == level }
            return inLevel.isEmpty ? nil : (level, inLevel)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                refresh()
                showFolders = true
            } label: {
                pickerLabel
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Folder: \(selectionTitle)")
            .accessibilityHint("Choose or create a folder")
            .accessibilityIdentifier("folderPickerButton")
            if let creationError, !showFolders {
                errorLabel(creationError)
            }
        }
        .sheet(isPresented: $showFolders, onDismiss: openPendingSet) { folderSheet.reportsModal() }
        .onAppear { refresh() }
        .onChange(of: library.options.map(\.id)) { reconcileSelection() }
        .onChange(of: showFolders) {
            if !showFolders { resetFolderManagementState() }
        }
    }

    @ViewBuilder
    private var pickerLabel: some View {
        let content = HStack(spacing: compact ? AppSpacing.xs : 10) {
            if compact {
                Image(systemName: "folder").fontWeight(.medium)
            } else {
                Image(systemName: "folder").fontWeight(.medium).foregroundStyle(Color.appInk)
            }
            VStack(alignment: .leading, spacing: 2) {
                if !compact {
                    Text("Folder")
                        .font(.caption)
                        .foregroundStyle(Color.subtleText)
                }
                Text(selectionTitle)
                    .font(compact ? nil : .subheadline.weight(.medium))
                    .multilineTextAlignment(.leading)
                    .lineLimit(compact ? 1 : nil)
                    .truncationMode(.tail)
                    .fixedSize(horizontal: false, vertical: !compact)
            }
            if !compact { Spacer(minLength: 8) }
            if compact {
                Image(systemName: "chevron.down").font(.caption.weight(.semibold))
            } else {
                Image(systemName: "chevron.down").font(.caption.weight(.semibold)).foregroundStyle(Color.subtleText)
            }
        }
        if compact {
            content
                .frame(maxWidth: compactMaxWidth, alignment: .leading)
                .fixedSize(horizontal: true, vertical: false)
                .chipStyle(isSelected: selectedFolderID != nil)
        } else {
            content
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .cardStyle(cornerRadius: AppRadius.control)
        }
    }

    private var folderSheet: some View {
        NavigationStack {
            List {
                Section {
                    if !isEditingFolders {
                        optionRow(id: nil, name: emptyTitle, identifier: "all")
                    }
                    ForEach(library.userOptions) { option in
                        if isEditingFolders {
                            managementRow(option)
                        } else {
                            optionRow(id: option.id, name: option.name, identifier: option.name)
                                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                    Button {
                                        pendingDeletion = option
                                    } label: {
                                        Label("Delete", systemImage: "trash")
                                    }
                                    .tint(.red)
                                }
                        }
                    }
                    .onMove(perform: moveFolders)
                } footer: {
                    if progress != nil, !isEditingFolders {
                        Text("“Learned”: the word is reviewed every 21 days or less often. Intervals grow to about a month, so learned words come back about once a month.")
                            .font(.footnote)
                            .foregroundStyle(Color.subtleText)
                    }
                }
                // Sets are navigation rows: hidden while the sheet manages user folders.
                if !sets.isEmpty, !isEditingFolders {
                    ForEach(setSections, id: \.level) { section in
                        Section {
                            ForEach(section.sets) { summary in
                                CatalogSetRow(summary: summary, identifier: "folderOption-set-\(summary.set.rawValue)") {
                                    pendingSet = summary.set
                                    showFolders = false
                                }
                            }
                        } header: {
                            Text("Sets")
                                .accessibilityIdentifier("folderSetsSection")
                        }
                    }
                }
                if !isEditingFolders {
                    Section {
                        Button {
                            folderName = ""
                            creationError = nil
                            showCreateFolder = true
                        } label: {
                            Label("Create folder", systemImage: "folder.badge.plus")
                                .frame(minHeight: 44)
                        }
                        .accessibilityIdentifier("createFolderButton")
                    }
                }
                if let creationError {
                    Section { errorLabel(creationError) }
                }
            }
            // On the List itself: set on the NavigationStack, the reorder handles came and went between renders.
            .environment(\.editMode, .constant(isEditingFolders ? .active : .inactive))
            .scrollContentBackground(.hidden)
            .background(Color.appBackground)
            .navigationTitle("Choose a folder")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(isEditingFolders ? "Done" : "Close") {
                        if isEditingFolders {
                            isEditingFolders = false
                        } else {
                            showFolders = false
                        }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if !isEditingFolders {
                        Button("Edit") { isEditingFolders = true }
                            .accessibilityIdentifier("editFoldersButton")
                            .disabled(library.userOptions.isEmpty)
                    }
                }
            }
            .confirmationDialog(
                "Delete folder “\(pendingDeletion?.name ?? "")”? Words stay in the dictionary.",
                isPresented: Binding(
                    get: { pendingDeletion != nil },
                    set: { if !$0 { pendingDeletion = nil } }
                ),
                titleVisibility: .visible,
                presenting: pendingDeletion
            ) { folder in
                Button("Delete folder", role: .destructive) { deleteFolder(folder) }
                    .accessibilityIdentifier("confirmDeleteFolderButton")
                Button("Cancel", role: .cancel) { pendingDeletion = nil }
            }
            .errorAlert(title: "Couldn’t change folders", error: $managementError)
            .errorAlert(title: "Couldn’t delete the folder", error: $deletionError)
            .navigationDestination(isPresented: $showCreateFolder) {
                Form {
                    Section("Folder name") {
                        TextField("For example, Lesson 1", text: $folderName)
                            .accessibilityIdentifier("folderNameField")
                            .textInputAutocapitalization(.sentences)
                            .submitLabel(.done)
                            .onSubmit { if !folderName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { createFolder() } }
                    }
                    if let creationError {
                        Section { errorLabel(creationError) }
                    }
                }
                .scrollContentBackground(.hidden)
                .background(Color.appBackground)
                .navigationTitle("New folder")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Create") { createFolder() }
                            .accessibilityIdentifier("confirmCreateFolderButton")
                            .disabled(folderName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
            .navigationDestination(item: $folderToRename) { folder in
                Form {
                    Section("Folder name") {
                        TextField("For example, Lesson 1", text: $renameName)
                            .textInputAutocapitalization(.sentences)
                            .submitLabel(.done)
                            .onSubmit {
                                if !renameName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                    renameFolder(folder)
                                }
                            }
                    }
                    if let renameError {
                        Section { errorLabel(renameError) }
                    }
                }
                .scrollContentBackground(.hidden)
                .background(Color.appBackground)
                .navigationTitle("Rename folder")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") { renameFolder(folder) }
                            .disabled(renameName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
        }
        .tint(Color.appAccentText)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    @ViewBuilder
    private func optionRow(id: UUID?, name: String, identifier: String) -> some View {
        let breakdown = progress?(id)
        let row = Button {
            selectedFolderID = id
            showFolders = false
        } label: {
            HStack(spacing: AppSpacing.s) {
                VStack(alignment: .leading, spacing: AppSpacing.xxs) {
                    Text(name).foregroundStyle(Color.appInk)
                    if let breakdown {
                        Text("\(breakdown.learned) of \(breakdown.total) learned")
                            .font(.footnote)
                            .monospacedDigit()
                            .foregroundStyle(Color.subtleText)
                            .accessibilityHidden(true)
                        ProgressSegmentsBar(segments: ProgressSegmentsBar.Segment.knowledge(learned: breakdown.learned,
                                                                 learning: breakdown.learning,
                                                                 new: breakdown.new), height: 4)
                    }
                }
                Spacer()
                if selectedFolderID == id {
                    Image(systemName: "checkmark")
                        .fontWeight(.medium)
                        .foregroundStyle(Color.appAccentStrong)
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityAddTraits(selectedFolderID == id ? .isSelected : [])
        .accessibilityIdentifier("folderOption-\(identifier)")
        // The value carries the count once; pickers without progress add no value node.
        if let breakdown {
            row.accessibilityValue(String(localized: "\(breakdown.learned) of \(breakdown.total) learned"))
        } else {
            row
        }
    }

    private func managementRow(_ option: FolderLibraryStore.Option) -> some View {
        HStack(spacing: 12) {
            Text(option.name)
                .foregroundStyle(Color.appInk)
            Spacer()
            Button {
                renameName = option.name
                renameError = nil
                folderToRename = option
            } label: {
                Image(systemName: "pencil")
                    .fontWeight(.medium)
                    .frame(minWidth: 44, minHeight: 44)
            }
            // Borderless: in a List row, plain buttons all fire on one tap, so delete also pushed rename.
            .buttonStyle(.borderless)
            .accessibilityLabel("Rename folder “\(option.name)”")
            Button(role: .destructive) {
                pendingDeletion = option
            } label: {
                Image(systemName: "trash")
                    .fontWeight(.medium)
                    .foregroundStyle(Color.appError)
                    .frame(minWidth: 44, minHeight: 44)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Delete folder “\(option.name)”")
            .accessibilityIdentifier("deleteFolder-\(option.name)")
        }
        .frame(minHeight: 44)
    }

    private func errorLabel(_ error: String) -> some View {
        Label(error, systemImage: "exclamationmark.circle")
            .font(.caption)
            .foregroundStyle(Color.appError)
    }

    private func refresh() {
        do {
            try library.load()
            reconcileSelection()
            creationError = nil
        } catch { creationError = error.localizedDescription }
    }

    private func reconcileSelection() {
        if let selectedFolderID, !library.userOptions.contains(where: { $0.id == selectedFolderID }) {
            self.selectedFolderID = nil
        }
    }

    private func openPendingSet() {
        guard let key = pendingSet else { return }
        pendingSet = nil
        openSet?(key)
    }

    private func deleteFolder(_ folder: FolderLibraryStore.Option) {
        pendingDeletion = nil
        do {
            try library.delete(id: folder.id)
            reconcileSelection()
        } catch { deletionError = error.localizedDescription }
    }

    private func createFolder() {
        do {
            selectedFolderID = try library.create(name: folderName)
            creationError = nil
            showCreateFolder = false
            showFolders = false
        } catch { creationError = error.localizedDescription }
    }

    private func moveFolders(from source: IndexSet, to destination: Int) {
        var ids = library.userOptions.map(\.id)
        ids.move(fromOffsets: source, toOffset: destination)
        do {
            try library.reorder(ids: ids)
        } catch { managementError = error.localizedDescription }
    }

    private func renameFolder(_ folder: FolderLibraryStore.Option) {
        do {
            try library.rename(id: folder.id, name: renameName)
            renameError = nil
            folderToRename = nil
        } catch { renameError = error.localizedDescription }
    }

    private func resetFolderManagementState() {
        isEditingFolders = false
        folderToRename = nil
        renameName = ""
        renameError = nil
        pendingDeletion = nil
        managementError = nil
    }
}
