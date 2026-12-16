import Foundation
import Observation

/// `.local` is a post that exists only on this Mac so far; its key is a `DraftStore` key (`new-<UUID>`).
enum PostSelection: Hashable { case post(String), local(String) }

/// The post list for the current filter, shared by the list column and the editor column.
@MainActor
@Observable
final class PostListStore {
    private(set) var client: BearClient?
    private(set) var status: PostStatus?
    private(set) var isPage = false
    var posts: [Post] = []
    var nextPage: Int?
    var total: Int?
    var loading = false
    var error: String?
    var selection: PostSelection?
    var search = ""

    /// Counts reloads, so a reply that arrives after a newer request started is ignored.
    private var generation = 0

    /// Switches to a filter; reloads only when it changed.
    func show(client: BearClient, status: PostStatus?, isPage: Bool) async {
        let changed = self.client !== client || self.status != status || self.isPage != isPage
        guard changed || posts.isEmpty else { return }
        if changed {
            posts = []
            nextPage = nil
            total = nil
            selection = nil
            search = ""
        }
        self.client = client
        self.status = status
        self.isPage = isPage
        await reload()
    }

    func reset() {
        generation += 1
        loading = false
        error = nil
        client = nil
        posts = []
        selection = nil
        nextPage = nil
        total = nil
    }

    func reload() async {
        guard let client else { return }
        generation += 1
        let current = generation
        loading = true
        error = nil
        defer { if current == generation { loading = false } }
        do {
            let page = try await client.listPosts(page: 1, status: status, isPage: isPage)
            guard current == generation else { return }
            posts = page.posts
            nextPage = page.nextPage
            total = page.count
        } catch {
            guard current == generation, !(error is CancellationError) else { return }
            self.error = error.localizedDescription
        }
    }

    func loadMore() async {
        guard let client, let next = nextPage else { return }
        let current = generation
        loading = true
        defer { if current == generation { loading = false } }
        do {
            let page = try await client.listPosts(page: next, status: status, isPage: isPage)
            guard current == generation else { return }
            let known = Set(posts.map(\.uid))
            posts += page.posts.filter { !known.contains($0.uid) }
            nextPage = page.nextPage
        } catch {
            guard current == generation, !(error is CancellationError) else { return }
            self.error = error.localizedDescription
        }
    }

    /// Shows a saved post in the list. The reply can arrive after the user moved on, so it never takes them back.
    /// - Parameter localKey: the local draft that became this post.
    func saved(_ post: Post, from localKey: String? = nil) {
        var summary = post
        summary.content = nil
        if let index = posts.firstIndex(where: { $0.uid == post.uid }) {
            posts[index] = summary
        } else if let localKey {
            let belongsHere = client != nil && (post.isPage ?? false) == isPage && (status == nil || status == post.status)
            if belongsHere {
                posts.insert(summary, at: 0)
                total = total.map { $0 + 1 }
            }
            if selection == .local(localKey) { selection = .post(post.uid) }
        }
    }

    func deleted(_ uid: String) {
        posts.removeAll { $0.uid == uid }
        total = total.map { $0 - 1 }
        if selection == .post(uid) { selection = nil }
    }

    /// Deletes the post from Bear and returns whether that worked.
    func delete(_ post: Post) async -> Bool {
        guard let client else { return false }
        do {
            try await client.deletePost(uid: post.uid)
            deleted(post.uid)
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }

    func setPublished(_ post: Post, _ publish: Bool) async {
        guard let client else { return }
        do {
            saved(try await client.updatePost(uid: post.uid, PostInput(publish: publish)))
        } catch {
            self.error = error.localizedDescription
        }
    }
}
