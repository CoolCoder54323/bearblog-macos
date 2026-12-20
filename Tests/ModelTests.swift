import Foundation
import Testing

@Suite("Models")
struct ModelTests {
    @Test(arguments: ["2026-03-04T05:06:07Z", "2026-03-04T05:06:07.000Z", "2026-03-04T02:06:07-03:00"])
    func parsesDates(string: String) throws {
        #expect(BearDate.parse(string) == (try date("2026-03-04T05:06:07Z")))
    }

    @Test func rejectsInvalidDates() {
        #expect(BearDate.parse("yesterday") == nil)
        #expect(throws: DecodingError.self) { try decodePost(#"{"uid": "a", "title": "", "published_date": "yesterday"}"#) }
    }

    @Test(arguments: [
        (#""publish": false"#, PostStatus.draft),
        (#""publish": false, "published_date": "2020-01-01T00:00:00Z""#, .draft),
        (#""publish": true"#, .published),
        (#""publish": true, "published_date": "2020-01-01T00:00:00Z""#, .published),
        (#""publish": true, "published_date": "2999-01-01T00:00:00Z""#, .scheduled),
        (#""published_date": "2020-01-01T00:00:00Z""#, .published),
        (#""slug": "x""#, .draft)
    ])
    func derivesStatus(fields: String, expected: PostStatus) throws {
        #expect(try decodePost(#"{"uid": "a", "title": "", \#(fields)}"#).status == expected)
    }

    @Test func buildsPreviewLinksForDraftsOnly() throws {
        func preview(_ fields: String) throws -> String? {
            try decodePost(#"{"uid": "a", "title": "", \#(fields)}"#).previewURL?.absoluteString
        }
        #expect(try preview(#""url": "https://b.dev/x/", "token": "t1""#) == "https://b.dev/x/?token=t1")
        #expect(try preview(#""url": "https://b.dev/x/?a=1", "token": "t1""#) == "https://b.dev/x/?a=1&token=t1")
        #expect(try preview(#""url": "https://b.dev/x/", "token": """#) == nil)
        #expect(try preview(#""url": "https://b.dev/x/""#) == nil)
    }

    @Test(arguments: [
        (#""publish": true, "url": "https://b.dev/post/""#, "https://b.dev/post/"),
        (#""publish": true, "published_date": "2020-01-01T00:00:00Z", "url": "http://b.dev/post/""#, "http://b.dev/post/"),
        (#""published_date": "2020-01-01T00:00:00Z", "url": "https://b.dev/post/""#, "https://b.dev/post/"),
        (#""publish": true, "url": "https://b.dev/post/", "token": "stale""#, "https://b.dev/post/"),
        (#""publish": false, "url": "https://b.dev/draft/", "token": "secret""#, nil),
        (#""publish": false, "url": "https://b.dev/draft/""#, nil),
        (#""url": "https://b.dev/implicit-draft/", "token": "secret""#, nil),
        (#""publish": true, "published_date": "2999-01-01T00:00:00Z", "url": "https://b.dev/future/""#, nil),
        (#""publish": true"#, nil),
        (#""publish": true, "url": """#, nil),
        (#""publish": true, "url": "file:///etc/passwd""#, nil),
        (#""publish": true, "url": "smb://host/share""#, nil),
        (#""publish": true, "url": "javascript:alert(1)""#, nil)
    ])
    func sharesOnlyPublishedWebPosts(fields: String, expected: String?) throws {
        let post = try decodePost(#"{"uid": "a", "title": "", \#(fields)}"#)
        #expect(post.shareURL?.absoluteString == expected)
    }

    @Test func decodesEntitiesOnce() {
        #expect("Use &amp;lt;b&amp;gt; &amp; <i>x</i>".strippingHTML == "Use &lt;b&gt; & x")
    }

    @Test func mediaBecomesMarkdown() throws {
        func media(_ json: String) throws -> MediaFile { try BearClient.decoder.decode(MediaFile.self, from: Data(json.utf8)) }
        #expect(
            try media(#"{"id": 1, "url": "https://x/a.png", "name": "a.png", "type": "image"}"#).markdown == "![a.png](https://x/a.png)")
        #expect(try media(#"{"id": "1", "url": "https://x/a.pdf", "type": "document"}"#).markdown == "[file](https://x/a.pdf)")
    }
}

@Suite("PostDraft")
struct PostDraftTests {
    private func savedPost() throws -> PostDraft {
        PostDraft(
            try decodePost(
                #"{"uid": "a", "title": "Hi", "content": "Body", "publish": true, "published_date": "2026-01-01T00:00:00Z", "tags": ["a", "b"]}"#
            ))
    }

    private func keys(_ input: PostInput) throws -> Set<String> {
        let object = try JSONSerialization.jsonObject(with: BearClient.encoder.encode(input))
        return Set(try #require(object as? [String: Any]).keys)
    }

    @Test func copiesThePost() throws {
        let draft = try savedPost()
        #expect(draft.title == "Hi")
        #expect(draft.publish)
        #expect(draft.hasDate)
        #expect(draft.tags == "a, b")
    }

    @Test func unchangedDraftSendsNothing() throws {
        let original = try savedPost()
        #expect(try keys(original.input(comparedTo: original)).isEmpty)
    }

    @Test func sendsOnlyChangedFields() throws {
        let original = try savedPost()
        var draft = original
        draft.content = ""
        draft.tags = " b, ,c "
        let input = draft.input(comparedTo: original)

        #expect(try keys(input) == ["content", "tags"])
        #expect(input.content?.isEmpty == true, "Clearing a field has to be sent")
        #expect(input.tags == ["b", "c"])
    }

    @Test func sendsAChangedDate() throws {
        let original = try savedPost()
        var draft = original
        draft.publishedDate = try date("2027-01-01T00:00:00Z")
        #expect(try keys(draft.input(comparedTo: original)) == ["published_date"])
    }

    @Test func newPostLeavesOutEmptyText() throws {
        var draft = PostDraft(isPage: true)
        draft.title = "Hello"
        let input = draft.input(comparedTo: nil)

        #expect(input.title == "Hello")
        #expect(input.isPage == true)
        #expect(input.slug == nil)
        #expect(input.metaDescription == nil)
        #expect(input.publishedDate == nil)
    }

    @Test(arguments: [
        ("Dummy post", "dummy-post"), ("Olá, Mundo!", "ola-mundo"), ("  --a  b--  ", "a-b"), ("", ""), ("!!!", "")
    ])
    func previewsTheSlug(title: String, expected: String) {
        var draft = PostDraft()
        draft.title = title
        #expect(draft.slugPreview == expected)
    }

    @Test(arguments: [(0, "–"), (1, "< 1 min"), (237, "< 1 min"), (238, "≈ 1 min"), (618, "≈ 3 min")])
    func estimatesReadingTime(words: Int, expected: String) {
        var draft = PostDraft()
        draft.content = Array(repeating: "word", count: words).joined(separator: " \n")
        #expect(draft.wordCount == words)
        #expect(draft.readingTime == expected)
    }
}
