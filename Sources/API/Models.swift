import Foundation

// MARK: - Posts

enum PostStatus: String, Sendable, CaseIterable {
    case draft, published, scheduled
}

/// A post or page as returned by the Bear API.
/// List responses omit `content`; fetch a single post to get it.
struct Post: Codable, Identifiable, Hashable, Sendable {
    var uid: String
    var title: String
    var content: String?
    var slug: String?
    var publish: Bool?
    var publishedDate: Date?
    var tags: [String]?
    var isPage: Bool?
    var discoverable: Bool?
    var alias: String?
    var canonicalUrl: String?
    var metaDescription: String?
    var metaImage: String?
    var className: String?
    var lang: String?
    var url: String?
    var lastModified: Date?
    /// Drafts only: add ?token=TOKEN to the url for a shareable preview link.
    var token: String?

    var id: String { uid }

    var previewURL: URL? {
        guard let url, let token, !token.isEmpty else { return nil }
        return URL(string: url + (url.contains("?") ? "&" : "?") + "token=" + token)
    }

    var status: PostStatus {
        if publish == false { return .draft }
        if let date = publishedDate, date > Date() { return .scheduled }
        if publish == true || publishedDate != nil { return .published }
        return .draft
    }
}

/// Body for creating or updating a post. Nil fields are omitted, so PATCH only changes what you set.
struct PostInput: Encodable, Sendable {
    var title: String?
    var content: String?
    var slug: String?
    var publish: Bool?
    var publishedDate: Date?
    var tags: [String]?
    var isPage: Bool?
    var discoverable: Bool?
    var alias: String?
    var canonicalUrl: String?
    var metaDescription: String?
    var metaImage: String?
    var className: String?
    var lang: String?

    init(
        title: String? = nil,
        content: String? = nil,
        slug: String? = nil,
        publish: Bool? = nil,
        publishedDate: Date? = nil,
        tags: [String]? = nil,
        isPage: Bool? = nil,
        discoverable: Bool? = nil,
        alias: String? = nil,
        canonicalUrl: String? = nil,
        metaDescription: String? = nil,
        metaImage: String? = nil,
        className: String? = nil,
        lang: String? = nil
    ) {
        self.title = title
        self.content = content
        self.slug = slug
        self.publish = publish
        self.publishedDate = publishedDate
        self.tags = tags
        self.isPage = isPage
        self.discoverable = discoverable
        self.alias = alias
        self.canonicalUrl = canonicalUrl
        self.metaDescription = metaDescription
        self.metaImage = metaImage
        self.className = className
        self.lang = lang
    }
}

struct PostPage: Decodable, Sendable {
    var posts: [Post]
    var count: Int?
    var page: Int
    var pageSize: Int?
    var nextPage: Int?
}

// MARK: - Blog settings

struct BlogSettings: Codable, Hashable, Sendable {
    var title: String?
    var content: String?
    var favicon: String?
    var author: String?
    var metaDescription: String?
    var metaImage: String?
    var nav: String?
    var customStyles: String?
    var robotsTxt: String?
    var dateFormat: String?
    var lastModified: Date?

    init() {}
}

/// Body for `PATCH blog/`. Nil fields are omitted.
struct BlogSettingsInput: Encodable, Sendable {
    var title: String?
    var content: String?
    var favicon: String?
    var author: String?
    var metaDescription: String?
    var metaImage: String?
    var nav: String?
    var customStyles: String?
    var robotsTxt: String?
    var dateFormat: String?

    init(
        title: String? = nil,
        content: String? = nil,
        favicon: String? = nil,
        author: String? = nil,
        metaDescription: String? = nil,
        metaImage: String? = nil,
        nav: String? = nil,
        customStyles: String? = nil,
        robotsTxt: String? = nil,
        dateFormat: String? = nil
    ) {
        self.title = title
        self.content = content
        self.favicon = favicon
        self.author = author
        self.metaDescription = metaDescription
        self.metaImage = metaImage
        self.nav = nav
        self.customStyles = customStyles
        self.robotsTxt = robotsTxt
        self.dateFormat = dateFormat
    }
}

// MARK: - Media

enum MediaType: String, Sendable, CaseIterable {
    case image, video, audio, document, font
}

struct MediaFile: Codable, Identifiable, Hashable, Sendable {
    var id: String
    var url: String
    var name: String?
    var type: String?
    var tags: [String]?
    var createdAt: Date?

    var isImage: Bool { type == "image" }

    /// Markdown snippet for inserting into a post.
    var markdown: String {
        let label = name ?? "file"
        return isImage ? "![\(label)](\(url))" : "[\(label)](\(url))"
    }

    // Bear may send numeric ids; accept both.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let s = try? c.decode(String.self, forKey: .id) { id = s } else { id = String(try c.decode(Int.self, forKey: .id)) }
        url = try c.decode(String.self, forKey: .url)
        name = try c.decodeIfPresent(String.self, forKey: .name)
        type = try c.decodeIfPresent(String.self, forKey: .type)
        tags = try? c.decodeIfPresent([String].self, forKey: .tags)
        createdAt = try? c.decodeIfPresent(Date.self, forKey: .createdAt)
    }
}

struct MediaPage: Decodable, Sendable {
    var media: [MediaFile]
    var count: Int?
    var page: Int?
    var pageSize: Int?
    var nextPage: Int?
}
