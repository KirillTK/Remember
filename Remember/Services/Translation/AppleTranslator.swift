import SwiftUI
#if canImport(Translation)
import Translation
#endif

// Apple's offline translation (Translation framework, iOS 18+).
// API quirk: a TranslationSession is only handed out through the .translationTask view
// modifier, so a "bridge" is needed: the model keeps the request and a continuation,
// and the AppleTranslationHost modifier (attached to the root view) performs the translation.

#if canImport(Translation)
@MainActor
final class AppleTranslationModel: ObservableObject {
    static let shared = AppleTranslationModel()

    @Published var configuration: TranslationSession.Configuration?
    private var pending: (text: String, continuation: CheckedContinuation<String, Error>)?

    func translate(_ text: String, from source: Language, to target: Language) async throws -> String {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                pending?.continuation.resume(throwing: CancellationError())
                pending = (text, continuation)

                guard let sourceIdentifier = source.appleIdentifier,
                      let targetIdentifier = target.appleIdentifier else {
                    pending = nil
                    continuation.resume(throwing: TranslationError.badResponse)
                    return
                }
                let sourceLanguage = Locale.Language(identifier: sourceIdentifier)
                let targetLanguage = Locale.Language(identifier: targetIdentifier)
                if configuration?.source == sourceLanguage, configuration?.target == targetLanguage {
                    configuration?.invalidate()
                } else {
                    configuration = TranslationSession.Configuration(source: sourceLanguage, target: targetLanguage)
                }
            }
        } onCancel: {
            // Otherwise the continuation hangs forever if the session never arrives
            // (no language packs, etc.) and the timeout in Translator never fires.
            Task { @MainActor in
                AppleTranslationModel.shared.cancelPending()
            }
        }
    }

    func cancelPending() {
        pending?.continuation.resume(throwing: CancellationError())
        pending = nil
    }

    func run(session: TranslationSession) async {
        guard let job = pending else { return }
        pending = nil
        do {
            let response = try await session.translate(job.text)
            job.continuation.resume(returning: response.targetText)
        } catch {
            job.continuation.resume(throwing: error)
        }
    }
}

enum AppleTranslationAvailability {
    /// Only an installed pack is used: for a missing one the framework presents its own download
    /// sheet from the root host, which crashes with an `_setSheetConfiguration:` NSInvalidArgumentException
    /// while another sheet (Add Word, scanner) is up. Missing packs go to the web providers instead.
    static func canTranslateSilently(_ status: LanguageAvailability.Status) -> Bool {
        status == .installed
    }

    static func canTranslateSilently(from source: Language, to target: Language) async -> Bool {
        guard let sourceIdentifier = source.appleIdentifier,
              let targetIdentifier = target.appleIdentifier else { return false }
        let status = await LanguageAvailability().status(from: Locale.Language(identifier: sourceIdentifier),
                                                         to: Locale.Language(identifier: targetIdentifier))
        return canTranslateSilently(status)
    }
}

private struct AppleTranslationHost18: ViewModifier {
    @StateObject private var model = AppleTranslationModel.shared

    func body(content: Content) -> some View {
        content.translationTask(model.configuration) { session in
            await model.run(session: session)
        }
    }
}
#endif

/// Attached to the root view; hosts the Apple translation session.
struct AppleTranslationHost: ViewModifier {
    func body(content: Content) -> some View {
        #if canImport(Translation)
        content.modifier(AppleTranslationHost18())
        #else
        content
        #endif
    }
}
