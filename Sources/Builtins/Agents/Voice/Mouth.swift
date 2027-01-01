import AVFoundation
import NaturalLanguage

/// Says words aloud, one text at a time.
@MainActor
protocol Speaking: AnyObject {
    /// Returns once `words` were said, or stopped.
    func say(_ words: String) async
    func stop()
}

/// The Mac's own voices. Each text is said by the best voice the Mac has for its language.
@MainActor
final class Mouth: NSObject, Speaking, AVSpeechSynthesizerDelegate {
    private lazy var synthesizer = {
        let synthesizer = AVSpeechSynthesizer()
        synthesizer.delegate = self
        return synthesizer
    }()
    private var saying: (words: ObjectIdentifier, done: CheckedContinuation<Void, Never>)?
    private var voices: [String: String] = [:]   // by language
    private var stops = 0

    func say(_ words: String) async {
        let stops = stops
        let utterance = AVSpeechUtterance(string: words)
        utterance.voice = await voice(for: words)
        guard stops == self.stops else { return }
        await withCheckedContinuation {
            saying = (ObjectIdentifier(utterance), $0)
            synthesizer.speak(utterance)
        }
    }

    func stop() {
        stops += 1
        synthesizer.stopSpeaking(at: .immediate)
        end(saying?.words)
    }

    private func end(_ words: ObjectIdentifier?) {
        guard let saying, saying.words == words else { return }
        self.saying = nil
        saying.done.resume()
    }
    nonisolated func speechSynthesizer(_: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let words = ObjectIdentifier(utterance)
        Task { @MainActor in end(words) }
    }

    private func voice(for words: String) async -> AVSpeechSynthesisVoice? {
        let language = ChatTranslation.language(
            [.text(AttributedString(words), heading: nil)], Locale.preferredLanguages)
        guard let code = language?.languageCode?.identifier else { return nil }
        if voices[code] == nil { voices[code] = await Self.best(code) }
        return voices[code].flatMap(AVSpeechSynthesisVoice.init(identifier:))
    }

    /// The voice the Mac has for the language, or a better one the user got in System Settings. The first look at them
    /// all takes a while, so not on the main thread.
    private nonisolated static func best(_ code: String) async -> String? {
        let own = Locale.preferredLanguages.first { Locale.Language(identifier: $0).languageCode?.identifier == code }
        let usual = AVSpeechSynthesisVoice(language: own ?? code) ?? AVSpeechSynthesisVoice(language: code)
        let all = AVSpeechSynthesisVoice.speechVoices().filter {
            Locale.Language(identifier: $0.language).languageCode?.identifier == code
        }
        let best = all.max { $0.quality.rawValue < $1.quality.rawValue }
        guard let usual else { return best?.identifier }
        return best.map { $0.quality.rawValue > usual.quality.rawValue ? $0.identifier : usual.identifier }
    }
}
