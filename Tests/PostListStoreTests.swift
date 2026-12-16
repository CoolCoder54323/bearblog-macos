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
        store.saved(try decodePost(#"{"uid": "c", "title": "New"}"#))
        #expect(store.posts.map(\.title) == ["New", "a", "Renamed"])
        #expect(store.total == 3)
        #expect(store.selection == .post("c"))

        #expect(await store.delete(store.posts[0]))
        #expect(store.posts.map(\.uid) == ["a", "b"])
        #expect(store.selection == nil)
    }
}
