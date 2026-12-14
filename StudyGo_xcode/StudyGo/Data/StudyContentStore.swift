import Foundation
import Observation
import SwiftData

/// Supabase is authoritative for accounts. SwiftData is a replaceable display cache.
@MainActor @Observable
final class StudyContentStore {
    private(set) var busy = false
    private(set) var message: String?
    private var context: ModelContext?
    private var account: AccountStore?
    private var identity = "local"
    private var active = true
    private(set) var lastSynced: Date?

    func configure(context: ModelContext, account: AccountStore, identity: String) {
        self.context = context
        self.account = account
        self.identity = identity
        active = true
    }
    func stop() { active = false }
    private func check() throws {
        guard active, identity == "local" || account?.identity == identity else { throw URLError(.cancelled) }
    }
    private func request(_ path: String, method: String = "GET", body: [String: Any]? = nil,
                         prefer: String? = nil) async throws -> Data {
        try check()
        guard let account else { throw URLError(.userAuthenticationRequired) }
        let result = try await account.studyRequest(path, method: method, body: body, prefer: prefer)
        try check()
        return result
    }
    private struct DeckRow: Decodable {
        let id: UUID
        let title: String
        let cards: [VocabularyCard]
        let created: Double
        let last_studied: Double?
        let position: Int
    }
    private func decodeDeck(_ data: Data) throws -> DeckRow {
        if let row = try? JSONDecoder().decode(DeckRow.self, from: data) { return row }
        let rows = try JSONDecoder().decode([DeckRow].self, from: data)
        guard rows.count == 1, let row = rows.first else { throw URLError(.cannotParseResponse) }
        return row
    }
    private struct DayRow: Decodable { let day: String }
    private func cardsJSON(_ cards: [VocabularyCard]) throws -> Any {
        try JSONSerialization.jsonObject(with: JSONEncoder().encode(cards))
    }
    private func dayKey(_ date: Date) -> String {
        let c = StudyWeek.calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }
    private func dayDate(_ key: String) throws -> Date {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, let date = StudyWeek.calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) else { throw URLError(.cannotParseResponse) }
        return date
    }
    private func pages<T: Decodable>(_ table: String, order: String, type: T.Type) async throws -> [T] {
        var rows: [T] = []
        var offset = 0
        while true {
            let data = try await request("\(table)?user_id=eq.\(identity)&select=*&order=\(order)&limit=500&offset=\(offset)")
            let page = try JSONDecoder().decode([T].self, from: data)
            rows += page
            if page.count < 500 { return rows }
            offset += page.count
        }
    }
    func reload() async {
        guard !busy, let context, identity != "local" else { return }
        busy = true
        defer { busy = false }
        do {
            try check()
            // Import only pre-cloud rows. Never re-upload a cache row deleted on another device.
            for deck in try context.fetch(FetchDescriptor<StudyDeck>()) where !deck.cloudBacked {
                if deck.cloudID == nil { deck.cloudID = UUID(); try context.save() }
                guard !deck.cards.isEmpty else { continue }
                _ = try await request("study_decks?on_conflict=user_id,id", method: "POST",
                    body: ["user_id": identity, "id": deck.cloudID!.uuidString, "title": deck.title,
                           "cards": try cardsJSON(deck.cards), "created": deck.created.timeIntervalSince1970,
                           "last_studied": deck.lastStudied.map { $0.timeIntervalSince1970 as Any } ?? NSNull(),
                           "position": max(0, min(deck.position, deck.cards.count - 1))],
                    prefer: "resolution=ignore-duplicates,return=minimal")
                deck.cloudBacked = true
                try context.save()
            }
            for day in try context.fetch(FetchDescriptor<StudyDay>()) where !day.cloudBacked {
                _ = try await request("study_days?on_conflict=user_id,day", method: "POST",
                    body: ["user_id": identity, "day": dayKey(day.date)], prefer: "resolution=ignore-duplicates,return=minimal")
                day.cloudBacked = true
                try context.save()
            }
            // Download completely before changing the cache. A failed page cannot erase data.
            let decks = try await pages("study_decks", order: "id.asc", type: DeckRow.self)
            let days = try await pages("study_days", order: "day.asc", type: DayRow.self)
            let dates = try days.map { try dayDate($0.day) }
            try check()
            let local = try context.fetch(FetchDescriptor<StudyDeck>())
            let remoteIDs = Set(decks.map(\.id))
            for deck in local where deck.cloudBacked && !remoteIDs.contains(deck.cloudID ?? UUID()) { context.delete(deck) }
            for row in decks {
                let deck = local.first { $0.cloudID == row.id } ?? StudyDeck(title: row.title, cards: row.cards)
                if deck.modelContext == nil { context.insert(deck) }
                apply(row, to: deck)
            }
            for day in try context.fetch(FetchDescriptor<StudyDay>()) where day.cloudBacked { context.delete(day) }
            for date in dates {
                let day = StudyDay(date); day.cloudBacked = true; context.insert(day)
            }
            try context.save()
            message = nil
            lastSynced = .now
        } catch {
            context.rollback()
            message = "Deine Kontodaten konnten nicht vollständig geladen werden. Angezeigt wird die letzte lokale Kopie. Zum Speichern brauchst du eine Verbindung."
        }
    }
    func importGuestData() async {
        guard !busy, identity != "local" else { return }
        busy = true
        do {
            try check()
            let guest = try ModelContainer(for: StudyDeck.self, StudyDay.self)
            let source = guest.mainContext
            for deck in try source.fetch(FetchDescriptor<StudyDeck>()) where !deck.cards.isEmpty {
                if deck.cloudID == nil { deck.cloudID = UUID(); try source.save() }
                _ = try await request("study_decks?on_conflict=user_id,id", method: "POST",
                    body: ["user_id": identity, "id": deck.cloudID!.uuidString, "title": deck.title,
                           "cards": try cardsJSON(deck.cards), "created": deck.created.timeIntervalSince1970,
                           "last_studied": deck.lastStudied.map { $0.timeIntervalSince1970 as Any } ?? NSNull(),
                           "position": max(0, min(deck.position, deck.cards.count - 1))],
                    prefer: "resolution=ignore-duplicates,return=minimal")
            }
            for day in try source.fetch(FetchDescriptor<StudyDay>()) {
                _ = try await request("study_days?on_conflict=user_id,day", method: "POST",
                    body: ["user_id": identity, "day": dayKey(day.date)], prefer: "resolution=ignore-duplicates,return=minimal")
            }
            busy = false
            await reload()
        } catch {
            busy = false
            message = "Die Übernahme wurde nicht vollständig abgeschlossen. Deine Gastdaten bleiben erhalten. Du kannst sie erneut übernehmen; bereits übernommene Decks werden nicht doppelt angelegt."
        }
    }
    private func apply(_ row: DeckRow, to deck: StudyDeck) {
        deck.cloudID = row.id
        deck.cloudBacked = true
        deck.title = row.title
        deck.cards = row.cards
        deck.created = Date(timeIntervalSince1970: row.created)
        deck.lastStudied = row.last_studied.map { Date(timeIntervalSince1970: $0) }
        deck.position = max(0, min(row.position, max(0, row.cards.count - 1)))
    }
    func save(deck: StudyDeck?, title: String, cards: [VocabularyCard], newID: UUID = UUID()) async throws {
        guard !busy, let context else { throw AuthFailure(message: "Bitte warte, bis deine Lerninhalte geladen sind.") }
        busy = true; defer { busy = false }
        try check()
        let value = deck ?? StudyDeck(title: title, cards: cards)
        if identity != "local" {
            let id = value.cloudID ?? newID
            let data = try await request("rpc/save_study_deck", method: "POST",
                body: ["p_id": id.uuidString, "p_title": title, "p_cards": try cardsJSON(cards), "p_created": value.created.timeIntervalSince1970])
            let row = try decodeDeck(data)
            apply(row, to: value)
        } else {
            value.title = title; value.cards = cards; value.position = min(value.position, cards.count - 1)
        }
        if value.modelContext == nil { context.insert(value) }
        do { try context.save() } catch { context.rollback(); throw error }
        message = nil
    }
    func append(_ cards: [VocabularyCard], to deck: StudyDeck) async throws {
        guard !busy, let context, deck.modelContext === context else {
            throw AuthFailure(message: "Das Deck ist gerade nicht verfügbar.")
        }
        try check()
        busy = true
        defer { busy = false }
        if identity == "local" {
            let existing = Set(deck.cards.map(\.id))
            deck.cards.append(contentsOf: cards.filter { !existing.contains($0.id) })
        } else {
            guard let id = deck.cloudID, deck.cloudBacked else {
                throw AuthFailure(message: "Dieses Deck muss zuerst mit deinem Konto abgeglichen werden.")
            }
            let data = try await request("rpc/append_study_cards", method: "POST",
                body: ["p_id": id.uuidString, "p_cards": try cardsJSON(cards)])
            apply(try decodeDeck(data), to: deck)
        }
        do { try context.save() } catch { context.rollback(); throw error }
        message = nil
    }

    func delete(_ deck: StudyDeck) async throws {
        guard !busy, let context else { throw AuthFailure(message: "Bitte warte, bis deine Lerninhalte geladen sind.") }
        busy = true; defer { busy = false }
        try check()
        if identity != "local" {
            guard let id = deck.cloudID, deck.cloudBacked else { throw AuthFailure(message: "Dieses Deck muss zuerst mit deinem Konto abgeglichen werden.") }
            _ = try await request("study_decks?user_id=eq.\(identity)&id=eq.\(id.uuidString)", method: "DELETE")
        }
        context.delete(deck)
        do { try context.save() } catch { context.rollback(); throw error }
    }
    func record(_ deck: StudyDeck, cardID: UUID, correct: Bool, testing: Bool, eventID: UUID, now: Date = .now) async throws {
        guard !busy, let context else { throw AuthFailure(message: "Bitte warte, bis deine Lerninhalte geladen sind.") }
        busy = true; defer { busy = false }
        try check()
        if identity == "local" { try context.recordStudy(deck, advance: !testing, now: now); return }
        guard let id = deck.cloudID, deck.cloudBacked else { throw AuthFailure(message: "Dieses Deck muss zuerst mit deinem Konto abgeglichen werden.") }
        let data = try await request("rpc/record_study_answer", method: "POST",
            body: ["p_id": eventID.uuidString, "p_deck_id": id.uuidString, "p_card_id": cardID.uuidString,
                   "p_correct": correct, "p_testing": testing, "p_day": dayKey(now), "p_answered_at": now.timeIntervalSince1970])
        let row = try decodeDeck(data)
        apply(row, to: deck)
        let date = StudyWeek.calendar.startOfDay(for: now)
        if try context.fetch(FetchDescriptor<StudyDay>(predicate: #Predicate { $0.date == date })).isEmpty {
            let day = StudyDay(date); day.cloudBacked = true; context.insert(day)
        }
        do { try context.save() } catch { context.rollback(); throw error }
    }
}
