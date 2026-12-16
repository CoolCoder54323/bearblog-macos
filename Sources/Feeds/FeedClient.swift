import Foundation

/// Downloads feeds and finds the feed behind a blog's address.
struct FeedClient: Sendable {
    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    /// Fetches and parses a known feed URL.
    func load(_ url: URL) async throws -> ParsedFeed {
        let (data, finalURL) = try await fetch(url)
        return try FeedParser.parse(data, baseURL: finalURL)
    }

    /// Accepts a feed URL or a normal blog address ("someone.bearblog.dev") and returns the feed it finds.
    func discover(_ input: String) async throws -> (url: URL, feed: ParsedFeed) {
        guard let start = Self.normalize(input) else { throw FeedError.invalidURL }
        let (data, finalURL) = try await fetch(start)

        if let feed = try? FeedParser.parse(data, baseURL: finalURL) {
            return (finalURL, feed)
        }

        // It's a web page: look for <link rel="alternate" type="application/rss+xml" ...>, then common paths.
        var candidates = Self.alternateLinks(in: String(decoding: data, as: UTF8.self), base: finalURL)
        if let root = URL(string: "/", relativeTo: finalURL)?.absoluteURL {
            for path in ["feed/", "feed", "rss.xml", "atom.xml", "feed.xml", "index.xml", "rss"] {
                if let url = URL(string: path, relativeTo: root)?.absoluteURL { candidates.append(url) }
            }
        }

        var seen: Set<URL> = [finalURL]
        for candidate in candidates {
            guard seen.insert(candidate).inserted else { continue }
            if let (candidateData, candidateURL) = try? await fetch(candidate),
                let feed = try? FeedParser.parse(candidateData, baseURL: candidateURL)
            {
                return (candidateURL, feed)
            }
        }
        throw FeedError.noFeedFound
    }

    // MARK: Helpers

    private func fetch(_ url: URL) async throws -> (Data, URL) {
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue(
            "application/rss+xml, application/atom+xml, application/xml;q=0.9, text/xml;q=0.9, text/html;q=0.8, */*;q=0.5",
            forHTTPHeaderField: "Accept"
        )
        request.setValue("BearBlogMac/1.0 (feed reader)", forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await session.data(for: request)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                throw FeedError.http(http.statusCode)
            }
            return (data, response.url ?? url)
        } catch let error as FeedError {
            throw error
        } catch {
            throw FeedError.transport(error)
        }
    }

    /// "someone.bearblog.dev", "feed://x.com/rss" and "https://x.com" all become https URLs.
    static func normalize(_ input: String) -> URL? {
        var string = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !string.isEmpty, !string.contains(" ") else { return nil }
        if string.hasPrefix("feed://") { string = "https://" + string.dropFirst("feed://".count) }
        if string.hasPrefix("http://") { string = "https://" + string.dropFirst("http://".count) } // ATS blocks plain http
        if !string.contains("://") { string = "https://" + string }
        guard let url = URL(string: string), let host = url.host, host.contains(".") else { return nil }
        return url
    }

    static func alternateLinks(in html: String, base: URL) -> [URL] {
        guard let tagRegex = try? NSRegularExpression(pattern: "<link\\b[^>]*>", options: [.caseInsensitive]) else { return [] }
        let ns = html as NSString
        let matches = tagRegex.matches(in: html, range: NSRange(location: 0, length: ns.length))
        return matches.compactMap { match in
            let tag = ns.substring(with: match.range)
            guard let rel = attribute("rel", in: tag)?.lowercased(), rel.contains("alternate"),
                let type = attribute("type", in: tag)?.lowercased(),
                type.contains("rss") || type.contains("atom") || type.contains("xml"),
                let href = attribute("href", in: tag)?.replacingOccurrences(of: "&amp;", with: "&")
            else { return nil }
            guard let url = URL(string: href, relativeTo: base)?.absoluteURL, url.isWebPage else { return nil }
            return url
        }
    }

    static func attribute(_ name: String, in tag: String) -> String? {
        let pattern = "(?<![\\w-])\(name)\\s*=\\s*[\"']([^\"']*)[\"']"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let ns = tag as NSString
        guard let match = regex.firstMatch(in: tag, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return ns.substring(with: match.range(at: 1))
    }
}
