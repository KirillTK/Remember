import Foundation

protocol TranslationService {
    func translate(_ text: String, from source: Language, to target: Language) async throws -> String
}

enum TranslationError: LocalizedError {
    case emptyResult
    case badResponse
    case timeout

    var errorDescription: String? {
        switch self {
        case .emptyResult: String(localized: "No translation found")
        case .badResponse: String(localized: "The translation service is unavailable")
        case .timeout: String(localized: "The translation took too long")
        }
    }
}

/// Walks TranslationProviderFactory.translationChain(): Apple offline (installed packs, device only)
/// -> MyMemory. Google was removed; it can return via a server proxy (translation-providers.md).
enum Translator {
    static func translate(_ text: String, from source: Language, to target: Language) async throws -> String {
        #if DEBUG
        if UITestLaunchConfiguration.current != nil {
            return UITestTranslationStub.translate(text, from: source, to: target)
        }
        #endif
        return try await translate(text, from: source, to: target, chain: TranslationProviderFactory.translationChain())
    }

    /// Tries providers in order. Cancellation propagates immediately (no fallback). Logs
    /// `translation.failed` (language codes + error only, never text) once, when all providers
    /// failed and the request was not cancelled; rethrows the last error.
    static func translate(_ text: String, from source: Language, to target: Language,
                          chain: [any TranslationService]) async throws -> String {
        var lastError: Error = TranslationError.badResponse
        for provider in chain {
            do {
                return try await provider.translate(text, from: source, to: target)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                lastError = error
            }
        }
        if !Task.isCancelled {
            await AppLog.record(.translationFailed, error: lastError,
                                [.language: .name(source.code), .targetLanguage: .name(target.code)])
        }
        throw lastError
    }

    static func withTimeout<T: Sendable>(
        seconds: Double,
        operation: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await operation() }
            group.addTask {
                try await Task.sleep(for: .seconds(seconds))
                throw TranslationError.timeout
            }
            let result = try await group.next()!
            group.cancelAll()
            return result
        }
    }
}
