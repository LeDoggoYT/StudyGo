import SwiftUI
import SwiftData

struct DecksView: View {
    @Environment(\.modelContext) private var context
    @Environment(StudyContentStore.self) private var content
    @Query(sort: \StudyDeck.created, order: .reverse) private var decks: [StudyDeck]
    @Binding var creating: Bool
    @State private var editing: StudyDeck?
    @State private var deleting: StudyDeck?
    @State private var failed = false
    let testing: Bool
    let start: (StudyDeck) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(testing ? "Probeprüfungen" : "Decks").font(.custom("Inter-Bold", size: 30))
                if !testing {
                    Button("Deck erstellen", systemImage: "plus") { creating = true }
                        .buttonStyle(.borderedProminent)
                }
                if decks.isEmpty {
                    Text(testing ? "Erstelle zuerst ein Deck, um dich zu testen." : "Hier findest du deine gespeicherten Decks.")
                }
                ForEach(decks) { deck in
                    HStack {
                        Button { start(deck) } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(deck.title).font(.headline)
                                Text(testing ? "Test starten" : "Karten: \(deck.cards.count) · Lernen").font(.subheadline)
                            }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        if !testing {
                            Menu {
                                Button("Bearbeiten") { editing = deck }
                                Button("Löschen", role: .destructive) { deleting = deck }
                            } label: { Image(systemName: "ellipsis.circle").font(.title2) }
                        }
                    }.padding().background(.white, in: RoundedRectangle(cornerRadius: 18))
                }
            }.padding(22).frame(maxWidth: 480).frame(maxWidth: .infinity)
        }
        .sheet(item: $editing) { deck in DeckEditor(deck: deck) { editing = nil } }
        .alert("Deck löschen?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button("Löschen", role: .destructive) {
                guard let deleting else { return }
                Task {
                    do { try await content.delete(deleting); self.deleting = nil }
                    catch { failed = true }
                }
            }
            Button("Abbrechen", role: .cancel) {}
        }
        .alert("Löschen fehlgeschlagen", isPresented: $failed) {} message: { Text("Bitte prüfe deine Verbindung und versuche es erneut. Dein Deck wird erst nach erfolgreicher Bestätigung entfernt.") }
    }
}

struct DeckEditor: View {
    @Environment(\.modelContext) private var context
    @Environment(StudyContentStore.self) private var content
    var deck: StudyDeck?
    let finish: () -> Void
    @State private var creationID = UUID()
    @State private var title = ""
    @State private var lines = ""
    @State private var busy = false
    @State private var message = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(deck == nil ? "Neues Deck" : "Deck bearbeiten")
                    .font(.custom("Inter-Bold", size: 28))
                TextField("Deckname", text: $title).textFieldStyle(.roundedBorder)
                Text("Eine Karte pro Zeile, z. B. maison = Haus").font(.subheadline)
                TextEditor(text: $lines).frame(minHeight: 190).padding(8)
                    .background(.white, in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(.gray.opacity(0.3)))
                if !message.isEmpty { Text(message).font(.footnote) }
                HStack {
                    Button("Abbrechen", action: finish)
                    Spacer()
                    Button("Deck speichern") { Task { await save() } }.buttonStyle(.borderedProminent).disabled(busy || content.busy)
                }
            }.padding(22).frame(maxWidth: 480).frame(maxWidth: .infinity)
        }
        .frame(minWidth: 300, minHeight: 350)
        .onAppear {
            if let deck {
                title = deck.title
                lines = deck.cards.map { $0.question + " = " + $0.answer }.joined(separator: "\n")
            }
        }
    }

    private func save() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        var cards: [VocabularyCard] = []
        for line in lines.split(whereSeparator: \.isNewline) {
            let pair = line.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespaces) }
            guard pair.count == 2, !pair.contains("") else {
                message = "Bitte korrigiere diese Zeile: \(line)"
                return
            }
            cards.append(VocabularyCard(question: pair[0], answer: pair[1]))
        }
        guard !name.isEmpty, !cards.isEmpty else { message = "Gib einen Namen und mindestens eine Karte ein."; return }
        // Retain card identities when an existing question/answer pair is unchanged.
        var available = deck?.cards ?? []
        cards = cards.map { card in
            if let i = available.firstIndex(where: { $0.question == card.question && $0.answer == card.answer }) {
                return available.remove(at: i)
            }
            return card
        }
        do { try await content.save(deck: deck, title: name, cards: cards, newID: creationID) }
        catch { message = "Nicht gespeichert. Bitte prüfe deine Verbindung und versuche es erneut."; return }
        creationID = UUID()
        title = ""
        lines = ""
        message = ""
        finish()
    }
}
