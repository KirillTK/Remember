import Foundation
import Supabase

/// `FolderShareRemote` over Supabase: inserts a snapshot into public.shared_folders (insert-only RLS)
/// and reads one back through the `shared-folder` Edge Function (the only reader).
@MainActor
final class SupabaseFolderShareBackend: FolderShareRemote {
    static let table = "shared_folders"

    private struct Row: Encodable {
        struct Word: Encodable { let term: String, translation: String, side: String, topic: String? }
        let id: UUID
        let name: String
        let termLanguage: String
        let translationLanguage: String
        let words: [Word]

        enum CodingKeys: String, CodingKey {
            case id, name, words
            case termLanguage = "term_language"
            case translationLanguage = "translation_language"
        }
    }

    private let provider: SupabaseClientProvider

    init(provider: SupabaseClientProvider) {
        self.provider = provider
    }

    func publish(_ folder: SharedFolder) async throws -> UUID {
        let id = UUID()
        let row = Row(id: id, name: folder.name, termLanguage: folder.termCode,
                      translationLanguage: folder.translationCode,
                      words: folder.words.map { .init(term: $0.term, translation: $0.translation,
                                                      side: $0.side.rawValue, topic: $0.topic?.stableID) })
        try await provider.client.from(Self.table).insert(row, returning: .minimal).execute()
        return id
    }

    func fetch(id: UUID) async throws -> SharedFolder {
        let data: Data
        do {
            data = try await provider.client.functions.invoke(
                "shared-folder", options: FunctionInvokeOptions(body: ["id": id.uuidString.lowercased()]))
        } catch let error as FunctionsError {
            throw Self.fetchError(error)
        } catch {
            throw FolderShareError.network
        }
        do {
            return try RemoteRecordValidator.validate(try RemoteSharedFolderRecord.decode(from: data))
        } catch {
            throw FolderShareError.invalid
        }
    }

    nonisolated static func fetchError(_ error: FunctionsError) -> FolderShareError {
        switch error {
        case .httpError(let code, _): code == 404 ? .notFound : code == 401 ? .signedOut : .network
        case .relayError: .network
        }
    }
}
