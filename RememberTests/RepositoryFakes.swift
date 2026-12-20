import Foundation
@testable import Remember

enum RepositoryFakeError: Error, Equatable { case forced }

@MainActor
final class InMemoryFolderRepository: FolderRepository {
    struct Row {
        var id: UUID
        var workspaceID: UUID
        var name: String
        var sortOrder: Int
        var createdAt: Date
        var deletedAt: Date?
    }

    private(set) var rows: [Row] = []
    var nextError: Error?
    private var tick = 0

    private func failIfNeeded() throws {
        if let error = nextError {
            nextError = nil
            throw error
        }
    }

    private func active(_ workspaceID: UUID) -> [Row] {
        rows.filter { $0.deletedAt == nil && $0.workspaceID == workspaceID }
    }

    private func records(_ workspaceID: UUID) -> [FolderRecord] {
        active(workspaceID).sorted { ($0.sortOrder, $0.createdAt, $0.id.uuidString) < ($1.sortOrder, $1.createdAt, $1.id.uuidString) }
            .map { FolderRecord(id: $0.id, name: $0.name) }
    }

    func folders(in workspaceID: UUID) throws -> [FolderRecord] {
        try failIfNeeded()
        return records(workspaceID)
    }

    func createFolder(name: String, workspaceID: UUID) throws -> UUID {
        try failIfNeeded()
        let clean = try FolderStore.validatedName(name, excluding: nil, existing: records(workspaceID))
        tick += 1
        let row = Row(id: UUID(), workspaceID: workspaceID, name: clean,
                      sortOrder: (active(workspaceID).map(\.sortOrder).max() ?? -1) + 1,
                      createdAt: Date(timeIntervalSince1970: Double(tick)), deletedAt: nil)
        rows.append(row)
        return row.id
    }

    func renameFolder(id: UUID, name: String) throws {
        try failIfNeeded()
        guard let index = rows.firstIndex(where: { $0.id == id && $0.deletedAt == nil }) else {
            throw FolderStore.StoreError.missingFolder
        }
        rows[index].name = try FolderStore.validatedName(name, excluding: id,
                                                         existing: records(rows[index].workspaceID))
    }

    func reorderFolders(ids: [UUID], workspaceID: UUID) throws {
        try failIfNeeded()
        let current = active(workspaceID)
        guard ids.count == current.count, Set(ids).count == ids.count, Set(ids) == Set(current.map(\.id)) else {
            throw FolderStore.StoreError.invalidOrder
        }
        for (index, id) in ids.enumerated() {
            if let row = rows.firstIndex(where: { $0.id == id }) { rows[row].sortOrder = index }
        }
    }

    func deleteFolder(id: UUID) throws {
        try failIfNeeded()
        for index in rows.indices where rows[index].id == id && rows[index].deletedAt == nil {
            rows[index].deletedAt = Date(timeIntervalSince1970: 1)
        }
    }
}

@MainActor
final class RecordingVocabularyRepository: VocabularyRepository {
    enum Call: Equatable {
        case addWord(WordEntry, WordCategory?, UUID?, WorkspaceContext)
        case toggle(WordEntry, WordCategory, UUID?, WorkspaceContext)
        case changeCategory(WordCategory, WordEntry, WorkspaceContext)
        case setCategory(WordCategory, UUID)
        case deleteWord(UUID)
        case setMembership(UUID, UUID, Bool)
        case removeFromAllFolders(UUID)
        case addCatalogWord(String, Bool)
        case ensureIdentity
        case importFolder(SharedFolder)
    }

    private(set) var calls: [Call] = []
    var toggleResult = true
    var toggleInserted = true
    var addInserted = true
    var nextError: Error?
    var identityResult: Result<UUID, Error> = .success(UUID())
    var catalogResult: Result<CatalogAddResult, Error>?

    private func record(_ call: Call) throws {
        calls.append(call)
        if let error = nextError {
            nextError = nil
            throw error
        }
    }

    @discardableResult
    func addWord(_ entry: WordEntry, category: WordCategory?, folderID: UUID?,
                 workspace: WorkspaceContext) throws -> Bool {
        try record(.addWord(entry, category, folderID, workspace))
        return addInserted
    }

    func importFolder(_ folder: SharedFolder, workspace: WorkspaceContext) throws -> FolderImportResult {
        try record(.importFolder(folder))
        return FolderImportResult(folderID: UUID(), insertedWords: folder.words.count - 1, reusedWords: 1)
    }

    func toggleScannedWord(_ entry: WordEntry, category: WordCategory, folderID: UUID?,
                           workspace: WorkspaceContext) throws -> ScanToggleResult {
        try record(.toggle(entry, category, folderID, workspace))
        return ScanToggleResult(included: toggleResult, insertedWord: toggleInserted)
    }

    func changeCategory(_ category: WordCategory, entry: WordEntry, workspace: WorkspaceContext) throws {
        try record(.changeCategory(category, entry, workspace))
    }

    func addCatalogWord(_ entry: CatalogEntry, known: Bool, workspace: WorkspaceContext) throws -> CatalogAddResult {
        try record(.addCatalogWord(entry.id, known))
        guard let catalogResult else { throw RepositoryFakeError.forced }
        return try catalogResult.get()
    }

    func setCategory(_ category: WordCategory, wordID: UUID) throws { try record(.setCategory(category, wordID)) }
    func deleteWord(id: UUID) throws { try record(.deleteWord(id)) }

    func setMembership(wordID: UUID, folderID: UUID, included: Bool) throws {
        try record(.setMembership(wordID, folderID, included))
    }

    func removeFromAllFolders(wordID: UUID) throws { try record(.removeFromAllFolders(wordID)) }

    func ensureIdentity(for word: Word) throws -> UUID {
        calls.append(.ensureIdentity)
        let uuid = try identityResult.get()
        word.uuid = uuid
        return uuid
    }
}

@MainActor
final class InMemoryAchievementStateRepository: AchievementStateRepository {
    var state = AchievementState()
    private(set) var saveCount = 0
    var nextError: Error?

    func load() -> AchievementState { state }

    func save(_ state: AchievementState) throws {
        if let error = nextError {
            nextError = nil
            throw error
        }
        saveCount += 1
        self.state = state
    }
}

@MainActor
final class InMemoryDailyActivityRepository: DailyActivityRepository {
    var stored: DailyActivity?
    var prepareError: Error?
    private(set) var clearCount = 0
    private(set) var prepareCount = 0

    func load() -> DailyActivity? { stored }

    func prepareSave(_ activity: DailyActivity) throws -> () -> Void {
        prepareCount += 1
        if let error = prepareError { throw error }
        return { [weak self] in self?.stored = activity }
    }

    func clear() {
        clearCount += 1
        stored = nil
    }
}

@MainActor
final class InMemoryStudyDayRepository: StudyDayRepository {
    var days: [DayKey: StudyDayValues] = [:]
    var logs: [(wordID: UUID, reviewedAt: Date, stateBefore: Int)] = []
    var mergeError: Error?
    private(set) var mergeCalls = 0

    func loadAll() throws -> [DayKey: StudyDayValues] { days }

    func merge(_ values: [DayKey: StudyDayValues], now: Date) throws -> Int {
        mergeCalls += 1
        if let mergeError { throw mergeError }
        var dirtied = 0
        for (key, incoming) in values {
            let merged = (days[key] ?? StudyDayValues()).merged(with: incoming)
            if days[key] != merged {
                days[key] = merged
                dirtied += 1
            }
        }
        return dirtied
    }

    func reviewLogs() throws -> [(wordID: UUID, reviewedAt: Date, stateBefore: Int)] { logs }
}
