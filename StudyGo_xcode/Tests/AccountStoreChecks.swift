import Foundation

@main struct AccountStoreChecks {
    @MainActor static func main() async throws {
        let suite = "StudyGo.Checks.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let account = AccountStore(defaults: defaults, restoreSession: false)
        precondition(account.identity == nil)
        account.startLocal()
        precondition(account.identity == "local")
        var profile = LearnerProfile()
        profile.name = "Alex"
        profile.days = 4
        profile.minutes = 20
        profile.subjects = ["Mathe", "Biologie"]
        profile.completed = true
        account.saveProfile(profile)
        let restored = AccountStore(defaults: defaults, restoreSession: false)
        precondition(restored.profile.completed && restored.profile.name == "Alex")
        precondition(restored.profile.days * restored.profile.minutes == 80)
        precondition(restored.profile.subjects == ["Mathe", "Biologie"])
        precondition(defaults.string(forKey: "firstName") == "Alex")
        try await restored.signOut()
        precondition(restored.identity == nil)
        precondition(defaults.string(forKey: "firstName") == nil)
        precondition(!defaults.bool(forKey: "localSession"))
        restored.startLocal()
        precondition(restored.profile.completed && restored.profile.subjects.count == 2)
        if !SupabaseConfig.configured {
            do { try await restored.verify(email: "alex@example.com", code: "123456"); fatalError("Unconfigured auth must fail") }
            catch { precondition(restored.session == nil) }
        }
        print("PASS – local profile persistence, weekly total, subjects, logout and re-entry")
    }
}
