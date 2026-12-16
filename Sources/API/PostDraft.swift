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

    /// Same post content. The date only counts when it's in use: without one, every copy holds a different "now".
    func matches(_ other: PostDraft) -> Bool {
        guard !hasDate, !other.hasDate else { return self == other }
        var copy = self
        copy.publishedDate = other.publishedDate
        return copy == other
    }

    /// After saving `before`: what Bear returned, plus whatever was edited since the save started.
    func rebased(from before: PostDraft, onto saved: PostDraft) -> PostDraft {
        var result = saved
        func keep<T: Equatable>(_ keyPath: WritableKeyPath<PostDraft, T>) {
            if self[keyPath: keyPath] != before[keyPath: keyPath] { result[keyPath: keyPath] = self[keyPath: keyPath] }
        }
        for keyPath in [
            \.title, \.content, \.slug, \.tags, \.alias, \.canonicalUrl, \.metaDescription, \.metaImage, \.className, \.lang
        ] as [WritableKeyPath<PostDraft, String>] { keep(keyPath) }
        for keyPath in [\.publish, \.isPage, \.discoverable] as [WritableKeyPath<PostDraft, Bool>] { keep(keyPath) }
        if hasDate != before.hasDate || publishedDate != before.publishedDate {
            result.hasDate = hasDate
            result.publishedDate = publishedDate
        }
        return result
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

// MARK: - Shown while writing

extension PostDraft {
    /// Approximation of the slug Bear generates from the title (the server has the final say).
    var slugPreview: String {
        let folded = title.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current).lowercased()
        let dashed = folded.map { $0.isLetter || $0.isNumber ? String($0) : "-" }.joined()
        return dashed.split(separator: "-").joined(separator: "-")
    }

    var wordCount: Int { content.split { $0.isWhitespace || $0.isNewline }.count }

    /// Rough estimate: average silent reading speed is ~238 wpm (Brysbaert, 2019).
    var readingTime: String {
        let minutes = Double(wordCount) / 238
        if wordCount == 0 { return "–" }
        return minutes < 1 ? "< 1 min" : "≈ \(Int(minutes.rounded())) min"
    }
}
