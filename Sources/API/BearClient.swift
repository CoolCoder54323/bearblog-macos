import Foundation

/// Client for the Bear Blog API (`https://bearblog.dev/SUBDOMAIN/api/v1/`).
/// One client talks to one blog (one API key per blog).
actor BearClient {
    nonisolated let subdomain: String
    private let apiKey: String
    private let session: URLSession
    private let baseURL: URL

    /// Bear blocks requests without a User-Agent (and the curl/urllib defaults).
    nonisolated let userAgent: String

    init(subdomain: String, apiKey: String, session: URLSession = .shared) throws {
        guard let clean = Self.normalize(subdomain: subdomain),
            let base = URL(string: "https://bearblog.dev/\(clean)/api/v1/")
        else { throw BearError.invalidSubdomain }
        self.subdomain = clean
        self.apiKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        self.session = session
        self.baseURL = base
        self.userAgent = "BearBlogMac/1.0 (\(clean)Bot)"
    }

    /// Accepts "joao", "joao.bearblog.dev", or "https://joao.bearblog.dev/" and returns "joao".
    static func normalize(subdomain raw: String) -> String? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for prefix in ["https://", "http://"] where s.hasPrefix(prefix) {
            s.removeFirst(prefix.count)
        }
        if let slash = s.firstIndex(of: "/") { s = String(s[..<slash]) }
        if s.hasSuffix(".bearblog.dev") { s.removeLast(".bearblog.dev".count) }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789-_")
        guard !s.isEmpty, s.unicodeScalars.allSatisfy(allowed.contains) else { return nil }
        return s
    }

    nonisolated var blogURL: URL { URL(string: "https://\(subdomain).bearblog.dev/")! }
    nonisolated var feedURL: URL { URL(string: "https://\(subdomain).bearblog.dev/feed/")! }

    // MARK: Posts

    func listPosts(page: Int = 1, status: PostStatus? = nil, isPage: Bool? = nil) async throws -> PostPage {
        var query = [URLQueryItem(name: "page", value: String(page))]
        if let status { query.append(.init(name: "status", value: status.rawValue)) }
        if let isPage { query.append(.init(name: "is_page", value: isPage ? "true" : "false")) }
        return try await send("GET", "post/", query: query)
    }

    func post(uid: String) async throws -> Post {
        try await send("GET", "post/\(uid)/")
    }

    func createPost(_ input: PostInput) async throws -> Post {
        try await send("POST", "post/", body: input)
    }

    func updatePost(uid: String, _ input: PostInput) async throws -> Post {
        try await send("PATCH", "post/\(uid)/", body: input)
    }

    /// Deletes a post for good. There is no trash.
    func deletePost(uid: String) async throws {
        _ = try await sendRaw(makeRequest("DELETE", "post/\(uid)/"))
    }

    // MARK: Blog

    func blog() async throws -> BlogSettings {
        try await send("GET", "blog/")
    }

    func updateBlog(_ input: BlogSettingsInput) async throws -> BlogSettings {
        try await send("PATCH", "blog/", body: input)
    }

    // MARK: Media

    func listMedia(page: Int = 1, type: MediaType? = nil) async throws -> MediaPage {
        var query = [URLQueryItem(name: "page", value: String(page))]
        if let type { query.append(.init(name: "type", value: type.rawValue)) }
        return try await send("GET", "media/", query: query)
    }

    /// Uploads one file as multipart/form-data in a field called `file`.
    /// `raw` keeps the original size and format of images.
    func uploadMedia(fileURL: URL, raw: Bool = false) async throws -> MediaFile {
        let fileData = try Data(contentsOf: fileURL)
        let boundary = "BearBoundary-\(UUID().uuidString)"
        var body = Data()
        func append(_ string: String) { body.append(Data(string.utf8)) }

        let name = fileURL.lastPathComponent.replacingOccurrences(of: "\"", with: "")
        append("--\(boundary)\r\n")
        append("Content-Disposition: form-data; name=\"file\"; filename=\"\(name)\"\r\n")
        append("Content-Type: \(Self.mimeType(for: fileURL))\r\n\r\n")
        body.append(fileData)
        append("\r\n")
        if raw {
            append("--\(boundary)\r\n")
            append("Content-Disposition: form-data; name=\"raw\"\r\n\r\ntrue\r\n")
        }
        append("--\(boundary)--\r\n")

        var request = try makeRequest("POST", "media/")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        request.timeoutInterval = 60
        return try decode(try await sendRaw(request))
    }

    func deleteMedia(id: String) async throws {
        _ = try await sendRaw(makeRequest("DELETE", "media/\(id)/"))
    }

    static func mimeType(for url: URL) -> String {
        switch url.pathExtension.lowercased() {
        case "jpg", "jpeg": return "image/jpeg"
        case "png": return "image/png"
        case "gif": return "image/gif"
        case "webp": return "image/webp"
        case "svg": return "image/svg+xml"
        case "avif": return "image/avif"
        case "heic": return "image/heic"
        case "ico": return "image/x-icon"
        case "mp4": return "video/mp4"
        case "mov": return "video/quicktime"
        case "webm": return "video/webm"
        case "mp3": return "audio/mpeg"
        case "wav": return "audio/wav"
        case "ogg": return "audio/ogg"
        case "m4a": return "audio/mp4"
        case "pdf": return "application/pdf"
        case "txt": return "text/plain"
        case "csv": return "text/csv"
        case "woff": return "font/woff"
        case "woff2": return "font/woff2"
        case "ttf": return "font/ttf"
        case "otf": return "font/otf"
        default: return "application/octet-stream"
        }
    }

    // MARK: Transport

    private func send<T: Decodable>(
        _ method: String,
        _ path: String,
        query: [URLQueryItem] = [],
        body: (any Encodable)? = nil
    ) async throws -> T {
        var request = try makeRequest(method, path, query: query)
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try Self.encoder.encode(AnyEncodable(body))
        }
        return try decode(try await sendRaw(request))
    }

    private func decode<T: Decodable>(_ data: Data) throws -> T {
        do {
            return try Self.decoder.decode(T.self, from: data)
        } catch {
            throw BearError.decoding(error)
        }
    }

    private func makeRequest(_ method: String, _ path: String, query: [URLQueryItem] = []) throws -> URLRequest {
        guard var components = URLComponents(url: baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false) else {
            throw BearError.invalidSubdomain
        }
        // appendingPathComponent drops the trailing slash Bear expects.
        if path.hasSuffix("/") && !components.path.hasSuffix("/") { components.path += "/" }
        if !query.isEmpty { components.queryItems = query }
        guard let url = components.url else { throw BearError.invalidSubdomain }

        var request = URLRequest(url: url, timeoutInterval: 30)
        request.httpMethod = method
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        return request
    }

    private func sendRaw(_ request: URLRequest, isRetry: Bool = false) async throws -> Data {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError() // the view that asked went away; not something to show
        } catch {
            throw BearError.transport(error)
        }
        guard let http = response as? HTTPURLResponse else {
            throw BearError.server(status: 0, message: "No HTTP response")
        }

        switch http.statusCode {
        case 200..<300:
            return data
        case 400:
            throw BearError.badRequest(Self.message(from: data) ?? "Bad request")
        case 401:
            throw BearError.unauthorized
        case 403:
            throw BearError.forbidden(Self.message(from: data))
        case 404:
            throw BearError.notFound
        case 413:
            throw BearError.tooLarge
        case 429:
            let retry = http.value(forHTTPHeaderField: "Retry-After").flatMap(Int.init)
            // Wait once for short limits, then try again; otherwise surface the error.
            if !isRetry, let retry, retry <= 15 {
                try? await Task.sleep(nanoseconds: UInt64(retry) * 1_000_000_000)
                return try await sendRaw(request, isRetry: true)
            }
            throw BearError.rateLimited(retryAfter: retry)
        case 502:
            throw BearError.storage(Self.message(from: data))
        default:
            throw BearError.server(status: http.statusCode, message: Self.message(from: data) ?? "Unknown error")
        }
    }

    private static func message(from data: Data) -> String? {
        struct Payload: Decodable { let error: String? }
        return (try? JSONDecoder().decode(Payload.self, from: data))?.error
    }

    // MARK: Coding

    static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let string = try container.decode(String.self)
            if let date = BearDate.parse(string) { return date }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unrecognised date: \(string)")
        }
        return decoder
    }

    static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(BearDate.format(date))
        }
        return encoder
    }
}

enum BearDate {
    static func parse(_ string: String) -> Date? {
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFraction.date(from: string) { return date }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: string)
    }

    static func format(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = .current
        return formatter.string(from: date)
    }
}

private struct AnyEncodable: Encodable {
    let wrapped: any Encodable
    init(_ wrapped: any Encodable) { self.wrapped = wrapped }
    func encode(to encoder: Encoder) throws { try wrapped.encode(to: encoder) }
}
