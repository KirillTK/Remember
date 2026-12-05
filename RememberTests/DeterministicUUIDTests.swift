import XCTest
@testable import Remember

final class DeterministicUUIDTests: XCTestCase {
    func testWorkspaceIDsMatchPinnedValues() {
        // The server derives the same ids with uuid_generate_v5 (R3); these values must never change.
        XCTAssertEqual(WorkspaceID.make(term: "pl", translation: "ru").uuidString.lowercased(),
                       "0db61f29-e285-5e06-84f5-d85acfa1b5cc")
        XCTAssertEqual(WorkspaceID.make(term: "de", translation: "ru").uuidString.lowercased(),
                       "f03536f4-02a8-515b-924f-f39a95de6a18")
        XCTAssertEqual(WorkspaceID.make(term: "uk", translation: "ru").uuidString.lowercased(),
                       "be15f3c7-76f8-503d-82ac-31a7b330772a")
        XCTAssertEqual(WorkspaceID.make(term: "en", translation: "pl").uuidString.lowercased(),
                       "ffaa32bf-2636-5dbd-8e6a-ff2987c0cf6f")
    }

    func testLegacyIsPolishRussian() {
        XCTAssertEqual(WorkspaceID.legacy, WorkspaceID.make(term: "pl", translation: "ru"))
        XCTAssertEqual(WorkspaceID.legacy.uuidString.lowercased(), "0db61f29-e285-5e06-84f5-d85acfa1b5cc")
    }

    func testDirectionMatters() {
        XCTAssertNotEqual(WorkspaceID.make(term: "pl", translation: "ru"),
                          WorkspaceID.make(term: "ru", translation: "pl"))
    }

    func testVersionAndVariantBits() {
        for name in ["pl>ru", "de>ru", "", "ключ"] {
            let id = UUID.v5(namespace: WorkspaceID.namespace, name: name)
            let text = id.uuidString
            let parts = text.split(separator: "-")
            XCTAssertEqual(parts[2].first, "5", "version 5 for \(name)")
            XCTAssertTrue(["8", "9", "A", "B"].contains(String(parts[3].first!)), "RFC 4122 variant for \(name)")
        }
    }

    func testSameInputGivesSameOutputAndRFCReferenceValue() {
        // RFC 4122 DNS namespace + "www.example.com" (reference value from the RFC family of tools).
        let dns = UUID(uuidString: "6BA7B810-9DAD-11D1-80B4-00C04FD430C8")!
        XCTAssertEqual(UUID.v5(namespace: dns, name: "www.example.com").uuidString.lowercased(),
                       "2ed6657d-e927-568b-95e1-2665a8aea6a2")
        XCTAssertEqual(UUID.v5(namespace: dns, name: "a"), UUID.v5(namespace: dns, name: "a"))
    }

    func testMembershipIDIsPinnedAndIndependentOfCase() {
        let word = UUID(uuidString: "00000000-0000-0000-0000-0000000000A1")!
        let folder = UUID(uuidString: "00000000-0000-0000-0000-0000000000F1")!
        XCTAssertEqual(MembershipID.make(wordID: word, folderID: folder).uuidString.lowercased(),
                       "ac1d00f8-3a8d-50c2-9a32-97991e1d73be")
        XCTAssertNotEqual(MembershipID.make(wordID: word, folderID: folder),
                          MembershipID.make(wordID: folder, folderID: word), "order matters")
        XCTAssertEqual(MembershipID.namespace.uuidString.lowercased(), "4e7ef163-a08f-4bf2-90bd-abfdf88826c2")
    }

    func testStudyDayIDsMatchPinnedValuesAndDifferPerDay() {
        // The id of a study day is its date's v5 uuid: every device and the server agree on it; never change.
        XCTAssertEqual(StudyDayID.make(day: "2026-12-05").uuidString.lowercased(),
                       "4d9665cc-a013-5d4c-a6bd-839ed890b07c")
        XCTAssertEqual(StudyDayID.make(day: "2026-12-04").uuidString.lowercased(),
                       "609b0246-5d43-56d9-9dce-2e5f9ff4e8d2")
    }
}
