import SwiftUI
import SwiftData

enum PracticeMode: String, CaseIterable {
    case cards = "Karteikarten"
    case write = "Ausschreiben"
    case speak = "Aussprechen"
    case choose = "Multiple Choice"

    var details: (symbol: String, hint: String, color: Color) {
        switch self {
        case .cards: ("rectangle.on.rectangle", "Aufdecken und selbst einschätzen", Color(red: 0.81, green: 0.95, blue: 0.87))
        case .write: ("pencil.line", "Die Übersetzung eintippen", Color(red: 0.90, green: 0.95, blue: 0.78))
        case .speak: ("waveform", "Nachsprechen und prüfen lassen", Color(red: 0.86, green: 0.90, blue: 0.98))
        case .choose: ("list.bullet.circle", "Die passende Antwort auswählen", Color(red: 0.98, green: 0.89, blue: 0.81))
        }
    }
}

let studyInk = Color(red: 0.055, green: 0.184, blue: 0.153)

struct StudySession: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(StudyContentStore.self) private var content
    let deck: StudyDeck
    let testing: Bool
    @ScaledMetric(relativeTo: .body) private var tileWidth: CGFloat = 152
    @State private var mode: PracticeMode?
    @State private var direction: StudyDirection = .forward
    @State private var languages: DeckLanguages?

    var body: some View {
        Group {
            if !deck.cards.isEmpty, let selected = mode, let languages {
                PracticeRound(deck: deck, testing: testing, mode: selected, direction: direction, languages: languages)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        SessionHeader(title: deck.title)
                        if deck.cards.isEmpty {
                            ContentUnavailableView("Dieses Deck ist leer", systemImage: "rectangle.stack",
                                                   description: Text("Füge zuerst ein Wortpaar hinzu."))
                        } else {
                            modePicker
                        }
                    }.padding(24).frame(maxWidth: 500).frame(maxWidth: .infinity)
                }
            }
        }
        .background(Color(red: 0.97, green: 0.98, blue: 0.97))
        .foregroundStyle(studyInk).tint(studyInk).preferredColorScheme(.light)
        .frame(minWidth: 300, minHeight: 340)
        .onAppear { languages = DeckLanguages(cards: deck.cards, title: deck.title) }
        .disabled(content.busy)
        .interactiveDismissDisabled(content.busy)
    }

    @ViewBuilder private var modePicker: some View {
        let cards = deck.cards
        let answerKey: KeyPath<VocabularyCard, String> = direction == .forward ? \.answer : \.question
        let firstAnswer = cards.first?[keyPath: answerKey].studyAnswer
        let hasAlternatives = cards.contains { $0[keyPath: answerKey].studyAnswer != firstAnswer }
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 12) {
                Text("\(deck.cards.count) Voci").font(.subheadline.weight(.semibold))
                Text(testing ? "Probeprüfung" : "Wie möchtest du üben?")
                    .font(.custom("Inter-Bold", size: 33, relativeTo: .largeTitle))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Image("Fino").resizable().scaledToFit().frame(maxWidth: 100)
                .accessibilityHidden(true)
        }.padding(22).frame(maxWidth: .infinity, alignment: .leading)
            .background(LinearGradient(colors: [Color(red: 0.85, green: 0.96, blue: 0.80),
                                                Color(red: 0.76, green: 0.93, blue: 0.87)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: 26))
        if let languages, let first = cards.first {
            VStack(alignment: .leading, spacing: 6) {
                Picker("Lernrichtung", selection: $direction) {
                    ForEach(StudyDirection.allCases, id: \.self) { option in
                        Text(languages.label(for: option)).tag(option)
                    }
                }.pickerStyle(.menu)
                let example = direction.orient(first)
                Text("\(example.question) → \(example.answer)").font(.subheadline).foregroundStyle(.secondary)
            }
        }
        if testing {
            Button("Probeprüfung starten") { mode = .write }.buttonStyle(PracticeActionStyle())
        } else {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: tileWidth), spacing: 12)], spacing: 12) {
            ForEach(PracticeMode.allCases, id: \.self) { option in
                let unavailable = option == .choose && !hasAlternatives
                Button { mode = option } label: {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Image(systemName: option.details.symbol).font(.title2.weight(.semibold))
                                .frame(width: 44, height: 44)
                                .background(option.details.color, in: RoundedRectangle(cornerRadius: 13))
                            Spacer()
                            Image(systemName: "arrow.up.right").font(.caption.bold()).accessibilityHidden(true)
                        }
                        VStack(alignment: .leading, spacing: 5) {
                            Text(option.rawValue).font(.headline)
                            Text(unavailable ? "Braucht zwei verschiedene Antworten" : option.details.hint)
                                .font(.subheadline).foregroundStyle(.secondary)
                        }.fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }.padding(16).frame(maxWidth: .infinity, minHeight: 154, maxHeight: .infinity, alignment: .topLeading)
                        .background(.white, in: RoundedRectangle(cornerRadius: 20))
                        .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(studyInk.opacity(0.09)))
                }.buttonStyle(.plain).disabled(unavailable).opacity(unavailable ? 0.65 : 1)
            }
        }
        }
    }
}

private struct PracticeRound: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(StudyContentStore.self) private var content
    let deck: StudyDeck
    let testing: Bool
    let mode: PracticeMode
    let direction: StudyDirection
    let languages: DeckLanguages
    @State private var cards: [VocabularyCard] = []
    @State private var index = 0
    @State private var score = 0
    @State private var revealed = false
    @State private var voice = StudyVoice()
    @State private var response = ""
    @State private var choices: [String] = []
    @State private var eventID = UUID()
    @State private var pendingVerdict: AnswerVerdict?
    @State private var reviewTask: Task<Void, Never>?
    @State private var reviewIssue: String?
    @State private var date = Date.now
    @State private var saving = false
    @State private var failed = false
    @State private var feedback: AnswerVerdict?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                SessionHeader(title: deck.title)
                if cards.indices.contains(index) {
                    let card = cards[index]
                    PracticeProgress(mode: testing ? "Probeprüfung" : mode.rawValue, index: index, count: cards.count)
                    PracticeWordCard(card: card, mode: mode, revealed: revealed, answered: feedback != nil)
                        .contentTransition(.opacity)
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: revealed)
                    let backVisible = mode == .cards && revealed
                    let originalBack = (direction == .reverse) != backVisible
                    let audioText = backVisible ? card.answer : card.question
                    let language = voice.language(for: audioText, hint: originalBack ? languages.back : languages.front)
                    HStack {
                        Button("Wort vorlesen", systemImage: "speaker.wave.2") {
                            voice.read(audioText, language: language)
                        }.buttonStyle(.bordered)
                        Menu {
                            Picker("Sprache", selection: $voice.overrideLanguage) {
                                Text("Automatisch").tag("")
                                Text("Französisch").tag("fr-FR")
                                Text("Englisch").tag("en-GB")
                                Text("Deutsch").tag("de-DE")
                                Text("Italienisch").tag("it-IT")
                                Text("Spanisch").tag("es-ES")
                            }
                        } label: { Image(systemName: "globe") }.accessibilityLabel("Sprache für Audio wählen")
                    }.disabled(voice.recording)
                    if let feedback {
                        PracticeCorrection(verdict: feedback, response: response, solution: mode == .speak ? card.question : card.answer, spoken: mode == .speak)

                    } else if reviewTask != nil {
                        HStack { ProgressView(); Text("Die KI prüft deine Antwort …") }
                            .accessibilityElement(children: .combine)
                    } else if let reviewIssue {
                        VStack(alignment: .leading, spacing: 12) {
                            Label("KI-Prüfung offen", systemImage: "sparkles").font(.headline)
                            Text(reviewIssue)
                            LabeledContent("Deine Antwort", value: response)
                            LabeledContent("Musterlösung", value: mode == .speak ? card.question : card.answer)
                            Button("Erneut prüfen") { checkAnswer(response) }
                            if mode == .speak {
                                Button("Neu aufnehmen") {
                                    self.reviewIssue = nil
                                    response = ""
                                }.buttonStyle(.bordered)
                            }
                            Button("Ohne Punkt weiter") { submit(AnswerVerdict(correct: false, explanation: nil)) }
                                .buttonStyle(.bordered)
                        }.padding(18).background(.white, in: RoundedRectangle(cornerRadius: 18))
                    } else {
                        switch mode {
                        case .cards:
                            EmptyView() // Card actions stay within reach in the footer.
                        case .speak:
                            PronunciationPractice(voice: voice, language: language, onTranscript: checkAnswer).id(card.id)
                        case .write:
                            TextField("Deine Übersetzung", text: $response)
                                .textFieldStyle(.plain).padding(16).background(.white, in: RoundedRectangle(cornerRadius: 14))
                                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(studyInk.opacity(0.22)))
                                .autocorrectionDisabled()
                                .onSubmit { checkAnswer(response) }
                                .disabled(pendingVerdict != nil)
                        case .choose:
                            VStack(spacing: 9) {
                                ForEach(Array(choices.enumerated()), id: \.element) { number, answer in
                                    ChoiceAnswerRow(number: number, answer: answer) { checkAnswer(answer) }
                                        .disabled(pendingVerdict != nil)
                                }
                            }
                        }
                    }
                } else if !cards.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        Image(systemName: "flag.checkered").font(.largeTitle)
                        Text(testing ? "Testergebnis" : "Runde geschafft!").font(.largeTitle.bold())
                        Text("\(score) von \(cards.count) richtig").font(.title2.monospacedDigit())
                    }.padding(24).frame(maxWidth: .infinity, alignment: .leading)
                        .background(PracticeMode.cards.details.color, in: RoundedRectangle(cornerRadius: 24))
                    Button("Fertig") { dismiss() }
                }
            }

            .padding(.horizontal, 22).padding(.vertical, 18)
                .frame(maxWidth: 500).frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if cards.indices.contains(index), reviewTask == nil, reviewIssue == nil || feedback != nil {
                if feedback != nil {
                    PracticeFooterButton(title: index + 1 == cards.count ? "Ergebnis ansehen" : "Nächstes Wort",
                                         symbol: "arrow.right", action: next)
                } else if mode == .cards {
                    if revealed {
                        assessment
                    } else {
                        PracticeFooterButton(title: "Karte umdrehen",
                                             symbol: "arrow.triangle.2.circlepath") {
                            revealed = true
                        }
                    }
                } else if mode == .write {
                    PracticeFooterButton(title: "Antwort prüfen", symbol: "checkmark", action: { checkAnswer(response) })
                        .disabled(response.studyAnswer.isEmpty || pendingVerdict != nil)
                        .opacity(response.studyAnswer.isEmpty ? 0.5 : 1)
                }
            }
        }
        .buttonStyle(PracticeActionStyle()).controlSize(.large)
            .disabled(saving)
            .onAppear {
                guard cards.isEmpty else { return }
                let snapshot = direction == .forward ? deck.cards : deck.cards.map(direction.orient)
                let start = testing || !snapshot.indices.contains(deck.position) ? 0 : deck.position
                cards = start == 0 ? snapshot : Array(snapshot[start...] + snapshot[..<start])
                prepareChoices()
            }
            .onDisappear { reviewTask?.cancel(); voice.stop() }
            .alert("Fortschritt konnte nicht gespeichert werden.", isPresented: $failed) {
                Button("Erneut versuchen") { if let pendingVerdict { submit(pendingVerdict) } }
                Button("Schliessen", role: .cancel) { dismiss() }
            }
    }

    private var assessment: some View {
        HStack(spacing: 10) {
            Button { submit(AnswerVerdict(correct: false, explanation: nil)) } label: {
                Label("Noch üben", systemImage: "arrow.counterclockwise").frame(maxWidth: .infinity)
            }.buttonStyle(.bordered)
            Button { submit(AnswerVerdict(correct: true, explanation: nil)) } label: {
                Label("Gewusst", systemImage: "checkmark").frame(maxWidth: .infinity)
            }.buttonStyle(PracticeActionStyle())
        }.padding(.horizontal, 22).padding(.vertical, 10)
            .frame(maxWidth: 500).frame(maxWidth: .infinity).background(.regularMaterial)
    }

    private func prepareChoices() {
        guard mode == .choose, cards.indices.contains(index) else { return }
        let answer = cards[index].answer
        var seen = Set([answer.studyAnswer])
        let others = cards.shuffled().map(\.answer).filter { seen.insert($0.studyAnswer).inserted }
        choices = ([answer] + others.prefix(3)).shuffled()
    }

    private func checkAnswer(_ answer: String) {
        guard reviewTask == nil, pendingVerdict == nil, feedback == nil, !saving,
              !answer.studyAnswer.isEmpty, cards.indices.contains(index) else { return }
        let card = cards[index]
        response = answer
        reviewIssue = nil
        reviewTask = Task {
            defer { reviewTask = nil }
            do {
                let verdict = try await VocabularyReview.check(card: card, answer: answer, spoken: mode == .speak)
                try Task.checkCancellation()
                submit(verdict)
            } catch {
                guard !Task.isCancelled else { return }
                reviewIssue = (error as? VocabularyReview.Failure)?.errorDescription
                    ?? "Die KI-Prüfung konnte nicht abgeschlossen werden."
            }
        }
    }

    private func submit(_ verdict: AnswerVerdict) {
        guard !saving, feedback == nil, cards.indices.contains(index) else { return }
        if pendingVerdict == nil {
            pendingVerdict = verdict
            date = .now
        }
        saving = true
        Task {
            defer { saving = false }
            do {
                try await content.record(deck, cardID: cards[index].id, correct: verdict.correct,
                                         testing: testing, eventID: eventID, now: date)
                if verdict.correct { score += 1 }
                if mode == .cards { next() } else { feedback = verdict }
            } catch {
                context.rollback()
                failed = true
            }
        }
    }

    private func next() {
        voice.stop()
        index += 1
        eventID = UUID()
        pendingVerdict = nil
        reviewIssue = nil
        feedback = nil
        revealed = false
        response = ""
        prepareChoices()
    }
}
