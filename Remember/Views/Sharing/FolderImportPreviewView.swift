import SwiftUI

/// Preview of a folder opened from a share link: loads the snapshot and imports it into its language pair.
struct FolderImportPreviewView: View {
    /// Called after a successful import (the root opens the Dictionary tab).
    let onImported: () -> Void

    @Environment(FolderShareStore.self) private var shares
    @Environment(AuthStore.self) private var auth
    @Environment(WorkspaceStore.self) private var workspaces
    @Environment(VocabularyStore.self) private var vocabulary
    @Environment(FolderLibraryStore.self) private var folders
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .title2) private var tileSize: CGFloat = 44
    @State private var importError: String?
    @State private var imported = false

    var body: some View {
        NavigationStack {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.appBackground)
                .navigationTitle("Shared folder")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                            .accessibilityIdentifier("folderPreviewCancel")
                    }
                }
        }
        .tint(.appAccentText)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .task(id: "\(auth.isSignedIn)-\(shares.pendingID?.uuidString ?? "")") { await shares.load() }
        .errorAlert(title: "Couldn’t import the folder", error: $importError)
        .sensoryFeedback(.success, trigger: imported)
    }

    @ViewBuilder private var content: some View {
        switch shares.state {
        case .loading:
            VStack(spacing: AppSpacing.s) {
                ProgressView()
                Text("Loading folder…").font(.subheadline).foregroundStyle(Color.subtleText)
            }
            .accessibilityElement(children: .combine)
        case .signedOut:
            VStack(spacing: AppSpacing.m) {
                Text("Sign in to open shared folders").font(.title3.bold()).foregroundStyle(Color.appInk)
                    .multilineTextAlignment(.center)
                Text("Folder links open for signed-in users.").font(.subheadline).foregroundStyle(Color.subtleText)
                    .multilineTextAlignment(.center)
                SignInButtons()
            }
            .padding(AppSpacing.l)
        case .failed(let error):
            VStack(spacing: AppSpacing.m) {
                Label(error.localizedDescription, systemImage: "info.circle")
                    .font(.footnote).foregroundStyle(Color.subtleText)
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("folderPreviewError")
                if error == .network {
                    Button("Try again") { Task { await shares.load() } }
                }
            }
            .padding(AppSpacing.l)
        case .loaded(let folder):
            loaded(folder)
        }
    }

    private func loaded(_ folder: SharedFolder) -> some View {
        let needsPair = shares.needsNewPair(for: folder, workspaces: workspaces)
        return List {
            Section {
                header(folder)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: AppSpacing.xs, leading: 0, bottom: AppSpacing.xs, trailing: 0))
            }
            Section {
                ForEach(Array(folder.words.enumerated()), id: \.offset) { _, word in
                    VStack(alignment: .leading, spacing: AppSpacing.xxs) {
                        Text(word.term).font(.body).foregroundStyle(Color.appInk)
                        Text(word.translation).font(.subheadline).foregroundStyle(Color.subtleText)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(verbatim: "\(word.term), \(word.translation)"))
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .safeAreaInset(edge: .bottom) { importBar(folder, needsPair: needsPair) }
    }

    private func header(_ folder: SharedFolder) -> some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: AppSpacing.s))
            : AnyLayout(HStackLayout(spacing: AppSpacing.s))
        return layout {
            IconTile("folder", size: tileSize)
            VStack(alignment: .leading, spacing: AppSpacing.xxs) {
                Text(folder.name).font(.title2.bold()).foregroundStyle(Color.appInk)
                    .accessibilityIdentifier("folderPreviewName")
                HStack(spacing: AppSpacing.xs) {
                    if let pair = folder.pair {
                        Text(Self.pairLabel(pair)).accessibilityLabel(Text(verbatim: Self.pairSpoken(pair)))
                    }
                    Text(WorkspaceLabels.wordCount(folder.words.count))
                        .accessibilityIdentifier("folderPreviewCount")
                }
                .font(.subheadline).foregroundStyle(Color.subtleText)
            }
        }
    }

    private func importBar(_ folder: SharedFolder, needsPair: Bool) -> some View {
        VStack(spacing: AppSpacing.xs) {
            Button {
                performImport(folder)
            } label: {
                Text(needsPair ? "Add language pair and import" : "Import folder")
            }
            .buttonStyle(PrimaryButtonStyle(kind: .accent))
            .accessibilityIdentifier(needsPair ? "folderPreviewAddPair" : "folderPreviewImport")
            if needsPair, let pair = folder.pair {
                Text("\(Self.pairLabel(pair)) will be added to your languages.")
                    .font(.footnote).foregroundStyle(Color.subtleText)
                    .multilineTextAlignment(.center)
                    .accessibilityLabel(Text(verbatim: String(localized: "\(Self.pairSpoken(pair)) will be added to your languages.")))
            }
        }
        .padding(.horizontal, AppSpacing.m)
        .padding(.vertical, AppSpacing.s)
        .background(.bar)
    }

    private func performImport(_ folder: SharedFolder) {
        do {
            try shares.confirm(folder, workspaces: workspaces, vocabulary: vocabulary, folders: folders)
            imported.toggle()
            onImported()
            dismiss()
        } catch {
            importError = error.localizedDescription
        }
    }

    /// "Polish from Russian" for VoiceOver instead of the arrow.
    private static func pairSpoken(_ pair: LanguagePair) -> String {
        String(localized: "\(pair.term.localizedName) from \(pair.translation.localizedName)")
    }

    private static func pairLabel(_ pair: LanguagePair) -> String {
        "\(pair.term.flag) \(pair.term.localizedName) ← \(pair.translation.flag)"
    }
}
