import AVFoundation

final class SpeechService {
    static let shared = SpeechService()

    private let synthesizer = AVSpeechSynthesizer()
    // AVAudioSession calls block; keep them off the main thread, in call order.
    private let queue = DispatchQueue(label: "SpeechService.audio", qos: .userInitiated)

    private init() {}

    func stop() {
        synthesizer.stopSpeaking(at: .immediate)
    }

    func speak(_ text: String, language: Language) {
        stop()
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: language.speechCode)
        utterance.rate = 0.45
        queue.async { [synthesizer] in
            // Capture changes the shared category; restore silent-mode playback each time.
            try? AVAudioSession.sharedInstance().setCategory(.playback, options: .duckOthers)
            try? AVAudioSession.sharedInstance().setActive(true)
            synthesizer.speak(utterance)
        }
    }
}
