import Foundation
import Testing

@MainActor
@Suite("PostListStore")
struct PostListStoreTests {
    private func client(_ server: StubServer) throws -> BearClient {
        try BearClient(subdomain: "bear", apiKey: "key", session: server.session)
    }

    private func page(_ ids: String..., next: Int? = nil) -> String {
        let posts = ids.map { #"{"uid": "\#($0)", "title": "\#($0)"}"# }.joined(separator: ",")
        return #"{"posts": [\#(posts)], "count": \#(ids.count), "page": 1, "next_page": \#(next.map(String.init) ?? "null")}"#
    }

    /// Switching sections cancels the first list's request; it used to show a red "cancelled" banner.
    @Test func switchingFiltersHidesTheCancelledRequest() async throws {
        let body = page("new")
        let server = StubServer { received, _ in
            received.query?.contains("status=draft") == true ? .init(delay: 5) : .init(body: body)
        }
        let store = PostListStore()
        let client = try client(server)

        let first = Task { await store.show(client: client, status: .draft, isPage: false) }
        while server.requests.isEmpty { await Task.yield() }
        first.cancel()
        await store.show(client: client, status: nil, isPage: false)
        await first.value

        #expect(store.error == nil)
        #expect(store.posts.map(\.uid) == ["new"])
        #expect(!store.loading)
    }

    @Test func aSlowReplyDoesNotReplaceANewerList() async throws {
        let old = page("old")
        let new = page("new")
        let server = StubServer { received, _ in
            received.query?.contains("status=draft") == true ? .init(body: old, delay: 0.3) : .init(body: new)
        }
        let store = PostListStore()
        let client = try client(server)

        let first = Task { await store.show(client: client, status: .draft, isPage: false) }
        while server.requests.isEmpty { await Task.yield() }
        await store.show(client: client, status: nil, isPage: false)
        await first.value

        #expect(store.posts.map(\.uid) == ["new"])
    }

    @Test func showsRealErrors() async throws {
        let store = PostListStore()
        await store.show(client: try client(StubServer(status: 401)), status: nil, isPage: false)
        #expect(store.error == "The API key is missing or wrong.")
        store.reset()
        #expect(store.error == nil)
    }

    @Test func loadsMoreWithoutRepeats() async throws {
        let pages = [page("a", "b", next: 2), page("b", "c")]
        let store = PostListStore()
        await store.show(client: try client(StubServer { _, index in .init(body: pages[index]) }), status: nil, isPage: false)
        await store.loadMore()
        #expect(store.posts.map(\.uid) == ["a", "b", "c"])
        #expect(store.nextPage == nil)
    }

    @Test func editsUpdateTheList() async throws {
        let store = PostListStore()
        let body = page("a", "b")
        let server = StubServer { received, _ in received.request.httpMethod == "DELETE" ? .init(status: 204) : .init(body: body) }
        await store.show(client: try client(server), status: nil, isPage: false)

        store.saved(try decodePost(#"{"uid": "b", "title": "Renamed"}"#))
        store.saved(try decodePost(#"{"uid": "c", "title": "New"}"#), from: "new-1")
        #expect(store.posts.map(\.title) == ["New", "a", "Renamed"])
        #expect(store.total == 3)
        store.selection = .post("c")

        #expect(await store.delete(store.posts[0]))
        #expect(store.posts.map(\.uid) == ["a", "b"])
        #expect(store.selection == nil)
    }

    // MARK: Saved posts

    /// Saving one post and opening another used to jump back when the reply came.
    @Test func aLateSaveDoesNotChangeTheSelection() async throws {
        let store = PostListStore()
        await store.show(client: try client(StubServer(page("a", "b"))), status: nil, isPage: false)
        store.selection = .post("b")
        store.saved(try decodePost(#"{"uid": "a", "title": "New title"}"#))
        #expect(store.selection == .post("b"))
        #expect(store.posts.map(\.title) == ["New title", "b"])
    }

    @Test func aNewPostTakesThePlaceOfItsLocalDraft() async throws {
        let store = PostListStore()
        await store.show(client: try client(StubServer(page("a"))), status: nil, isPage: false)
        store.selection = .local("new-1")
        store.saved(try decodePost(#"{"uid": "b", "title": "b", "content": "long"}"#), from: "new-1")
        #expect(store.selection == .post("b"))
        #expect(store.posts.map(\.uid) == ["b", "a"])
        #expect(store.posts[0].content == nil)
        #expect(store.total == 2)
    }

    /// Unpublishing a post and switching to Pages used to add the post to the pages.
    @Test func postsStayOutOfListsTheyDoNotBelongTo() async throws {
        let store = PostListStore()
        await store.show(client: try client(StubServer(page("a"))), status: .published, isPage: false)
        store.saved(try decodePost(#"{"uid": "x", "title": "x"}"#))
        store.saved(try decodePost(#"{"uid": "y", "title": "y", "publish": false}"#), from: "new-1")
        store.saved(try decodePost(#"{"uid": "z", "title": "z", "publish": true, "is_page": true}"#), from: "new-2")
        #expect(store.posts.map(\.uid) == ["a"])
        #expect(store.total == 1)
    }

    @Test func publishingUpdatesTheRow() async throws {
        let body = page("a")
        let server = StubServer { received, index in
            if received.request.httpMethod != "PATCH" { return .init(body: body) }
            return index == 1 ? .init(body: #"{"uid": "a", "title": "a", "publish": true}"#) : .init(status: 500)
        }
        let store = PostListStore()
        await store.show(client: try client(server), status: nil, isPage: false)
        await store.setPublished(store.posts[0], true)
        #expect(store.posts[0].status == .published)
        #expect(store.selection == nil)
        await store.setPublished(store.posts[0], false)
        #expect(store.error != nil)
        #expect(store.posts[0].status == .published)
    }

    @Test func aFailedFilterChangeClearsTheOldCount() async throws {
        let body = page("a", next: 2)
        let server = StubServer { _, index in index == 0 ? .init(body: body) : .init(status: 500) }
        let store = PostListStore()
        let client = try client(server)
        await store.show(client: client, status: nil, isPage: false)
        #expect(store.nextPage == 2)
        await store.show(client: client, status: .draft, isPage: false)
        #expect(store.nextPage == nil)
        #expect(store.total == nil)
    }
}
