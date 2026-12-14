import SwiftData
import SwiftUI

struct ScanDeckSheet: View {
    @Environment(StudyContentStore.self) private var content
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \StudyDeck.created, order: .reverse) private var decks: [StudyDeck]
    @State private var selectedID: PersistentIdentifier?
    @State private var name = ""
    @State private var unit = ""
    @State private var goal = ""
    @State private var page = ""
    @State private var book = ""
    @State private var expanded = false
    @State private var saving = false
    @State private var error: String?
    @State private var creationID = UUID()
    @State private var cards: [VocabularyCard]
    let saved: (String) -> Void

    init(pairs: [ScanVocabularyPair], saved: @escaping (String) -> Void) {
        _cards = State(initialValue: pairs.map {
            VocabularyCard(question: $0.expression.scanTrimmed, answer: $0.german.scanTrimmed, example: $0.example)
        })
        self.saved = saved
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Voci speichern").font(.custom("Inter-Bold", size: 28, relativeTo: .title))
                        Text(cards.count == 1 ? "1 Lernkarte" : "\(cards.count) Lernkarten")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        destination("Neues Deck erstellen", icon: "plus", id: nil)
                        ForEach(decks) { deck in
                            Divider()
                            destination(deck.title, icon: "rectangle.stack", id: deck.persistentModelID)
                        }
                    }
                    .background(.white, in: RoundedRectangle(cornerRadius: 18))
                    field(selectedID == nil ? "Deckname" : "Name der Voci-Gruppe", text: $name)
                    DisclosureGroup(isExpanded: $expanded) {
                        VStack(alignment: .leading, spacing: 12) {
                            field("Unité", text: $unit)
                            field("Lernziel", text: $goal)
                            field("Seite", text: $page)
                            field("Heft", text: $book)
                        }.padding(.top, 12)
                    } label: {
                        Text("Optionale Angaben").font(.subheadline.weight(.semibold))
                    }
                    .padding(16)
                    .background(.white, in: RoundedRectangle(cornerRadius: 18))
                    if let error { Text(error).font(.callout).foregroundStyle(.red) }
                }.padding(22)
            }
            Divider()
            HStack {
                Button("Abbrechen") { dismiss() }.buttonStyle(.plain)
                Spacer()
                Button(saving ? "Speichert …" : "Speichern") { Task { await save() } }
                    .buttonStyle(.borderedProminent).buttonBorderShape(.capsule).controlSize(.large)
                    .disabled(name.scanTrimmed.isEmpty || content.busy)
            }.padding(18)
        }
        .background(Color(red: 247/255, green: 250/255, blue: 248/255))
        .disabled(saving)
        .interactiveDismissDisabled(saving)
        #if os(macOS)
        .frame(width: 440, height: 510)
        #else
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(26)
        #endif
    }

    private func destination(_ title: String, icon: String, id: PersistentIdentifier?) -> some View {
        Button { selectedID = id } label: {
            HStack(spacing: 12) {
                Image(systemName: icon).frame(width: 28)
                Text(verbatim: title).font(.body.weight(.medium))
                Spacer()
                Image(systemName: selectedID == id ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selectedID == id ? Color.accentColor : Color.secondary)
            }
            .padding(14)
            .background(selectedID == id ? Color.accentColor.opacity(0.1) : .clear,
                        in: RoundedRectangle(cornerRadius: 15))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selectedID == id ? .isSelected : [])
    }

    private func field(_ label: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.subheadline.weight(.medium))
            TextField(label, text: text).textFieldStyle(.plain).padding(12)
                .background(.white, in: RoundedRectangle(cornerRadius: 12))
                .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.quaternary).allowsHitTesting(false) }
        }
    }

    private func save() async {
        let title = name.scanTrimmed
        guard !saving, !title.isEmpty else { return }
        saving = true
        defer { saving = false }
        let source = VocabularySource(name: title, unit: unit.scanTrimmed, goal: goal.scanTrimmed,
                                      page: page.scanTrimmed, book: book.scanTrimmed)
        let batch = cards.map { card in
            var copy = card
            copy.source = source
            return copy
        }
        do {
            if let selectedID {
                guard let deck = decks.first(where: { $0.persistentModelID == selectedID }) else {
                    error = "Dieses Deck ist nicht mehr verfügbar. Wähle ein anderes Deck."
                    return
                }
                try await content.append(batch, to: deck)
                saved(deck.title)
            } else {
                try await content.save(deck: nil, title: title, cards: batch, newID: creationID)
                saved(title)
            }
        } catch {
            self.error = "Speichern fehlgeschlagen. Prüfe deine Verbindung und versuche es erneut."
        }
    }
}
