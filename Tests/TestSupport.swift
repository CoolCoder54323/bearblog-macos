import Foundation
import Testing
import os

/// Entry point. SwiftPM normally generates this; `check.sh test` compiles the tests with swiftc alone.
@main
struct TestRunner {
    static func main() async { await Testing.__swiftPMEntryPoint() as Never }
}

/// A fake server. Each one has its own `URLSession`, so tests can run in parallel and never touch the network.
final class StubServer: @unchecked Sendable {
    struct Reply {
        var status = 200
        var headers: [String: String] = [:]
        var body = ""
        /// Seconds before the reply, to test slow and cancelled requests.
        var delay: TimeInterval = 0
    }

    struct Received {
        let request: URLRequest
        let body: Data

        var path: String { request.url?.path(percentEncoded: true) ?? "" }
        var query: String? { request.url?.query }
        var json: [String: Any] { (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:] }
    }

    let session: URLSession
    private let lock = NSLock()
    private var log: [Received] = []
    private let handler: @Sendable (Received, Int) -> Reply

    /// The handler gets each request and how many came before it.
    init(_ handler: @escaping @Sendable (Received, Int) -> Reply) {
        self.handler = handler
        let id = UUID().uuidString
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        configuration.httpAdditionalHeaders = [StubProtocol.header: id]
        session = URLSession(configuration: configuration)
        StubProtocol.register(self, id: id)
    }

    convenience init(status: Int = 200, headers: [String: String] = [:], _ body: String = "") {
        self.init { _, _ in Reply(status: status, headers: headers, body: body) }
    }

    /// Answers by URL; anything else is a 404.
    convenience init(pages: [String: String]) {
        self.init { received, _ in
            guard let body = pages[received.request.url?.absoluteString ?? ""] else { return Reply(status: 404) }
            return Reply(body: body)
        }
    }

    var requests: [Received] { lock.withLock { log } }

    fileprivate func answer(_ received: Received) -> Reply {
        let index = lock.withLock {
            log.append(received)
            return log.count - 1
        }
        return handler(received, index)
    }
}

private final class StubProtocol: URLProtocol {
    static let header = "X-Stub-Server"
    private static let lock = NSLock()
    private let stopped = OSAllocatedUnfairLock(initialState: false)
    nonisolated(unsafe) private static var servers: [String: StubServer] = [:]

    static func register(_ server: StubServer, id: String) { lock.withLock { servers[id] = server } }

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() { stopped.withLock { $0 = true } }

    override func startLoading() {
        let id = request.value(forHTTPHeaderField: Self.header) ?? ""
        guard let server = Self.lock.withLock({ Self.servers[id] }), let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotFindHost))
            return
        }
        let reply = server.answer(.init(request: request, body: readBody()))
        guard reply.delay > 0 else { return send(reply, url: url) }
        nonisolated(unsafe) let this = self // URLProtocol isn't Sendable, but may be called from any thread
        DispatchQueue.global().asyncAfter(deadline: .now() + reply.delay) {
            if !this.stopped.withLock({ $0 }) { this.send(reply, url: url) }
        }
    }

    private func send(_ reply: StubServer.Reply, url: URL) {
        guard let response = HTTPURLResponse(url: url, statusCode: reply.status, httpVersion: nil, headerFields: reply.headers) else {
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(reply.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    /// URLSession hands protocols the body as a stream.
    private func readBody() -> Data {
        guard let stream = request.httpBodyStream else { return request.httpBody ?? Data() }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 {
            data.append(contentsOf: buffer[..<count])
        }
        return data
    }
}

/// A folder that is deleted when the test ends.
final class TemporaryFolder {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("BearBlogTests-\(UUID().uuidString)", isDirectory: true)

    init() throws { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: url) }

    func files(in subfolder: String) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: url.appendingPathComponent(subfolder).path)) ?? []).sorted()
    }
}

func date(_ string: String) throws -> Date {
    try #require(ISO8601DateFormatter().date(from: string))
}

func decodePost(_ json: String) throws -> Post {
    try BearClient.decoder.decode(Post.self, from: Data(json.utf8))
}
