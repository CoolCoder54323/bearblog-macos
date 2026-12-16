import Foundation
import Testing

@MainActor
@Suite("DraftStore")
struct DraftStoreTests {
    private let folder: TemporaryFolder

    init() throws { folder = try TemporaryFolder() }

    private func store(_ subdomain: String = "blog") -> DraftStore {
        let store = DraftStore(root: folder.url)
        store.open(subdomain: subdomain)
        return store
    }

    private func draft(_ title: String) throws -> PostDraft {
        var draft = PostDraft()
        draft.title = title
        draft.content = "Olá\n\"quotes\""
        draft.publishedDate = try date("2026-01-01T00:00:00Z")
        return draft
    }

    @Test func survivesReopening() throws {
        let base = try date("2026-02-03T04:05:06Z")
        store().save(key: "abc", draft: try draft("Hi"), base: base)

        let stored = try #require(store().draft(for: "abc"))
        #expect(stored.draft == (try draft("Hi")))
        #expect(stored.base == base)
        #expect(!stored.isNewPost)
    }

    /// Losing the fraction would make every restored draft look outdated ("This post changed on Bear").
    @Test func keepsTheExactBaseDate() throws {
        let base = try #require(BearDate.parse("2026-02-03T04:05:06.789Z"))
        store().save(key: "abc", draft: try draft("Hi"), base: base)
        #expect(store().draft(for: "abc")?.base == base)
    }

    @Test func readsDraftsWrittenByVersion010() throws {
        store().save(key: "abc", draft: try draft("Hi"), base: nil)
        let file = folder.url.appendingPathComponent("blog/abc.json")
        var json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        json["savedAt"] = ISO8601DateFormatter().string(from: Date())
        json["base"] = "2026-02-03T04:05:06Z"
        try JSONSerialization.data(withJSONObject: json).write(to: file)

        #expect(store().draft(for: "abc")?.base == (try date("2026-02-03T04:05:06Z")))
    }

    @Test func savingAgainReplacesTheFile() throws {
        let store = store()
        store.save(key: "abc", draft: try draft("One"), base: nil)
        store.save(key: "abc", draft: try draft("Two"), base: nil)
        #expect(folder.files(in: "blog") == ["abc.json"])
        #expect(self.store().draft(for: "abc")?.draft.title == "Two")
    }

    @Test func listsOnlyNewPostsNewestFirst() throws {
        let store = store()
        let first = DraftStore.makeNewKey()
        let second = DraftStore.makeNewKey()
        store.save(key: first, draft: try draft("First"), base: nil)
        store.save(key: second, draft: try draft("Second"), base: nil)
        store.save(key: "abc", draft: try draft("Existing"), base: nil)
        #expect(store.newPosts.map(\.key) == [second, first])
    }

    @Test func removeAndClearDeleteFiles() throws {
        let store = store()
        for key in ["a", "b", "c"] { store.save(key: key, draft: try draft(key), base: nil) }
        #expect(store.byteCount > 0)
        store.remove(key: "a")
        #expect(folder.files(in: "blog") == ["b.json", "c.json"])
        store.clearAll()
        #expect(folder.files(in: "blog").isEmpty)
        #expect(store.items.isEmpty)
    }

    @Test func blogsDoNotShareDrafts() throws {
        store("one").save(key: "abc", draft: try draft("Hi"), base: nil)
        #expect(store("two").items.isEmpty)
    }

    @Test func closedStoreWritesNothing() throws {
        let store = store()
        store.close()
        store.save(key: "abc", draft: try draft("Hi"), base: nil)
        #expect(store.folder == nil)
        #expect(folder.files(in: "blog").isEmpty)
    }

    @Test func keysCannotEscapeTheFolder() throws {
        store().save(key: "../../evil", draft: try draft("Hi"), base: nil)
        #expect(folder.files(in: "blog") == ["______evil.json"])
    }

    @Test func dropsOldDraftsAndSkipsBrokenFiles() throws {
        store().save(key: "old", draft: try draft("Old"), base: nil)
        let file = folder.url.appendingPathComponent("blog/old.json")
        var json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        json["savedAt"] = "2020-01-01T00:00:00Z"
        try JSONSerialization.data(withJSONObject: json).write(to: file)
        try Data("{".utf8).write(to: folder.url.appendingPathComponent("blog/broken.json"))

        #expect(store().items.isEmpty)
        #expect(folder.files(in: "blog") == ["broken.json"], "Expired drafts are deleted; unreadable ones are left alone")
    }
}
