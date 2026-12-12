import Foundation

enum TranslationProviderID: Equatable { case apple, myMemory }

enum TranslationProviderFactory {
    /// Beta order. Google was removed; it can return via a server proxy (translation-providers.md).
    static let translateOrder: [TranslationProviderID] = [.apple, .myMemory]

    static func make(_ id: TranslationProviderID) -> any TranslationService {
        switch id {
        case .apple: AppleTranslationProvider()
        case .myMemory: MyMemoryTranslator()
        }
    }

    static func translationChain() -> [any TranslationService] { translateOrder.map(make) }
}

/// Apple offline translation (installed packs only). Throws when skipped so the chain moves on.
struct AppleTranslationProvider: TranslationService {
    func translate(_ text: String, from source: Language, to target: Language) async throws -> String {
        // The Translation framework does not work in the simulator and shows
        // a system error screen over the app, so this path is disabled entirely.
        #if canImport(Translation) && !targetEnvironment(simulator)
        guard await AppleTranslationAvailability.canTranslateSilently(from: source, to: target) else {
            throw TranslationError.badResponse
        }
        return try await Translator.withTimeout(seconds: 4) {
            try await AppleTranslationModel.shared.translate(text, from: source, to: target)
        }
        #else
        throw TranslationError.badResponse
        #endif
    }
}
