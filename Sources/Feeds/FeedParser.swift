import Foundation

/// Parses RSS 2.0, RSS 1.0 (RDF) and Atom feeds.
enum FeedParser {
    /// - Parameter baseURL: used to turn relative links into absolute ones.
    static func parse(_ data: Data, baseURL: URL? = nil) throws -> ParsedFeed {
        let delegate = FeedDelegate(baseURL: baseURL)
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = false
        parser.delegate = delegate
        _ = parser.parse() // lenient: keep whatever was read before an error

        guard delegate.isFeed else { throw FeedError.notAFeed }
        let site = delegate.siteLink.flatMap { URL(string: $0, relativeTo: baseURL)?.absoluteURL }
        return ParsedFeed(title: delegate.feedTitle, siteURL: site, subtitle: delegate.feedSubtitle, entries: delegate.entries)
    }
}

enum FeedDate {
    static func parse(_ raw: String?) -> Date? {
        guard let string = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !string.isEmpty else { return nil }

        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = iso.date(from: string) { return date }
        iso.formatOptions = [.withInternetDateTime]
        if let date = iso.date(from: string) { return date }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        let formats = [
            "EEE, dd MMM yyyy HH:mm:ss Z",
            "EEE, dd MMM yyyy HH:mm:ss zzz",
            "EEE, d MMM yyyy HH:mm:ss Z",
            "EEE, d MMM yyyy HH:mm:ss zzz",
            "EEE, dd MMM yyyy HH:mm Z",
            "dd MMM yyyy HH:mm:ss Z",
            "yyyy-MM-dd'T'HH:mm:ss",
            "yyyy-MM-dd HH:mm:ss",
            "yyyy-MM-dd"
        ]
        for format in formats {
            formatter.dateFormat = format
            if let date = formatter.date(from: string) { return date }
        }
        return nil
    }
}

private final class FeedDelegate: NSObject, XMLParserDelegate {
    struct Draft {
        var id: String?
        var title = ""
        var link: String?
        var published: String?
        var updated: String?
        var summary: String?
        var content: String?
        var author: String?
    }

    let baseURL: URL?
    var feedTitle = ""
    var siteLink: String?
    var feedSubtitle: String?
    var entries: [FeedEntry] = []
    var isFeed = false

    private var text = ""
    private var draft: Draft?
    private var inImage = false
    private var inSource = false
    private var inAuthor = false

    init(baseURL: URL?) { self.baseURL = baseURL }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        text = ""
        switch elementName {
        case "rss", "feed", "rdf:RDF", "RDF":
            isFeed = true
        case "item", "entry":
            draft = Draft()
        case "image":
            inImage = true
        case "source":
            inSource = true
        case "author":
            inAuthor = true
        case "link":
            // Atom style: <link href="..." rel="alternate"/>
            if let href = attributeDict["href"], (attributeDict["rel"] ?? "alternate") == "alternate" {
                if draft != nil {
                    if draft?.link == nil { draft?.link = href }
                } else if siteLink == nil {
                    siteLink = href
                }
            }
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        if let string = String(data: CDATABlock, encoding: .utf8) { text += string }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        text = ""

        switch elementName {
        case "item", "entry":
            if let draft { finish(draft) }
            draft = nil
            return
        case "image":
            inImage = false
        case "source":
            inSource = false
        case "author":
            inAuthor = false
        default:
            break
        }

        guard !value.isEmpty else { return }
        if draft != nil {
            readEntryElement(elementName, value)
        } else if !inImage {
            readChannelElement(elementName, value)
        }
    }

    private func readEntryElement(_ name: String, _ value: String) {
        switch name {
        case "title":
            if !inImage, !inSource { draft?.title = value }
        case "link":
            // RSS style: <link>https://...</link>
            if draft?.link == nil { draft?.link = value }
        case "guid", "id":
            if !inSource { draft?.id = value }
        case "pubDate", "published", "dc:date":
            draft?.published = value
        case "updated":
            draft?.updated = value
        case "description", "summary":
            draft?.summary = value
        case "content:encoded", "content":
            draft?.content = value
        case "name":
            if inAuthor { draft?.author = value }
        case "author":
            draft?.author = value
        case "dc:creator":
            if draft?.author == nil { draft?.author = value }
        default:
            break
        }
    }

    private func readChannelElement(_ name: String, _ value: String) {
        switch name {
        case "title":
            if !inSource, feedTitle.isEmpty { feedTitle = value }
        case "link":
            if siteLink == nil { siteLink = value }
        case "description":
            if feedSubtitle == nil { feedSubtitle = value }
        case "subtitle":
            feedSubtitle = value
        default:
            break
        }
    }

    private func finish(_ draft: Draft) {
        let id = draft.id ?? draft.link ?? draft.title
        guard !id.isEmpty else { return }
        let link = draft.link.flatMap { URL(string: $0, relativeTo: baseURL)?.absoluteURL }
        entries.append(
            FeedEntry(
                id: id,
                title: draft.title,
                link: link,
                published: FeedDate.parse(draft.published ?? draft.updated),
                summary: draft.summary,
                contentHTML: draft.content,
                author: draft.author
            ))
    }
}
