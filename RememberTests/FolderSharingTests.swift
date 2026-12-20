import XCTest
@testable import Remember

final class FolderSharingTests: XCTestCase {
    private let id = UUID(uuidString: "0A1B2C3D-0000-4000-8000-0000000000AA")!

    func testLinkRoundTripAndTrailingSlash() throws {
        let url = ShareLinkURL.make(id: id)
        XCTAssertEqual(url.absoluteString, "https://kirilltk.github.io/remember/folder/0a1b2c3d-0000-4000-8000-0000000000aa")
        XCTAssertEqual(ShareLinkURL.id(from: url), id)
        XCTAssertEqual(ShareLinkURL.id(from: try XCTUnwrap(URL(string: url.absoluteString + "/"))), id)
    }

    func testForeignLinksAreRejected() throws {
        let uuid = id.uuidString
        for text in [
            "http://kirilltk.github.io/remember/folder/\(uuid)",
            "https://example.com/remember/folder/\(uuid)",
            "https://kirilltk.github.io/remember/other/\(uuid)",
            "https://kirilltk.github.io/remember/folder/\(uuid)/extra",
            "https://kirilltk.github.io/other/remember/folder/\(uuid)",
            "https://kirilltk.github.io/remember/folder/not-a-uuid",
            "https://kirilltk.github.io/remember/folder/",
            "https://kirilltk.github.io/remember/folder/\(uuid)?x=1",
            "https://kirilltk.github.io:8443/remember/folder/\(uuid)",
            "remember://folder/\(uuid)",
        ] {
            XCTAssertNil(ShareLinkURL.id(from: try XCTUnwrap(URL(string: text))), text)
        }
    }

    @MainActor
    func testSnapshotKeepsActiveWordsAndNoProgress() {
        let live = Word(entry: WordEntry(term: "kot", translation: "кот", enteredSide: .translation),
                        pair: .polishRussian, workspaceID: WorkspaceID.legacy, category: .nature)
        live.repetitions = 5
        let gone = Word(entry: WordEntry(term: "pies", translation: "пес", enteredSide: .term),
                        pair: .polishRussian, workspaceID: WorkspaceID.legacy)
        gone.markDeleted(now: .now)
        let folder = SharedFolder.make(name: "Pets", workspace: .legacy, words: [live, gone])
        XCTAssertEqual(folder, SharedFolder(name: "Pets", termCode: "pl", translationCode: "ru", words: [
            SharedWord(term: "kot", translation: "кот", side: .translation, topic: .nature),
        ]))
    }
}
