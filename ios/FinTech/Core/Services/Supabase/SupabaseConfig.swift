import Foundation

/// Your Supabase project's connection details.
/// Find them in the Supabase dashboard → Project Settings → API (or "Connect").
///
/// The anon/publishable key is SAFE to ship in the app: it only allows what the
/// Row Level Security policies allow. NEVER put the `service_role`/secret key here.
///
/// Leave these empty to keep using the mock backend.
enum SupabaseConfig {
    static let url = ""          // e.g. "https://abcdefghijklm.supabase.co"
    static let anonKey = ""      // the "anon public" / "publishable" key

    static var isConfigured: Bool {
        guard let host = URL(string: url)?.host, !host.isEmpty else { return false }
        return !anonKey.isEmpty
    }
}
