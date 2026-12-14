import AuthenticationServices
import CryptoKit
import Foundation
import Observation
import Security
#if os(macOS)
import AppKit
#else
import UIKit
#endif

struct LearnerProfile: Codable, Equatable {
    var name = ""
    var days = 3
    var minutes = 15
    var subjects: Set<String> = []
    var completed = false
}

struct AuthUser: Codable {
    let id: String
    let email: String?
}
struct AuthSession: Codable {
    let access_token: String
    let refresh_token: String
    let expires_in: Double
    let user: AuthUser
    var savedAt: Date = .now
    enum CodingKeys: String, CodingKey { case access_token, refresh_token, expires_in, user }
}

struct AuthFailure: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

enum SessionVault {
    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: Bundle.main.bundleIdentifier ?? "StudyGo",
         kSecAttrAccount as String: "supabase-session"]
    }
    static func read() -> AuthSession? {
        var q = query
        q[kSecReturnData as String] = true
        var value: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &value) == errSecSuccess,
              let data = value as? Data,
              let stored = try? JSONDecoder().decode(Stored.self, from: data) else { return nil }
        var session = stored.session
        session.savedAt = stored.savedAt
        return session
    }
    private struct Stored: Codable { let session: AuthSession; let savedAt: Date }
    static func save(_ session: AuthSession) throws {
        let data = try JSONEncoder().encode(Stored(session: session, savedAt: session.savedAt))
        let update = [kSecValueData as String: data]
        let status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var q = query
            q[kSecValueData as String] = data
            q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            guard SecItemAdd(q as CFDictionary, nil) == errSecSuccess else {
                throw AuthFailure(message: "Die Anmeldung konnte nicht sicher gespeichert werden.")
            }
        } else if status != errSecSuccess {
            throw AuthFailure(message: "Die Anmeldung konnte nicht sicher gespeichert werden.")
        }
    }
    static func clear() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw AuthFailure(message: "Die gespeicherte Anmeldung konnte nicht entfernt werden.")
        }
    }
}

@MainActor
protocol AuthSessionStorage {
    func read() -> AuthSession?
    func save(_ session: AuthSession) throws
    func clear() throws
}

struct KeychainSessionStorage: AuthSessionStorage {
    func read() -> AuthSession? { SessionVault.read() }
    func save(_ session: AuthSession) throws { try SessionVault.save(session) }
    func clear() throws { try SessionVault.clear() }
}

@MainActor @Observable
final class AccountStore: NSObject, ASWebAuthenticationPresentationContextProviding {
    private(set) var session: AuthSession?
    private(set) var local = false
    var profile = LearnerProfile()
    private(set) var profileLoading = false
    private(set) var profileSyncing = false
    private(set) var profileSyncError: String?
    var busy = false
    var error: String?
    var notice: String?
    private var webSession: ASWebAuthenticationSession?
    private var refreshTask: Task<Void, Error>?
    private var profileTask: Task<Void, Never>?
    private var profileRevision = 0
    var identity: String? { session?.user.id ?? (local ? "local" : nil) }
    var email: String { session?.user.email ?? "Nur auf diesem Gerät" }

    @ObservationIgnored private let defaults: UserDefaults

    @ObservationIgnored private let network: URLSession
    @ObservationIgnored private let vault: any AuthSessionStorage

    init(defaults: UserDefaults = .standard, restoreSession: Bool = true,
         network: URLSession = .shared, vault: (any AuthSessionStorage)? = nil) {
        self.defaults = defaults
        self.network = network
        self.vault = vault ?? KeychainSessionStorage()
        super.init()
        session = restoreSession ? self.vault.read() : nil
        profileLoading = session != nil
        local = session == nil && defaults.bool(forKey: "localSession")
        loadProfile()
    }
    private func loadProfile() {
        guard let identity else { profile = LearnerProfile(); return }
        if let data = defaults.data(forKey: "profile.\(identity)"),
           let saved = try? JSONDecoder().decode(LearnerProfile.self, from: data) { profile = saved }
        else if local, let oldName = defaults.string(forKey: "firstName"), !oldName.isEmpty {
            profile.name = oldName
            profile.days = max(1, min(7, defaults.integer(forKey: "weeklyGoal")))
        } else { profile = LearnerProfile() }
        mirrorProfile()
    }
    func saveProfile(_ value: LearnerProfile) {
        guard let identity, let data = try? JSONEncoder().encode(value) else { return }
        profile = value
        defaults.set(data, forKey: "profile.\(identity)")
        mirrorProfile()
        if !local {
            defaults.set(true, forKey: "profile.pending.\(identity)")
            profileRevision += 1
            Task { await synchronizeProfile() }
        }
    }
    private func mirrorProfile() {
        defaults.set(profile.name, forKey: "firstName")
        defaults.set(profile.days, forKey: "weeklyGoal")
    }
    func startLocal() {
        guard session == nil else { return }
        local = true
        defaults.set(true, forKey: "localSession")
        loadProfile()
    }
    private func accept(_ value: AuthSession) async throws {
        try vault.save(value)
        profileLoading = true
        defer { profileLoading = false }
        session = value
        local = false
        defaults.set(false, forKey: "localSession")
        loadProfile()
        await synchronizeProfile()
    }
    func requestCode(email: String) async throws {
        let email = try normalizedEmail(email)
        _ = try await request("otp", body: ["email": email, "create_user": true])
    }
    func verify(email: String, code: String) async throws {
        let email = try normalizedEmail(email)
        let code = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (6...10).contains(code.count), code.allSatisfy({ ("0"..."9").contains($0) }) else {
            throw AuthFailure(message: "Gib den 6- bis 10-stelligen Code aus deiner E-Mail ein.")
        }
        let data = try await request("verify", body: ["email": email, "token": code, "type": "email"])
        try await accept(JSONDecoder().decode(AuthSession.self, from: data))
    }
    func refreshIfNeeded() async throws {
        guard let session, Date.now.timeIntervalSince(session.savedAt) > session.expires_in - 60 else { return }
        if let refreshTask { try await refreshTask.value; return }
        let task = Task { @MainActor in
            let data = try await request("token?grant_type=refresh_token", body: ["refresh_token": session.refresh_token])
            let next = try JSONDecoder().decode(AuthSession.self, from: data)
            try vault.save(next)
            self.session = next
        }
        refreshTask = task
        defer { refreshTask = nil }
        try await task.value
    }
    func signOut() async throws {
        // Finish profile writes and refreshes before discarding this account's credentials.
        if let profileTask { await profileTask.value }
        // Finish any refresh first so it cannot restore credentials after logout.
        if let refreshTask { _ = try? await refreshTask.value }
        if session != nil {
            do {
                try await refreshIfNeeded()
                _ = try await request("logout?scope=local", body: [:], token: session?.access_token)
            } catch {
                notice = "Du bist auf diesem Gerät abgemeldet. Die Serversitzung konnte nicht widerrufen werden."
            }
        }
        if session != nil { try vault.clear() }
        session = nil
        local = false
        defaults.set(false, forKey: "localSession")
        profile = LearnerProfile()
        profileSyncError = nil
        profileLoading = false
        defaults.removeObject(forKey: "firstName")
        defaults.removeObject(forKey: "weeklyGoal")
    }
    private func normalizedEmail(_ raw: String) throws -> String {
        let email = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = email.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, parts[1].contains("."),
              !email.contains(where: \.isWhitespace) else {
            throw AuthFailure(message: "Gib eine gültige E-Mail-Adresse ein.")
        }
        return email
    }
    private func request(_ path: String, body: [String: Any], token: String? = nil) async throws -> Data {
        try await send("/auth/v1/" + path, method: "POST", body: body, token: token)
    }
    private func send(_ path: String, method: String, body: [String: Any]? = nil,
                      token: String? = nil, prefer: String? = nil) async throws -> Data {
        guard SupabaseConfig.configured,
              let url = URL(string: SupabaseConfig.projectURL + path) else {
            throw AuthFailure(message: "Supabase ist noch nicht verbunden. Du kannst StudyGo ohne Konto auf diesem Gerät nutzen.")
        }
        var r = URLRequest(url: url)
        r.httpMethod = method
        r.timeoutInterval = 25
        r.setValue(SupabaseConfig.publishableKey, forHTTPHeaderField: "apikey")
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token { r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let prefer { r.setValue(prefer, forHTTPHeaderField: "Prefer") }
        if let body { r.httpBody = try JSONSerialization.data(withJSONObject: body) }
        let (data, response) = try await network.data(for: r)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        guard (200..<300).contains(http.statusCode) else {
            let failure = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            let code = failure?["error_code"] as? String ?? failure?["code"] as? String
            if http.statusCode == 429 { throw AuthFailure(message: "Zu viele Versuche. Bitte warte kurz und versuche es erneut.") }
            if code == "email_address_not_authorized" {
                throw AuthFailure(message: "Der E-Mail-Versand ist derzeit auf freigegebene Testadressen beschränkt. Bitte verwende eine freigegebene Adresse oder starte ohne Konto.")
            }
            if code == "email_provider_disabled" || code == "signup_disabled" {
                throw AuthFailure(message: "Die E-Mail-Anmeldung ist im Supabase-Projekt noch nicht freigeschaltet.")
            }
            if path.hasPrefix("/rest/") {
                throw AuthFailure(message: "Dein Lernprofil konnte gerade nicht synchronisiert werden. Die Änderungen bleiben auf diesem Gerät gespeichert.")
            }
            if (400...403).contains(http.statusCode) || http.statusCode == 422 {
                throw AuthFailure(message: "Die Anmeldung ist fehlgeschlagen. Prüfe deinen Code oder fordere einen neuen an.")
            }
            throw AuthFailure(message: "Der Anmeldedienst ist gerade nicht erreichbar. Bitte versuche es erneut.")
        }
        return data
    }

    func studyRequest(_ path: String, method: String = "GET", body: [String: Any]? = nil,
                      prefer: String? = nil) async throws -> Data {
        guard let identity = session?.user.id else {
            throw AuthFailure(message: "Bitte melde dich an, um deine Lerninhalte im Konto zu speichern.")
        }
        try await refreshIfNeeded()
        guard session?.user.id == identity, let token = session?.access_token else { throw URLError(.cancelled) }
        let data = try await send("/rest/v1/" + path, method: method, body: body, token: token, prefer: prefer)
        guard session?.user.id == identity else { throw URLError(.cancelled) }
        return data
    }

    /// Local changes survive network failures and are retried when the app becomes active.
    func synchronizeProfile() async {
        if let profileTask { await profileTask.value; return }
        guard let userID = session?.user.id else { return }
        let task = Task { @MainActor in
            profileSyncing = true
            defer { profileSyncing = false; profileTask = nil }
            do {
                try await syncProfile(userID: userID)
                profileSyncError = nil
            } catch {
                profileSyncError = "Dein Lernprofil ist auf diesem Gerät gespeichert. Die Synchronisation wird beim nächsten Öffnen erneut versucht."
            }
        }
        profileTask = task
        await task.value
    }
    private struct RemoteProfile: Decodable {
        let name: String
        let days: Int
        let minutes: Int
        let subjects: Set<String>
        let completed: Bool
        var learner: LearnerProfile {
            LearnerProfile(name: name, days: days, minutes: minutes, subjects: subjects, completed: completed)
        }
    }
    private func syncProfile(userID: String) async throws {
        let key = "profile.\(userID)"
        let pending = "profile.pending.\(userID)"
        while session?.user.id == userID {
            try await refreshIfNeeded()
            guard let token = session?.access_token, session?.user.id == userID else { return }
            let revision = profileRevision
            if defaults.bool(forKey: pending) {
                guard let snapshot = defaults.data(forKey: key),
                      let value = try? JSONDecoder().decode(LearnerProfile.self, from: snapshot) else { return }
                _ = try await send("/rest/v1/learner_profiles?on_conflict=user_id", method: "POST",
                    body: ["user_id": userID, "name": value.name, "days": value.days,
                           "minutes": value.minutes, "subjects": value.subjects.sorted(), "completed": value.completed],
                    token: token, prefer: "resolution=merge-duplicates,return=minimal")
                guard session?.user.id == userID else { return }
                if defaults.data(forKey: key) == snapshot { defaults.set(false, forKey: pending) }
                if defaults.bool(forKey: pending) { continue }
                return
            }
            // UUID validation also keeps account IDs out of REST query syntax.
            guard UUID(uuidString: userID) != nil else { throw URLError(.badURL) }
            let data = try await send("/rest/v1/learner_profiles?user_id=eq.\(userID)&select=name,days,minutes,subjects,completed&limit=1",
                                      method: "GET", token: token)
            let rows = try JSONDecoder().decode([RemoteProfile].self, from: data)
            guard session?.user.id == userID else { return }
            if profileRevision != revision || defaults.bool(forKey: pending) { continue }
            if let remote = rows.first {
                profile = remote.learner
                defaults.set(try JSONEncoder().encode(profile), forKey: key)
                mirrorProfile()
            } else if defaults.data(forKey: key) != nil {
                // Migrate an existing profile for this account only; guest data stays local.
                defaults.set(true, forKey: pending)
                continue
            }
            return
        }
    }
    func resumeAccount() async {
        defer { profileLoading = false }
        do {
            try await refreshIfNeeded()
            await synchronizeProfile()
        } catch {
            notice = "Die Sitzung konnte gerade nicht aktualisiert werden. Deine lokalen Lerninhalte bleiben verfügbar."
        }
    }

    static func authorizationCode(from callback: URL) throws -> String {
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        guard callback.scheme == "studygo", callback.host == "auth", callback.path == "/callback",
              callback.user == nil, callback.password == nil, callback.port == nil,
              !items.contains(where: { $0.name == "error" || $0.name == "error_description" }),
              let code = items.first(where: { $0.name == "code" })?.value, !code.isEmpty else {
            throw AuthFailure(message: "Google hat die Anmeldung nicht bestätigt. Bitte versuche es erneut.")
        }
        return code
    }
    func signInWithGoogle() async throws {
        guard SupabaseConfig.configured else {
            throw AuthFailure(message: "Google-Anmeldung ist noch nicht eingerichtet. Die Supabase-Konfiguration fehlt.")
        }
        let settings = try await send("/auth/v1/settings", method: "GET")
        let config = try JSONSerialization.jsonObject(with: settings) as? [String: Any]
        let providers = config?["external"] as? [String: Any]
        guard providers?["google"] as? Bool == true else {
            throw AuthFailure(message: "Die Google-Anmeldung ist noch nicht verfügbar. Bitte nutze E-Mail oder starte ohne Konto auf diesem Gerät.")
        }
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { throw URLError(.unknown) }
        func base64(_ data: Data) -> String { data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "") }
        let verifier = base64(Data(bytes))
        let challenge = base64(Data(SHA256.hash(data: Data(verifier.utf8))))
        guard var url = URLComponents(string: SupabaseConfig.projectURL + "/auth/v1/authorize") else { throw URLError(.badURL) }
        url.queryItems = [URLQueryItem(name: "provider", value: "google"), URLQueryItem(name: "redirect_to", value: SupabaseConfig.redirectURL), URLQueryItem(name: "code_challenge", value: challenge), URLQueryItem(name: "code_challenge_method", value: "s256"), URLQueryItem(name: "scopes", value: "email profile")]
        guard let authURL = url.url else { throw URLError(.badURL) }
        defer { webSession = nil }
        let callback: URL = try await withCheckedThrowingContinuation { continuation in
            let browser = ASWebAuthenticationSession(url: authURL, callbackURLScheme: "studygo") { url, error in
                if let error { continuation.resume(throwing: error) }
                else if let url { continuation.resume(returning: url) }
                else { continuation.resume(throwing: URLError(.badServerResponse)) }
            }
            browser.presentationContextProvider = self
            browser.prefersEphemeralWebBrowserSession = true
            webSession = browser
            if !browser.start() { continuation.resume(throwing: AuthFailure(message: "Die Google-Anmeldung konnte nicht geöffnet werden.")) }
        }
        let code = try Self.authorizationCode(from: callback)
        let data = try await request("token?grant_type=pkce", body: ["auth_code": code, "code_verifier": verifier])
        try await accept(JSONDecoder().decode(AuthSession.self, from: data))
    }
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        #if os(macOS)
        return NSApplication.shared.keyWindow ?? ASPresentationAnchor()
        #else
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first(where: { $0.activationState == .foregroundActive }) else {
            preconditionFailure("Google Sign-In requires an active window scene")
        }
        return scene.windows.first(where: \.isKeyWindow) ?? ASPresentationAnchor(windowScene: scene)
        #endif
    }
    func perform(_ operation: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        error = nil
        Task { @MainActor in
            defer { busy = false }
            do { try await operation() }
            catch let e as ASWebAuthenticationSessionError where e.code == .canceledLogin { }
            catch { self.error = error.localizedDescription }
        }
    }
}
