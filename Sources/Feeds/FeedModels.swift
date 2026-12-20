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

    /// The article's web address, when it is a web page safe to share.
    var shareURL: URL? { link?.isWebPage == true ? link : nil }
}

struct ParsedFeed: Sendable {
    var title: String
    var siteURL: URL?
    var entries: [FeedEntry] = []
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
