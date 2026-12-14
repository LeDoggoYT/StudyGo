import Foundation

@MainActor final class MemorySessionVault: AuthSessionStorage {
    var value: AuthSession?
    func read() -> AuthSession? { value }
    func save(_ session: AuthSession) throws { value = session }
    func clear() throws { value = nil }
}

final class MockSupabase: URLProtocol, @unchecked Sendable {
    static let lock = NSLock()
    static var responder: ((URLRequest) throws -> (Int, Data))!
    static var captured: [URLRequest] = []
    static func configure(_ handler: @escaping (URLRequest) throws -> (Int, Data)) {
        lock.lock(); defer { lock.unlock() }
        captured = []
        responder = handler
    }
    static var requests: [URLRequest] {
        lock.lock(); defer { lock.unlock() }
        return captured
    }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.lock.lock()
        Self.captured.append(request)
        let handler = Self.responder!
        Self.lock.unlock()
        do {
            let (status, data) = try handler(request)
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil,
                                           headerFields: ["Content-Type": "application/json"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() {}
}

import SwiftData

final class FakeStudyAPI {
    var rows: [[String: Any]] = []
    var days: [[String: Any]] = []
    var offline = false
    var loseSaveResponse = false
    var imports = 0
    func data(_ value: Any) -> Data { try! JSONSerialization.data(withJSONObject: value) }
    func handle(_ request: URLRequest) throws -> (Int, Data) {
        if offline { throw URLError(.notConnectedToInternet) }
        let path = request.url!.path
        let body = SupabaseAccountChecksBody.body(request)
        if path.hasSuffix("study_decks") {
            if request.httpMethod == "POST" {
                imports += 1
                if !rows.contains(where: { ($0["id"] as? String)?.lowercased() == (body["id"] as? String)?.lowercased() }) { rows.append(body) }
                return (201, Data())
            }
            if request.httpMethod == "DELETE" { rows = []; return (204, Data()) }
            return (200, data(rows))
        }
        if path.hasSuffix("study_days") {
            if request.httpMethod == "POST" { days = [["day": body["day"]!]]; return (201, Data()) }
            return (200, data(days))
        }
        if path.hasSuffix("save_study_deck") {
            let id = body["p_id"] as! String
            let index = rows.firstIndex { ($0["id"] as! String).lowercased() == id.lowercased() }
            var row: [String: Any] = index.map { rows[$0] } ?? ["id": id, "created": body["p_created"]!, "position": 0, "last_studied": NSNull()]
            row["title"] = body["p_title"]
            row["cards"] = body["p_cards"]
            if let index { rows[index] = row } else { rows.append(row) }
            if loseSaveResponse { loseSaveResponse = false; throw URLError(.networkConnectionLost) }
            return (200, data([row]))
        }
        if path.hasSuffix("record_study_answer") {
            precondition(body["p_correct"] as? Bool == true)
            precondition(body["p_testing"] as? Bool == false)
            precondition(body["p_id"] as? String != nil)
            rows[0]["position"] = 1
            rows[0]["last_studied"] = body["p_answered_at"]
            days = [["day": body["p_day"]!]]
            return (200, data(rows[0]))
        }
        fatalError("Unexpected URL: \(path)")
    }
}
struct SupabaseAccountChecksBody {
    static func body(_ request: URLRequest) -> [String: Any] {
        if let data = request.httpBody { return try! JSONSerialization.jsonObject(with: data) as! [String: Any] }
        guard let stream = request.httpBodyStream else { return [:] }
        stream.open(); defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count <= 0 { break }
            data.append(contentsOf: buffer.prefix(count))
        }
        return try! JSONSerialization.jsonObject(with: data) as! [String: Any]
    }
}
@main struct StudyContentChecks {
    @MainActor static func main() async throws {
        let oldConfig = ModelConfiguration(url: URL(fileURLWithPath: ProcessInfo.processInfo.environment["STUDYGO_LEGACY_FIXTURE"]!))
        let migrated = try ModelContainer(for: StudyDeck.self, StudyDay.self, configurations: oldConfig)
        let oldDecks = try migrated.mainContext.fetch(FetchDescriptor<StudyDeck>())
        precondition(oldDecks.count == 1 && oldDecks[0].title == "Preserved legacy")
        precondition(!oldDecks[0].cloudBacked && oldDecks[0].cloudID == nil)
        precondition(oldDecks[0].cards.first?.answer == "data")
        let suite = "StudyGo.ContentChecks.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockSupabase.self]
        let network = URLSession(configuration: config)
        defer { network.invalidateAndCancel() }
        let vault = MemorySessionVault()
        vault.value = try JSONDecoder().decode(AuthSession.self, from: JSONSerialization.data(withJSONObject: ["access_token":"test", "refresh_token":"test", "expires_in":3600, "user":["id":"a1111111-1111-4111-8111-111111111111"]]))
        let account = AccountStore(defaults: defaults, network: network, vault: vault)
        let server = FakeStudyAPI()
        MockSupabase.configure { try server.handle($0) }
        let container = try ModelContainer(for: StudyDeck.self, StudyDay.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        let cards = [VocabularyCard(question: "A", answer: "B"), VocabularyCard(question: "C", answer: "D")]
        let legacy = StudyDeck(title: "Existing deck", cards: cards)
        legacy.position = 1
        context.insert(legacy)
        context.insert(StudyDay(.now))
        try context.save()
        let content = StudyContentStore()
        content.configure(context: context, account: account, identity: account.identity!)
        await content.reload()
        precondition(content.message == nil && legacy.cloudBacked && legacy.cloudID != nil)
        precondition(server.imports == 1 && server.rows.count == 1 && server.days.count == 1)
        await content.reload()
        precondition(server.imports == 1, "Cache must never be re-imported")

        // A second empty device restores the same IDs, cards, position and history.
        let other = try ModelContainer(for: StudyDeck.self, StudyDay.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let otherContent = StudyContentStore()
        otherContent.configure(context: other.mainContext, account: account, identity: account.identity!)
        await otherContent.reload()
        let restored = try other.mainContext.fetch(FetchDescriptor<StudyDeck>()).first!
        precondition(restored.cloudID == legacy.cloudID && restored.cards == cards && restored.position == 1)
        let dayCount = try other.mainContext.fetchCount(FetchDescriptor<StudyDay>())
        precondition(dayCount == 1)
        // A later failed download page must preserve the complete existing cache.
        MockSupabase.configure { request in
            if request.url!.query!.contains("offset=500") { throw URLError(.networkConnectionLost) }
            let rows: [[String: Any]] = (0..<500).map { i in
                ["id": UUID().uuidString, "title": "Page \(i)", "cards": try! JSONSerialization.jsonObject(with: JSONEncoder().encode(cards)), "created": 1000, "position": 0]
            }
            return (200, server.data(rows))
        }
        await otherContent.reload()
        let countAfterFailedPage = try other.mainContext.fetchCount(FetchDescriptor<StudyDeck>())
        precondition(countAfterFailedPage == 1 && otherContent.message != nil)
        MockSupabase.configure { try server.handle($0) }
        server.offline = true
        do { try await otherContent.save(deck: restored, title: "Offline edit", cards: cards); fatalError("Offline save accepted") } catch {}
        precondition(restored.title == "Existing deck")
        do { try await otherContent.delete(restored); fatalError("Offline delete accepted") } catch {}
        let retainedCount = try other.mainContext.fetchCount(FetchDescriptor<StudyDeck>())
        precondition(retainedCount == 1)
        await otherContent.reload()
        precondition(otherContent.message != nil && restored.title == "Existing deck")
        server.offline = false
        try await otherContent.save(deck: restored, title: "Edited", cards: cards)
        precondition(restored.title == "Edited" && restored.position == 1)
        try await otherContent.record(restored, cardID: cards[0].id, correct: true, testing: false, eventID: UUID())
        precondition(restored.lastStudied != nil)

        // A lost creation response followed by retry must not create duplicate decks.
        let creationID = UUID()
        server.loseSaveResponse = true
        do { try await otherContent.save(deck: nil, title: "New", cards: cards, newID: creationID); fatalError("Lost response accepted") } catch {}
        try await otherContent.save(deck: nil, title: "New", cards: cards, newID: creationID)
        precondition(server.rows.count == 2)
        // A deletion performed on a different device must remove the cache without resurrection.
        server.rows = []
        await otherContent.reload()
        let remainingCount = try other.mainContext.fetchCount(FetchDescriptor<StudyDeck>())
        precondition(remainingCount == 0)
        precondition(server.imports == 1)
        print("PASS – legacy import, second-device restoration, offline save/delete rejection, cached read, cloud edit/progress, retry deduplication and remote deletion")
    }
}
