import SwiftUI
import Translation

// Apple's offline translation (Translation framework, iOS 18+).
// API quirk: a TranslationSession is only handed out through the .translationTask view
// modifier, so a "bridge" is needed: the model keeps the request and a continuation,
// and the AppleTranslationHost modifier (attached to the root view) performs the translation.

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

/// What the wizard step / Account row show for the pair's Apple language pack.
enum OfflinePackState: String, Equatable {
    case hidden, notDownloaded, downloaded
}

/// What the pack UI shows: the offer, a spinner while the system downloads, or the finished state.
enum OfflinePackUI: Equatable {
    case offer, downloading, downloaded
}

/// Pairs whose download the user started. iOS gives no progress API and `prepareTranslation` ends when
/// its view goes away, so the UI shows "Downloading…" from this set until the pack reads as installed.
@MainActor
final class OfflinePackDownloads: ObservableObject {
    static let shared = OfflinePackDownloads()

    @Published private(set) var requested: Set<String> = []

    static func key(from source: Language, to target: Language) -> String { "\(source.code)-\(target.code)" }

    func markRequested(from source: Language, to target: Language) {
        requested.insert(Self.key(from: source, to: target))
    }

    func isRequested(from source: Language, to target: Language) -> Bool {
        requested.contains(Self.key(from: source, to: target))
    }
}

enum AppleTranslationAvailability {
    static func ui(_ state: OfflinePackState, requested: Bool) -> OfflinePackUI {
        switch state {
        case .downloaded: .downloaded
        case .notDownloaded where requested: .downloading
        case .notDownloaded, .hidden: .offer
        }
    }

    /// Re-reads the status every 2 s until the pack is installed or the task is cancelled; returns the last state.
    static func waitUntilInstalled(from source: Language, to target: Language) async -> OfflinePackState {
        var state = await packState(from: source, to: target)
        while state == .notDownloaded {
            guard (try? await Task.sleep(for: .seconds(2))) != nil else { break }
            state = await packState(from: source, to: target)
        }
        return state
    }

    /// Only an installed pack is used for silent translation. Packs are downloaded only via the explicit
    /// offer (wizard / Account), where the dialog is presented from that view's own `.translationTask`:
    /// presenting it from the root host crashes with an `_setSheetConfiguration:` NSInvalidArgumentException
    /// while another sheet (Add Word, scanner) is up. Missing packs go to the web providers instead.
    static func canTranslateSilently(_ status: LanguageAvailability.Status) -> Bool {
        status == .installed
    }

    static func canTranslateSilently(from source: Language, to target: Language) async -> Bool {
        guard let (sourceLanguage, targetLanguage) = languages(source, target) else { return false }
        let status = await LanguageAvailability().status(from: sourceLanguage, to: targetLanguage)
        return canTranslateSilently(status)
    }

    static func packState(_ status: LanguageAvailability.Status) -> OfflinePackState {
        switch status {
        case .installed: .downloaded
        case .supported: .notDownloaded
        case .unsupported: .hidden
        @unknown default: .hidden
        }
    }

    static func packState(from source: Language, to target: Language) async -> OfflinePackState {
        #if DEBUG
        if let config = UITestLaunchConfiguration.current { return config.offlinePack.state }
        #endif
        guard let (sourceLanguage, targetLanguage) = languages(source, target) else { return .hidden }
        return packState(await LanguageAvailability().status(from: sourceLanguage, to: targetLanguage))
    }

    /// nil for a pair without Apple identifiers, and under UI tests (the simulator has no Translation).
    static func downloadConfiguration(from source: Language, to target: Language) -> TranslationSession.Configuration? {
        #if DEBUG
        if UITestLaunchConfiguration.current != nil { return nil }
        #endif
        guard let (sourceLanguage, targetLanguage) = languages(source, target) else { return nil }
        return TranslationSession.Configuration(source: sourceLanguage, target: targetLanguage)
    }

    /// Shows the system download dialog; cancel and errors are fine, the status is re-read afterwards.
    @MainActor
    static func download(with session: TranslationSession, from source: Language, to target: Language) async -> OfflinePackState {
        try? await session.prepareTranslation()
        let state = await packState(from: source, to: target)
        AppLog.shared.log(.translationPackDownload, [.termLanguage: .name(source.code),
                                                      .targetLanguage: .name(target.code),
                                                      .status: .name(state)])
        return state
    }

    private static func languages(_ source: Language, _ target: Language) -> (Locale.Language, Locale.Language)? {
        guard let sourceIdentifier = source.appleIdentifier,
              let targetIdentifier = target.appleIdentifier else { return nil }
        return (Locale.Language(identifier: sourceIdentifier), Locale.Language(identifier: targetIdentifier))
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

/// Attached to the root view; hosts the Apple translation session.
struct AppleTranslationHost: ViewModifier {
    func body(content: Content) -> some View {
        content.modifier(AppleTranslationHost18())
    }
}
