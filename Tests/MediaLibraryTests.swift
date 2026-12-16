import Foundation
import Testing

@MainActor
@Suite("MediaLibrary")
struct MediaLibraryTests {
    private func client(_ server: StubServer) throws -> BearClient {
        try BearClient(subdomain: "bear", apiKey: "key", session: server.session)
    }

    nonisolated private static func page(_ ids: String..., next: Int? = nil) -> String {
        let files = ids.map { #"{"id": "\#($0)", "url": "https://x.example/\#($0)", "name": "\#($0)"}"# }.joined(separator: ",")
        return #"{"media": [\#(files)], "count": \#(ids.count), "next_page": \#(next.map(String.init) ?? "null")}"#
    }

    @Test func loadsPages() async throws {
        let server = StubServer { received, _ in
            .init(body: received.query?.contains("page=2") == true ? Self.page("b", "c") : Self.page("a", "b", next: 2))
        }
        let library = MediaLibrary()
        let client = try client(server)
        await library.show(client: client)
        await library.show(client: client)
        #expect(server.requests.count == 1)
        await library.loadMore()
        #expect(library.files.map(\.id) == ["a", "b", "c"])
        #expect(library.nextPage == nil)
    }

    /// With the filter on images, a slower reply for all files used to replace them.
    @Test func aSlowReplyDoesNotReplaceANewerFilter() async throws {
        let server = StubServer { received, _ in
            received.query?.contains("type=image") == true ? .init(body: Self.page("image")) : .init(body: Self.page("all"), delay: 0.3)
        }
        let library = MediaLibrary(client: try client(server))
        let first = Task { await library.reload() }
        while server.requests.isEmpty { await Task.yield() }
        library.type = .image
        await library.reload()
        await first.value
        #expect(library.files.map(\.id) == ["image"])
        #expect(!library.loading)
    }

    @Test func signingOutIgnoresRepliesOnTheirWay() async throws {
        let server = StubServer { _, _ in .init(body: Self.page("a"), delay: 0.2) }
        let library = MediaLibrary(client: try client(server))
        library.type = .image
        let load = Task { await library.reload() }
        while server.requests.isEmpty { await Task.yield() }
        library.reset()
        await load.value
        #expect(library.files.isEmpty)
        #expect(library.type == nil)
        #expect(!library.loading)
    }

    @Test func uploadsAndDeletes() async throws {
        let folder = try TemporaryFolder()
        let file = folder.url.appendingPathComponent("new.png")
        try Data("x".utf8).write(to: file)
        let server = StubServer { received, _ in
            switch received.request.httpMethod {
            case "POST": return .init(body: #"{"id": "new", "url": "https://x.example/new"}"#)
            case "DELETE": return .init(status: received.path.contains("new") ? 204 : 500)
            default: return .init(body: Self.page("a"))
            }
        }
        let library = MediaLibrary(client: try client(server))
        await library.reload()
        let uploaded = await library.upload([file, folder.url.appendingPathComponent("missing.png")], raw: false)
        #expect(uploaded.map(\.id) == ["new"])
        #expect(library.error?.hasPrefix("missing.png: ") == true)
        #expect(library.selected?.id == "new")
        #expect(library.total == 2)

        await library.delete(uploaded[0])
        #expect(library.files.map(\.id) == ["a"])
        #expect(library.selection == nil)
        library.error = nil
        await library.delete(library.files[0])
        #expect(library.error != nil)
        #expect(library.files.count == 1)
    }

    @Test func showsErrors() async throws {
        let library = MediaLibrary(client: try client(StubServer(status: 401)))
        await library.reload()
        #expect(library.error == "The API key is missing or wrong.")
    }
}
