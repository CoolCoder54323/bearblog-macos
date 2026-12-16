import Foundation
import Observation

/// Sidebar destinations.
enum SidebarItem: Hashable {
    case posts(PostStatus?)
    case pages
    case media
    case settings
    case reader(UUID?) // nil = all feeds

    var needsBlog: Bool {
        if case .reader = self { return false }
        return true
    }
}

/// Holds the signed-in blog and the state shared between each section's list and detail columns.
/// One blog per API key; the key lives in the Keychain.
@MainActor
@Observable
final class AppModel {
    private(set) var client: BearClient?
    private(set) var subdomain: String = ""
    var section: SidebarItem? = .posts(nil)

    let posts = PostListStore()
    let drafts = DraftStore()
    let media = MediaLibrary()
    let settings = BlogSettingsStore()

    // Reader
    var entrySelection: ReaderEntry.ID?
    var unreadOnly = false
    var readerSearch = ""

    private let subdomainKey = "bear.subdomain"

    init() {
        if let saved = UserDefaults.standard.string(forKey: subdomainKey),
            let key = Keychain.get(saved),
            let client = try? BearClient(subdomain: saved, apiKey: key)
        {
            self.client = client
            self.subdomain = saved
            drafts.open(subdomain: saved)
            let start = StartSection(rawValue: UserDefaults.standard.string(forKey: Prefs.startSection) ?? "") ?? .posts
            section = start.item
        } else {
            section = .reader(nil)
        }
    }

    /// Validates the credentials with `GET post/` before saving them
    /// (a key may lack blog-settings access but still manage posts).
    func signIn(subdomain raw: String, apiKey: String) async throws {
        let client = try BearClient(subdomain: raw, apiKey: apiKey)
        _ = try await client.listPosts()
        let clean = client.subdomain
        Keychain.set(apiKey.trimmingCharacters(in: .whitespacesAndNewlines), for: clean)
        UserDefaults.standard.set(clean, forKey: subdomainKey)
        self.client = client
        self.subdomain = clean
        drafts.open(subdomain: clean)
        self.section = .posts(nil)
    }

    func signOut() {
        if !subdomain.isEmpty { Keychain.delete(subdomain) }
        UserDefaults.standard.removeObject(forKey: subdomainKey)
        client = nil
        subdomain = ""
        posts.reset()
        drafts.close() // files stay on disk until the same blog signs in again
        media.reset()
        settings.reset()
        section = .reader(nil)
    }
}
