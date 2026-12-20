import SwiftData
import XCTest
@testable import Remember

@MainActor
private final class FakeShareRemote: FolderShareRemote {
    var published: [SharedFolder] = []
    var fetchResult: Result<SharedFolder, FolderShareError> = .failure(.notFound)
    let id = UUID(uuidString: "0A1B2C3D-0000-4000-8000-0000000000AA")!

    func publish(_ folder: SharedFolder) async throws -> UUID {
        published.append(folder)
        return id
    }

    func fetch(id: UUID) async throws -> SharedFolder { try fetchResult.get() }
}

@MainActor
final class FolderShareStoreTests: XCTestCase {
    private let account = AuthAccount(userID: UUID(), email: "a@b.c", provider: .google)
    private let link = ShareLinkURL.make(id: UUID(uuidString: "0A1B2C3D-0000-4000-8000-0000000000AA")!)

    private func folder(_ term: String, _ translation: String) -> SharedFolder {
        SharedFolder(name: "Shared", termCode: term, translationCode: translation,
                     words: [SharedWord(term: "a", translation: "b", side: .term, topic: nil),
                             SharedWord(term: "c", translation: "d", side: .term, topic: nil)])
    }

    private func makeStore(signedIn: Bool = true) async
        -> (FolderShareStore, FakeShareRemote, AppResources, AppLogSpy) {
        let spy = AppLogSpy()
        let remote = FakeShareRemote()
        let resources = try! AppResources(configuration: ModelConfiguration(isStoredInMemoryOnly: true),
                                          defaults: UserDefaults(suiteName: "FolderShareStoreTests.\(UUID().uuidString)")!,
                                          logger: spy,
                                          authBackend: StaticAuthBackend(account: signedIn ? account : nil),
                                          folderShareRemote: remote)
        try! WorkspaceCatalog.ensure(term: "pl", translation: "ru", context: resources.container.mainContext)
        try! resources.workspaces.load()
        resources.auth.start()
        for _ in 0..<200 where resources.auth.state == .unknown { try? await Task.sleep(for: .milliseconds(10)) }
        return (resources.shares, remote, resources, spy)
    }

    func testShareLogsCountOnlyAndBuildsText() async throws {
        let (store, remote, resources, spy) = await makeStore()
        let word = Word(entry: WordEntry(term: "kot", translation: "кот", enteredSide: .term),
                        pair: .polishRussian, workspaceID: WorkspaceID.legacy)
        await store.share(name: "Pets", workspace: .legacy, words: [word])
        XCTAssertEqual(remote.published.first?.name, "Pets")
        XCTAssertTrue(try XCTUnwrap(store.shareItem).text.contains(ShareLinkURL.make(id: remote.id).absoluteString))
        XCTAssertEqual(spy.entries.filter { $0.event == .folderShared }.map(\.properties), [[.count: .int(1)]])
        _ = resources
    }

    func testShareFailureSetsErrorAndLogsNothing() async {
        let (store, _, _, spy) = await makeStore()
        // No words: nothing is published.
        await store.share(name: "Pets", workspace: .legacy, words: [])
        XCTAssertNil(store.shareItem)
        XCTAssertFalse(spy.events.contains(.folderShared))
    }

    func testOpenIgnoresForeignUrls() async {
        let (store, _, _, _) = await makeStore()
        store.open(url: URL(string: "https://example.com/remember/folder/0A1B2C3D-0000-4000-8000-0000000000AA")!)
        XCTAssertNil(store.pendingID)
        store.open(url: link)
        XCTAssertNotNil(store.pendingID)
    }

    func testLoadStates() async {
        let (guest, _, _, _) = await makeStore(signedIn: false)
        guest.open(url: link)
        await guest.load()
        XCTAssertEqual(guest.state, .signedOut)

        let (store, remote, _, _) = await makeStore()
        store.open(url: link)
        remote.fetchResult = .failure(.notFound)
        await store.load()
        XCTAssertEqual(store.state, .failed(.notFound))
        remote.fetchResult = .failure(.network)
        await store.load()
        XCTAssertEqual(store.state, .failed(.network))
        remote.fetchResult = .success(folder("pl", "ru"))
        await store.load()
        XCTAssertEqual(store.state, .loaded(folder("pl", "ru")))
    }

    func testConfirmImportsIntoExistingPairAndSelectsFolder() async throws {
        let (store, _, resources, spy) = await makeStore()
        store.open(url: link)
        let id = try store.confirm(folder("pl", "ru"), workspaces: resources.workspaces,
                                   vocabulary: resources.vocabulary, folders: resources.folders)
        XCTAssertEqual(resources.folders.selectedFolderID, id)
        XCTAssertEqual(resources.folders.userOptions.map(\.name), ["Shared"])
        XCTAssertNil(store.pendingID)
        let log = try XCTUnwrap(spy.entries.first { $0.event == .folderImported })
        XCTAssertEqual(log.properties, [.count: .int(2), .insertedCount: .int(2), .termLanguage: .name("pl"),
                                        .targetLanguage: .name("ru")])
    }

    func testConfirmAddsMissingPairAndImportsThere() async throws {
        let (store, _, resources, _) = await makeStore()
        let german = folder("de", "ru")
        XCTAssertTrue(store.needsNewPair(for: german, workspaces: resources.workspaces))
        try store.confirm(german, workspaces: resources.workspaces, vocabulary: resources.vocabulary,
                          folders: resources.folders)
        XCTAssertEqual(resources.workspaces.active?.termCode, "de")
        XCTAssertEqual(resources.folders.userOptions.map(\.name), ["Shared"])
        XCTAssertFalse(store.needsNewPair(for: german, workspaces: resources.workspaces))
    }

    func testConfirmSelectsInactiveExistingPair() async throws {
        let (store, _, resources, _) = await makeStore()
        try WorkspaceCatalog.ensure(term: "de", translation: "ru", context: resources.container.mainContext)
        try resources.workspaces.load()
        resources.workspaces.select(id: WorkspaceID.legacy)
        let german = folder("de", "ru")
        XCTAssertFalse(store.needsNewPair(for: german, workspaces: resources.workspaces))
        try store.confirm(german, workspaces: resources.workspaces, vocabulary: resources.vocabulary,
                          folders: resources.folders)
        XCTAssertEqual(resources.workspaces.active?.termCode, "de")
    }

    func testConfirmRevivesDeletedPairWithItsWords() async throws {
        let (store, _, resources, _) = await makeStore()
        try resources.workspaces.create(term: "de", translation: "ru")
        try resources.vocabulary.add(WordEntry(term: "Haus", translation: "дом", enteredSide: .term))
        try resources.workspaces.delete(id: WorkspaceID.make(term: "de", translation: "ru"))
        let german = folder("de", "ru")
        XCTAssertTrue(store.needsNewPair(for: german, workspaces: resources.workspaces))
        try store.confirm(german, workspaces: resources.workspaces, vocabulary: resources.vocabulary,
                          folders: resources.folders)
        let words = try resources.container.mainContext.fetch(FetchDescriptor<Word>()).filter(\.isActive)
        XCTAssertEqual(words.filter { $0.effectiveWorkspaceID == WorkspaceID.make(term: "de", translation: "ru") }.count, 3)
    }

    func testPreviewPresentationRule() {
        XCTAssertTrue(FolderShareStore.shouldPresentPreview(pending: true, phaseReady: true, modalCount: 0))
        XCTAssertFalse(FolderShareStore.shouldPresentPreview(pending: true, phaseReady: true, modalCount: 1))
        XCTAssertFalse(FolderShareStore.shouldPresentPreview(pending: true, phaseReady: false, modalCount: 0))
        XCTAssertFalse(FolderShareStore.shouldPresentPreview(pending: false, phaseReady: true, modalCount: 0))
    }

    func testModalPresenceCountsNestedSheets() {
        let presence = ModalPresence()
        presence.opened()
        presence.opened()
        XCTAssertEqual(presence.count, 2)
        presence.closed()
        XCTAssertEqual(presence.count, 1)
        presence.closed()
        presence.closed()
        XCTAssertEqual(presence.count, 0)
    }
}
