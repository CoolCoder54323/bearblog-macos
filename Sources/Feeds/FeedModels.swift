import Foundation

/// One item from an RSS or Atom feed.
struct FeedEntry: Identifiable, Codable, Hashable, Sendable {
    var id: String
    var title: String
    var link: URL?
    var published: Date?
    /// Short text; may contain HTML.
    var summary: String?
    /// Full content as HTML, when the feed provides it.
    var contentHTML: String?
    var author: String?

    init(
        id: String,
        title: String,
        link: URL? = nil,
        published: Date? = nil,
        summary: String? = nil,
        contentHTML: String? = nil,
        author: String? = nil
    ) {
        self.id = id
        self.title = title
        self.link = link
        self.published = published
        self.summary = summary
        self.contentHTML = contentHTML
        self.author = author
    }
}

struct ParsedFeed: Sendable {
    var title: String
    var siteURL: URL?
    /// The blog's tagline: Atom `<subtitle>` or the RSS channel `<description>`.
    var subtitle: String?
    var entries: [FeedEntry]

    init(title: String, siteURL: URL? = nil, subtitle: String? = nil, entries: [FeedEntry] = []) {
        self.title = title
        self.siteURL = siteURL
        self.subtitle = subtitle
        self.entries = entries
    }
}

enum FeedError: LocalizedError {
    case invalidURL
    case notAFeed
    case noFeedFound
    case http(Int)
    case transport(Error)

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "That doesn't look like a web address."
        case .notAFeed:
            return "That page isn't an RSS or Atom feed."
        case .noFeedFound:
            return "Couldn't find a feed at that address."
        case .http(let status):
            return "The site answered with an error (\(status))."
        case .transport(let error):
            return error.localizedDescription
        }
    }
}
