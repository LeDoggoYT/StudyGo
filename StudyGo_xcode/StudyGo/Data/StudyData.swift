import Foundation
import SwiftData

struct VocabularySource: Codable, Hashable {
    var name: String
    var unit: String
    var goal: String
    var page: String
    var book: String

    var detail: String {
        [book, unit.isEmpty ? "" : "Unité " + unit, goal, page.isEmpty ? "" : "S. " + page]
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

struct VocabularyCard: Codable, Hashable, Identifiable {
    var id = UUID()
    var question: String
    var answer: String
    var source: VocabularySource?
    var example: String?
}

@Model
final class StudyDeck {
    var cloudID: UUID?
    var cloudBacked: Bool = false
    var title: String
    var cards: [VocabularyCard]
    var created: Date = Date()
    var lastStudied: Date?
    var position: Int = 0

    init(title: String, cards: [VocabularyCard]) {
        self.title = title
        self.cards = cards
    }
}

@Model
final class StudyDay {
    var cloudBacked: Bool = false
    var date: Date
    init(_ date: Date) { self.date = date }
}

enum StudyWeek {
    static var calendar: Calendar {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = .current
        return calendar
    }

    static func days(at now: Date) -> [Date] {
        let calendar = calendar
        guard let start = calendar.dateInterval(of: .weekOfYear, for: now)?.start else { return [] }
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
    }
}

extension ModelContext {
    func recordStudy(_ deck: StudyDeck, advance: Bool, now: Date = .now) throws {
        let today = StudyWeek.calendar.startOfDay(for: now)
        let query = FetchDescriptor<StudyDay>(predicate: #Predicate { $0.date == today })
        if try fetchCount(query) == 0 { insert(StudyDay(today)) }
        deck.lastStudied = now
        if advance { deck.position = (deck.position + 1) % deck.cards.count }
        try save()
    }
}
