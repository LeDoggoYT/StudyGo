import Foundation

enum SupabaseConfig {
    // Only the public publishable/anon key belongs in the app. Never use service_role.
    static let projectURL = "https://yltucmmbjnrzostptqbl.supabase.co"
    static let publishableKey = "sb_publishable_54yIgWK2wceSpFBVXKbKbw_Oacr5lIf"
    static let redirectURL = "studygo://auth/callback"
    static var configured: Bool {
        guard let url = URL(string: projectURL) else { return false }
        return url.scheme == "https" && url.host != nil && publishableKey.hasPrefix("sb_publishable_")
    }
}
