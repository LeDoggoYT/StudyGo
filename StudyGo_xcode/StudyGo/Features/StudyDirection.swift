import Foundation
import NaturalLanguage

enum StudyDirection: CaseIterable {
    case forward, reverse

    func orient(_ card: VocabularyCard) -> VocabularyCard {
        guard self == .reverse else { return card }
        var oriented = card
        oriented.question = card.answer
        oriented.answer = card.question
        return oriented
    }
}

struct DeckLanguages {
    let front: String?
    let back: String?

    init(cards: [VocabularyCard], title: String) {
        let sample = cards.prefix(24)
        func detect(_ words: [String]) -> String? {
            let recognizer = NLLanguageRecognizer()
            recognizer.processString(words.joined(separator: ". "))
            guard let best = recognizer.languageHypotheses(withMaximum: 1).first, best.value >= 0.65 else { return nil }
            return best.key.rawValue
        }
        let frontGuess = detect(sample.map(\.question))
        let backGuess = detect(sample.map(\.answer))
        let titleHint = [("französisch", "fr"), ("englisch", "en"), ("italienisch", "it"), ("spanisch", "es")]
            .first { title.localizedStandardContains($0.0) }?.1
        if let hint = titleHint {
            let germanFirst = frontGuess == "de" && backGuess == hint
            front = germanFirst ? "de" : hint
            back = germanFirst ? hint : "de"
        } else {
            front = frontGuess
            back = backGuess
        }
    }

    func label(for direction: StudyDirection) -> String {
        let locale = Locale(identifier: "de_CH")
        let a = front.flatMap { locale.localizedString(forLanguageCode: $0) } ?? "Vorderseite"
        let b = back.flatMap { locale.localizedString(forLanguageCode: $0) } ?? "Rückseite"
        return direction == .forward ? "\(a) → \(b)" : "\(b) → \(a)"
    }
}
