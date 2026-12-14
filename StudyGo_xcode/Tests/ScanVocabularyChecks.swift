import Foundation

@main
struct ScanVocabularyChecks {
    static func main() async throws {
        typealias Fragment = ScanRecognition.Fragment
        var columns = [
            [1: [Fragment(text: "Le terrain fait neuf", y: 0.074, height: 0.013)],
             2: [Fragment(text: "mètres de large.", y: 0.089, height: 0.013),
                 Fragment(text: "pratiquer un sport", y: 0.107, height: 0.013)]],
            [1: [Fragment(text: "Das Spielfeld ist neun", y: 0.073, height: 0.013),
                 Fragment(text: "Meter breit.", y: 0.086, height: 0.013)],
             2: [Fragment(text: "eine Sportart ausüben", y: 0.103, height: 0.013)]]
        ]
        ScanRecognition.alignWrappedCells(&columns, bands: [1, 2])
        precondition(columns[0][1]?.last?.text == "mètres de large.")
        precondition(columns[0][2]?.map(\.text) == ["pratiquer un sport"])

        let scan = """
        Voci
        | Français | Deutsch | Beispiel |
        | Le terrain fait neuf | Das Spielfeld ist neun Meter breit. | |
        | mètres de large. pratiquer un sport | eine Sportart ausüben | Je pratique le judo depuis trois ans. |
        | une équipe de six joueurs | eine Mannschaft mit sechs Spielern | |
        """
        var result = try await ScanStudyAnalysis.analyze(scan, as: .vocabulary)
        precondition(result.vocabularyPairs.count == 3)
        precondition(result.vocabularyPairs[0].expression == "Le terrain fait neuf mètres de large.")
        precondition(result.vocabularyPairs[0].example == nil)
        precondition(result.vocabularyPairs[1].expression == "pratiquer un sport")
        precondition(result.vocabularyPairs[1].example == "Je pratique le judo depuis trois ans.")
        result.vocabularyPairs[1].expression = "faire du sport"
        result.vocabularyPairs[1].german = "Sport treiben"
        result.vocabularyPairs[1].example = nil
        precondition(result.vocabularyPairs[1] == ScanVocabularyPair(language: .french, expression: "faire du sport", german: "Sport treiben"))
        precondition(result.vocabularyPairs[2].expression == "une équipe de six joueurs")
        precondition(result.text == scan)
        print("Voci checks passed")
    }
}
