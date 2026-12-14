import AVFoundation
import NaturalLanguage
import SwiftUI

@Observable
final class StudyVoice {
    private let synthesizer = AVSpeechSynthesizer()
    var recording = false
    var overrideLanguage = ""

    func language(for text: String, hint: String?) -> String {
        if !overrideLanguage.isEmpty { return overrideLanguage }
        let code = hint ?? NLLanguageRecognizer.dominantLanguage(for: text)?.rawValue ?? "de"
        return ["fr": "fr-FR", "de": "de-DE", "en": "en-GB", "it": "it-IT", "es": "es-ES"][code] ?? code
    }

    func read(_ text: String, language: String) {
        guard !recording else { return }
        stop()
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: language)
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 0.86
        synthesizer.speak(utterance)
    }

    func stop() { synthesizer.stopSpeaking(at: .immediate) }
}
