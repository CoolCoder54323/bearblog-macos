import Foundation
import Testing

@Suite("BearClient")
struct BearClientTests {
    private let postJSON = #"{"uid": "abc", "title": "Hello"}"#

    private func client(_ server: StubServer) throws -> BearClient {
        try BearClient(subdomain: "bear", apiKey: " secret\n", session: server.session)
    }

    // MARK: Subdomain

    @Test(arguments: ["joao", " Joao ", "joao.bearblog.dev", "https://joao.bearblog.dev/", "http://joao.bearblog.dev/some/post"])
    func acceptsSubdomainsAndAddresses(input: String) {
        #expect(BearClient.normalize(subdomain: input) == "joao")
    }

    @Test(arguments: ["", "  ", "example.com", "two words", "a?b", "https://"])
    func rejectsInvalidSubdomains(input: String) {
        #expect(throws: BearError.self) { try BearClient(subdomain: input, apiKey: "key") }
    }

    // MARK: Requests

    @Test func sendsTheHeadersBearRequires() async throws {
        let server = StubServer(postJSON)
        _ = try await client(server).post(uid: "abc")

        let received = try #require(server.requests.first)
        #expect(received.request.httpMethod == "GET")
        #expect(received.request.url?.absoluteString == "https://bearblog.dev/bear/api/v1/post/abc/")
        #expect(received.request.value(forHTTPHeaderField: "Authorization") == "Bearer secret")
        #expect(received.request.value(forHTTPHeaderField: "User-Agent") == "BearBlogMac/1.0 (bearBot)")
    }

    @Test func listSendsFilters() async throws {
        let server = StubServer(#"{"posts": [{"uid": "abc", "title": "Hello"}], "count": 30, "page": 2, "next_page": 3}"#)
        let page = try await client(server).listPosts(page: 2, status: .draft, isPage: false)

        #expect(server.requests.first?.query == "page=2&status=draft&is_page=false")
        #expect(page.posts.map(\.uid) == ["abc"])
        #expect(page.count == 30)
        #expect(page.nextPage == 3)
    }

    @Test func updateSendsOnlyTheFieldsThatWereSet() async throws {
        let server = StubServer(postJSON)
        _ = try await client(server).updatePost(uid: "abc", PostInput(metaDescription: "New", className: ""))

        let received = try #require(server.requests.first)
        #expect(received.request.httpMethod == "PATCH")
        #expect(received.request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(Set(received.json.keys) == ["meta_description", "class_name"])
        #expect(received.json["meta_description"] as? String == "New")
    }

    @Test func createPostsToTheCollection() async throws {
        let server = StubServer(postJSON)
        let when = try date("2026-03-04T05:06:07Z")
        let post = try await client(server).createPost(PostInput(title: "Hello", publish: false, publishedDate: when))

        let received = try #require(server.requests.first)
        #expect(post.uid == "abc")
        #expect(received.request.httpMethod == "POST")
        #expect(received.path == "/bear/api/v1/post/")
        #expect(received.json["publish"] as? Bool == false)
        #expect(BearDate.parse(try #require(received.json["published_date"] as? String)) == when)
    }

    @Test func deletesPostsAndMedia() async throws {
        let server = StubServer(status: 204)
        try await client(server).deletePost(uid: "abc")
        try await client(server).deleteMedia(id: "7")

        #expect(server.requests.map(\.request.httpMethod) == ["DELETE", "DELETE"])
        #expect(server.requests.map(\.path) == ["/bear/api/v1/post/abc/", "/bear/api/v1/media/7/"])
    }

    @Test func readsAndUpdatesBlogSettings() async throws {
        let server = StubServer(#"{"title": "My blog", "robots_txt": "User-agent: *"}"#)
        let settings = try await client(server).blog()
        _ = try await client(server).updateBlog(BlogSettingsInput(customStyles: "body {}"))

        #expect(settings.title == "My blog")
        #expect(settings.robotsTxt == "User-agent: *")
        #expect(server.requests.last?.request.httpMethod == "PATCH")
        #expect(server.requests.last?.json as? [String: String] == ["custom_styles": "body {}"])
    }

    @Test func listsMediaByType() async throws {
        let server = StubServer(#"{"media": [{"id": 7, "url": "https://x/a.png", "type": "image"}]}"#)
        let page = try await client(server).listMedia(type: .image)

        #expect(server.requests.first?.query == "page=1&type=image")
        #expect(page.media.map(\.id) == ["7"])
    }

    @Test(arguments: [true, false])
    func uploadsAsMultipart(raw: Bool) async throws {
        let folder = try TemporaryFolder()
        let file = folder.url.appendingPathComponent("my \"cat\".png")
        try Data("pixels".utf8).write(to: file)
        let server = StubServer(#"{"id": "1", "url": "https://x/cat.png"}"#)
        _ = try await client(server).uploadMedia(fileURL: file, raw: raw)

        let received = try #require(server.requests.first)
        let type = try #require(received.request.value(forHTTPHeaderField: "Content-Type"))
        let boundary = try #require(type.components(separatedBy: "boundary=").last)
        let body = String(decoding: received.body, as: UTF8.self)
        #expect(body.hasPrefix("--\(boundary)\r\n"))
        #expect(body.hasSuffix("--\(boundary)--\r\n"))
        #expect(body.contains("filename=\"my cat.png\"\r\nContent-Type: image/png\r\n\r\npixels\r\n"))
        #expect(body.contains("name=\"raw\"\r\n\r\ntrue") == raw)
    }

    @Test(arguments: [
        ("a.JPG", "image/jpeg"), ("a.svg", "image/svg+xml"), ("a.mp4", "video/mp4"),
        ("a.woff2", "font/woff2"), ("a.unknown", "application/octet-stream"), ("noextension", "application/octet-stream")
    ])
    func guessesMimeTypes(name: String, expected: String) {
        #expect(BearClient.mimeType(for: URL(fileURLWithPath: name)) == expected)
    }

    // MARK: Errors

    private func error(status: Int, headers: [String: String] = [:], body: String = "") async throws -> BearError? {
        let server = StubServer(status: status, headers: headers, body)
        return await #expect(throws: BearError.self) { _ = try await client(server).post(uid: "abc") }
    }

    @Test(arguments: [
        (400, "Slug taken"), (401, "The API key is missing or wrong."), (403, "Slug taken"),
        (404, "That post, file or path doesn't exist."), (413, "The file is too big (10 MB max)."),
        (500, "Server error (500): Slug taken"), (502, "Slug taken")
    ])
    func explainsHTTPErrors(status: Int, message: String) async throws {
        let error = try await error(status: status, body: #"{"error": "Slug taken"}"#)
        #expect(error?.errorDescription == message)
    }

    @Test func explainsErrorsWithoutAMessage() async throws {
        #expect(try await error(status: 400)?.errorDescription == "Bad request")
        #expect(try await error(status: 500, body: "<html>")?.errorDescription == "Server error (500): Unknown error")
        #expect(try await error(status: 403)?.errorDescription?.contains("isn't upgraded") == true)
    }

    @Test func reportsUnreadableResponses() async throws {
        guard case .decoding = try await error(status: 200, body: "not json") else {
            Issue.record("Expected a decoding error")
            return
        }
    }

    @Test func retriesOnceAfterAShortRateLimit() async throws {
        let server = StubServer { _, index in
            index == 0 ? .init(status: 429, headers: ["Retry-After": "0"]) : .init(body: #"{"uid": "abc", "title": "Hello"}"#)
        }
        #expect(try await client(server).post(uid: "abc").uid == "abc")
        #expect(server.requests.count == 2)
    }

    /// A negative number used to crash the app.
    @Test func ignoresANegativeRetryTime() async throws {
        let server = StubServer(status: 429, headers: ["Retry-After": "-1"])
        await #expect(throws: BearError.self) { try await client(server).post(uid: "abc") }
        #expect(server.requests.count == 1)
    }

    @Test func givesUpAfterOneRetry() async throws {
        let server = StubServer(status: 429, headers: ["Retry-After": "0"])
        await #expect(throws: BearError.self) { try await client(server).post(uid: "abc") }
        #expect(server.requests.count == 2)
    }

    @Test func doesNotWaitOutALongRateLimit() async throws {
        let error = try await error(status: 429, headers: ["Retry-After": "3600"])
        #expect(error?.errorDescription == "Too many requests. Try again in 3600s.")
    }
}
