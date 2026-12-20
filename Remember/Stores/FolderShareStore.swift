import Foundation
import Observation

/// Folder sharing: uploads a snapshot to share, and loads and imports a snapshot opened from a link.
/// App-scoped; the link waits in `pendingID` until the preview sheet can be shown.
@MainActor
@Observable
final class FolderShareStore {
    enum PreviewState: Equatable {
        case loading, signedOut
        case loaded(SharedFolder)
        case failed(FolderShareError)
    }

    struct ShareItem: Identifiable, Equatable {
        let id = UUID()
        let text: String
    }

    // Share
    var shareItem: ShareItem?
    private(set) var isPublishing = false
    var shareError: String?

    // Import
    private(set) var pendingID: UUID?
    private(set) var state: PreviewState = .loading

    @ObservationIgnored private let remote: any FolderShareRemote
    @ObservationIgnored private let auth: AuthStore
    @ObservationIgnored private let logger: any AppLogging

    init(remote: any FolderShareRemote, auth: AuthStore, logger: (any AppLogging)? = nil) {
        self.remote = remote
        self.auth = auth
        self.logger = logger ?? NoopAppLogger()
    }

    // MARK: Share

    func share(name: String, workspace: WorkspaceContext, words: [Word]) async {
        guard !isPublishing else { return }
        let folder = SharedFolder.make(name: name, workspace: workspace, words: words)
        guard !folder.words.isEmpty else { return }
        isPublishing = true
        defer { isPublishing = false }
        do {
            let id = try await remote.publish(folder)
            logger.log(.folderShared, [.count: .int(folder.words.count)])
            shareItem = ShareItem(text: String(localized: "Folder “\(name)” in Remember: \(ShareLinkURL.make(id: id).absoluteString)"))
        } catch {
            shareError = (error as? LocalizedError)?.errorDescription ?? String(localized: "Try again later.")
        }
    }

    // MARK: Import

    /// Ignores every URL that is not a folder share link.
    func open(url: URL) {
        guard let id = ShareLinkURL.id(from: url) else { return }
        pendingID = id
        state = .loading
    }

    func dismissPreview() { pendingID = nil }

    func load() async {
        guard let id = pendingID else { return }
        guard auth.isSignedIn else {
            state = .signedOut
            return
        }
        state = .loading
        do {
            let folder = try await remote.fetch(id: id)
            guard pendingID == id else { return }
            state = .loaded(folder)
        } catch {
            guard pendingID == id else { return }
            state = .failed(error as? FolderShareError ?? .network)
        }
    }

    func needsNewPair(for folder: SharedFolder, workspaces: WorkspaceStore) -> Bool {
        let id = WorkspaceID.make(term: folder.termCode, translation: folder.translationCode)
        return !workspaces.options.contains { $0.id == id }
    }

    /// Adds the pair when missing, switches to it, imports and selects the new folder. Returns its id.
    @discardableResult
    func confirm(_ folder: SharedFolder, workspaces: WorkspaceStore, vocabulary: VocabularyStore,
                 folders: FolderLibraryStore) throws -> UUID {
        if needsNewPair(for: folder, workspaces: workspaces) {
            try workspaces.create(term: folder.termCode, translation: folder.translationCode)
        } else {
            workspaces.select(id: WorkspaceID.make(term: folder.termCode, translation: folder.translationCode))
        }
        let result = try vocabulary.importFolder(folder)
        try folders.load()
        folders.selectedFolderID = result.folderID
        pendingID = nil
        return result.folderID
    }

    /// The preview is shown once the workspace gate is ready and no other sheet is up.
    nonisolated static func shouldPresentPreview(pending: Bool, phaseReady: Bool, modalCount: Int) -> Bool {
        pending && phaseReady && modalCount == 0
    }
}
