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

@main struct SupabaseAccountChecks {
    static let userA = "a1111111-1111-4111-8111-111111111111"
    static let userB = "b2222222-2222-4222-8222-222222222222"
    static func json(_ value: Any) -> Data { try! JSONSerialization.data(withJSONObject: value) }
    static func sessionData(user: String = userA, access: String = "test-access") -> Data {
        json(["access_token": access, "refresh_token": "test-refresh", "expires_in": 3600,
              "user": ["id": user, "email": "alex@example.com"]])
    }
    static func remote(name: String) -> Data {
        json([["name": name, "days": 4, "minutes": 20, "subjects": ["Mathe"], "completed": true]])
    }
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
    @MainActor static func main() async throws {
        let suite = "StudyGo.SupabaseChecks.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockSupabase.self]
        let network = URLSession(configuration: configuration)
        defer { network.invalidateAndCancel() }
        let vault = MemorySessionVault()
        let account = AccountStore(defaults: defaults, network: network, vault: vault)
        MockSupabase.configure { request in
            switch request.url!.path {
            case "/auth/v1/otp":
                precondition(body(request)["email"] as? String == "alex@example.com")
                precondition(body(request)["create_user"] as? Bool == true)
                return (200, json([:]))
            case "/auth/v1/verify":
                precondition(body(request)["token"] as? String == "12345678")
                precondition(body(request)["type"] as? String == "email")
                return (200, sessionData())
            case "/rest/v1/learner_profiles": return (200, remote(name: "Cloud Alex"))
            default: fatalError("Unexpected request")
            }
        }
        try await account.requestCode(email: " alex@example.com \n")
        try await account.verify(email: "alex@example.com", code: " 12345678 ")
        precondition(account.identity == userA && vault.value?.user.id == userA)
        precondition(account.profile.name == "Cloud Alex" && account.profile.completed)
        precondition(!account.profileLoading)
        precondition(MockSupabase.requests.allSatisfy { $0.value(forHTTPHeaderField: "apikey") == SupabaseConfig.publishableKey })
        let previousCount = MockSupabase.requests.count
        do { try await account.verify(email: "alex@example.com", code: "١٢٣٤٥٦"); fatalError("Non-ASCII OTP accepted") }
        catch { precondition(MockSupabase.requests.count == previousCount) }
        do { try await account.requestCode(email: "invalid"); fatalError("Invalid email accepted") }
        catch { precondition(MockSupabase.requests.count == previousCount) }

        // A failed write must preserve the local snapshot and pending upload across restarts.
        MockSupabase.configure { _ in throw URLError(.notConnectedToInternet) }
        var draft = account.profile
        draft.name = "Offline Alex"
        account.saveProfile(draft)
        await account.synchronizeProfile()
        precondition(account.profile.name == "Offline Alex" && account.profileSyncError != nil)
        precondition(defaults.bool(forKey: "profile.pending.\(userA)"))
        let resumed = AccountStore(defaults: defaults, network: network, vault: vault)
        MockSupabase.configure { request in
            precondition(request.url!.path == "/rest/v1/learner_profiles")
            precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer test-access")
            if request.httpMethod == "POST" {
                let value = body(request)
                precondition(value["name"] as? String == "Offline Alex")
                precondition(value["user_id"] as? String == userA)
                precondition(request.value(forHTTPHeaderField: "Prefer") == "resolution=merge-duplicates,return=minimal")
                return (201, Data())
            }
            return (200, remote(name: "Offline Alex"))
        }
        await resumed.resumeAccount()
        precondition(!defaults.bool(forKey: "profile.pending.\(userA)"))
        precondition(resumed.profileSyncError == nil && !resumed.profileLoading)

        // Refresh is shared by simultaneous callers, and the replacement is persisted.
        var expired = vault.value!
        expired.savedAt = .now.addingTimeInterval(-7200)
        vault.value = expired
        let refreshing = AccountStore(defaults: defaults, network: network, vault: vault)
        MockSupabase.configure { request in
            precondition(request.url!.query == "grant_type=refresh_token")
            precondition(body(request)["refresh_token"] as? String == "test-refresh")
            return (200, sessionData(access: "refreshed-access"))
        }
        async let first: Void = refreshing.refreshIfNeeded()
        async let second: Void = refreshing.refreshIfNeeded()
        _ = try await (first, second)
        precondition(MockSupabase.requests.count == 1)
        precondition(vault.value?.access_token == "refreshed-access")

        // Logout clears credentials even without network and keeps profile cache intact.
        MockSupabase.configure { _ in throw URLError(.notConnectedToInternet) }
        try await refreshing.signOut()
        precondition(vault.value == nil && refreshing.identity == nil && refreshing.notice != nil)
        precondition(defaults.data(forKey: "profile.\(userA)") != nil)

        // A second account cannot receive the first account's cached learner profile.
        vault.value = try JSONDecoder().decode(AuthSession.self, from: sessionData(user: userB))
        let other = AccountStore(defaults: defaults, network: network, vault: vault)
        precondition(other.profile.name.isEmpty)
        MockSupabase.configure { request in
            precondition(request.url!.query!.contains(userB))
            return (200, remote(name: "Other learner"))
        }
        await other.resumeAccount()
        precondition(other.profile.name == "Other learner")
        let savedA = try JSONDecoder().decode(LearnerProfile.self, from: defaults.data(forKey: "profile.\(userA)")!)
        precondition(savedA.name == "Offline Alex")

        let code = try AccountStore.authorizationCode(from: URL(string: "studygo://auth/callback?code=pkce-test")!)
        precondition(code == "pkce-test")
        for value in ["studygo://wrong/callback?code=x", "https://auth/callback?code=x",
                      "studygo://auth/other?code=x", "studygo://auth/callback?code=",
                      "studygo://auth/callback?error=denied&code=x", "studygo://person@auth/callback?code=x"] {
            do { _ = try AccountStore.authorizationCode(from: URL(string: value)!); fatalError("Invalid callback accepted") }
            catch { }
        }
        MockSupabase.configure { _ in (200, json(["external": ["google": false]])) }
        do { try await other.signInWithGoogle(); fatalError("Disabled Google provider accepted") }
        catch { precondition(error.localizedDescription.contains("noch nicht verfügbar")) }
        print("PASS – OTP request/verify, session persistence, remote profile restore, offline retry, refresh deduplication, logout, account isolation, PKCE callbacks and disabled Google")
    }
}
