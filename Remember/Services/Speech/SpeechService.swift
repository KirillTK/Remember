import AVFoundation

final class SpeechService {
    static let shared = SpeechService()

    private let synthesizer = AVSpeechSynthesizer()
    // AVAudioSession calls block; keep them off the main thread, in call order.
    private let queue = DispatchQueue(label: "SpeechService.audio", qos: .userInitiated)

    private init() {}

    // Sync so a speak queued earlier can't play after stop, and callers can reconfigure the session right after.
    func stop() {
        queue.sync { _ = synthesizer.stopSpeaking(at: .immediate) }
    }

    /// Speaks on a user tap (the pronounce button); counted in analytics, unlike `speak`.
    @MainActor func pronounce(_ text: String, language: Language) {
        AppLog.shared.log(.wordPronounced)
        speak(text, language: language)
    }

    func speak(_ text: String, language: Language) {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: language.speechCode)
        utterance.rate = 0.45
        queue.async { [synthesizer] in
            synthesizer.stopSpeaking(at: .immediate)
            // Capture changes the shared category; restore silent-mode playback each time.
            try? AVAudioSession.sharedInstance().setCategory(.playback, options: .duckOthers)
            try? AVAudioSession.sharedInstance().setActive(true)
            synthesizer.speak(utterance)
        }
    }
}
