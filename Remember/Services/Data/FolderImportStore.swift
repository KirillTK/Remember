import Foundation
import SwiftData

struct FolderImportResult: Equatable, Sendable {
    let folderID: UUID
    let insertedWords: Int
    let reusedWords: Int
}

/// Imports a shared folder as a new user folder of one workspace. Words that already exist (`Word.matches`)
/// are reused untouched and only added to the folder; nothing existing is modified or deleted.
@MainActor
enum FolderImportStore {
    enum ImportError: Error, Equatable { case workspaceMismatch }

    /// A separate context with one save, like `ScanWordStore`: a failure leaves nothing behind.
    static func importFolder(_ folder: SharedFolder, workspace: WorkspaceContext, container: ModelContainer,
                             now: Date = .now) throws -> FolderImportResult {
        guard folder.termCode == workspace.termCode, folder.translationCode == workspace.translationCode else {
            throw ImportError.workspaceMismatch
        }
        let context = ModelContext(container)
        context.autosaveEnabled = false

        let userFolders = WorkspaceScope.folders(try context.fetch(FetchDescriptor<WordFolder>()),
                                                 workspaceID: workspace.id).filter(\.isUserFolder)
        let name = try freeName(folder.name, existing: userFolders.map { FolderRecord(id: $0.id, name: $0.name) })
        let newFolder = WordFolder(name: name)
        newFolder.workspaceID = workspace.id
        newFolder.createdAt = now
        newFolder.updatedAt = now
        newFolder.sortOrder = (userFolders.map(\.sortOrder).max() ?? -1) + 1
        context.insert(newFolder)

        var words = WorkspaceScope.words(try context.fetch(FetchDescriptor<Word>()), workspaceID: workspace.id)
        let memberships = try context.fetch(FetchDescriptor<FolderMembership>())
        var undo = FolderStore.MembershipUndo()
        var added = Set<UUID>()
        var inserted = 0
        for shared in folder.words {
            let entry = shared.entry
            let word: Word
            if let existing = words.first(where: { $0.matches(entry) }) {
                word = existing
            } else {
                word = Word(entry: entry, pair: workspace.pair, workspaceID: workspace.id, createdAt: now,
                            category: shared.topic)
                context.insert(word)
                words.append(word)
                inserted += 1
            }
            guard let uuid = word.uuid, added.insert(uuid).inserted else { continue }
            FolderStore.setMembership(wordID: uuid, folderID: newFolder.id, workspaceID: workspace.id,
                                      included: true, among: memberships, context: context, now: now, undo: &undo)
        }
        do {
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
        return FolderImportResult(folderID: newFolder.id, insertedWords: inserted,
                                  reusedWords: folder.words.count - inserted)
    }

    /// `name`, else `name 2`, `name 3`, ... (first free by `FolderStore.nameKey`), at most 200 characters.
    static func freeName(_ name: String, existing: [FolderRecord]) throws -> String {
        var n = 1
        while true {
            let suffix = n == 1 ? "" : " \(n)"
            var base = name
            while base.unicodeScalars.count + suffix.unicodeScalars.count > RemoteRecordValidator.maxFolderNameLength {
                base.removeLast()
            }
            do {
                return try FolderStore.validatedName(base.trimmingCharacters(in: .whitespaces) + suffix,
                                                     excluding: nil, existing: existing)
            } catch FolderStore.StoreError.duplicateName {
                n += 1
            }
        }
    }
}
