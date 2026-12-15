import Foundation

/// Editable copy of a post's fields.
struct PostDraft: Equatable, Codable, Sendable {
    var title = ""
    var content = ""
    var slug = ""
    var publish = false
    var hasDate = false
    var publishedDate = Date()
    var tags = ""
    var isPage = false
    var discoverable = false
    var alias = ""
    var canonicalUrl = ""
    var metaDescription = ""
    var metaImage = ""
    var className = ""
    var lang = ""

    init(isPage: Bool = false) { self.isPage = isPage }

    init(_ post: Post) {
        title = post.title
        content = post.content ?? ""
        slug = post.slug ?? ""
        publish = post.publish ?? (post.status != .draft)
        hasDate = post.publishedDate != nil
        publishedDate = post.publishedDate ?? Date()
        tags = (post.tags ?? []).joined(separator: ", ")
        isPage = post.isPage ?? false
        discoverable = post.discoverable ?? false
        alias = post.alias ?? ""
        canonicalUrl = post.canonicalUrl ?? ""
        metaDescription = post.metaDescription ?? ""
        metaImage = post.metaImage ?? ""
        className = post.className ?? ""
        lang = post.lang ?? ""
    }

    var tagList: [String] {
        tags.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// Body for the API. With an `original`, only changed fields are sent (PATCH semantics);
    /// without one (new post), empty fields are left out so Bear fills in defaults.
    func input(comparedTo original: PostDraft?) -> PostInput {
        func pick<T: Equatable>(_ keyPath: KeyPath<PostDraft, T>) -> T? {
            guard let original else { return self[keyPath: keyPath] }
            return original[keyPath: keyPath] == self[keyPath: keyPath] ? nil : self[keyPath: keyPath]
        }
        func text(_ keyPath: KeyPath<PostDraft, String>) -> String? {
            let value = pick(keyPath)
            if original == nil, value?.isEmpty == true { return nil }
            return value
        }
        var input = PostInput(
            title: text(\.title),
            content: text(\.content),
            slug: text(\.slug),
            publish: pick(\.publish),
            isPage: pick(\.isPage),
            discoverable: pick(\.discoverable),
            alias: text(\.alias),
            canonicalUrl: text(\.canonicalUrl),
            metaDescription: text(\.metaDescription),
            metaImage: text(\.metaImage),
            className: text(\.className),
            lang: text(\.lang)
        )
        if original?.tags != tags { input.tags = tagList }
        if hasDate, original == nil || original?.hasDate != hasDate || original?.publishedDate != publishedDate {
            input.publishedDate = publishedDate
        }
        return input
    }
}
