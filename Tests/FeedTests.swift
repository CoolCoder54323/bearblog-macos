import Foundation
import Testing

private let rss = """
    <?xml version="1.0"?>
    <rss version="2.0"><channel>
      <title>My blog</title><link>https://blog.dev/</link><description>Tagline</description>
      <image><title>Logo</title><link>https://logo.dev/</link></image>
      <item>
        <title>First &amp; best</title><link>/first/</link><guid>id-1</guid>
        <pubDate>Wed, 04 Mar 2026 05:06:07 +0000</pubDate><dc:creator>Ana</dc:creator>
        <description>Short</description><content:encoded><![CDATA[<p>Long</p>]]></content:encoded>
      </item>
      <item><title>No guid</title><link>https://blog.dev/second/</link></item>
      <item></item>
    </channel></rss>
    """

private let atom = """
    <feed xmlns="http://www.w3.org/2005/Atom">
      <title>Atom blog</title><subtitle>Sub</subtitle>
      <link rel="self" href="https://atom.dev/feed/"/><link href="https://atom.dev/"/>
      <entry>
        <id>tag:1</id><title>Entry</title><link rel="edit" href="/edit"/><link rel="alternate" href="/entry/"/>
        <updated>2026-03-04T05:06:07Z</updated><author><name>Rui</name></author>
        <summary>S</summary><content type="html">&lt;b&gt;C&lt;/b&gt;</content>
      </entry>
    </feed>
    """

@Suite("FeedParser")
struct FeedParserTests {
    @Test func parsesRSS() throws {
        let feed = try FeedParser.parse(Data(rss.utf8), baseURL: URL(string: "https://blog.dev/feed/"))
        #expect(feed.title == "My blog")
        #expect(feed.siteURL?.absoluteString == "https://blog.dev/")
        #expect(feed.entries.map(\.id) == ["id-1", "https://blog.dev/second/"])

        let first = try #require(feed.entries.first)
        #expect(first.title == "First & best")
        #expect(first.link?.absoluteString == "https://blog.dev/first/")
        #expect(first.published == (try date("2026-03-04T05:06:07Z")))
        #expect(first.summary == "Short")
        #expect(first.contentHTML == "<p>Long</p>")
        #expect(first.author == "Ana")
    }

    @Test func parsesAtom() throws {
        let feed = try FeedParser.parse(Data(atom.utf8), baseURL: URL(string: "https://atom.dev/feed/"))
        #expect(feed.title == "Atom blog")
        #expect(feed.siteURL?.absoluteString == "https://atom.dev/")

        let entry = try #require(feed.entries.first)
        #expect(entry.link?.absoluteString == "https://atom.dev/entry/")
        #expect(entry.published == (try date("2026-03-04T05:06:07Z")))
        #expect(entry.contentHTML == "<b>C</b>")
        #expect(entry.author == "Rui")
    }

    @Test func keepsWhatItReadBeforeBrokenXML() throws {
        let broken = "<rss><channel><title>T</title><item><guid>1</guid></item><item><guid>2</gu"
        #expect(try FeedParser.parse(Data(broken.utf8)).entries.map(\.id) == ["1"])
    }

    /// Entries with real HTML elements used to show up empty, and a copied entry took its source's date.
    @Test func parsesXHTMLAndIgnoresTheSource() throws {
        let atom = """
            <feed xmlns="http://www.w3.org/2005/Atom"><title>T</title>
            <entry><id>1</id><title>E</title><updated>2026-03-04T05:06:07Z</updated>
            <source><id>other</id><title>Other</title><updated>2001-01-01T00:00:00Z</updated>
              <link href="https://other.example/"/><author><name>Someone</name></author></source>
            <link href="https://a.example/1"/><author><name>Rui</name></author>
            <content type="xhtml"><xhtml:div xmlns:xhtml="http://www.w3.org/1999/xhtml"><p class="a &quot;b&quot;">1 &lt; 2<br/>
            <img src="x.png?a=1&amp;b=2"/></p><![CDATA[<i>]]></xhtml:div></content></entry></feed>
            """
        let entry = try #require(try FeedParser.parse(Data(atom.utf8)).entries.first)
        #expect(entry.id == "1")
        #expect(entry.title == "E")
        #expect(entry.author == "Rui")
        #expect(entry.link?.absoluteString == "https://a.example/1")
        #expect(entry.published == (try date("2026-03-04T05:06:07Z")))
        let html = try #require(entry.contentHTML)
        #expect(html.contains(#"<p class="a &quot;b&quot;">1 &lt; 2<br>"#))
        #expect(html.contains(#"<img src="x.png?a=1&amp;b=2"></p>&lt;i&gt;</div>"#))
        #expect(!html.contains("</br>"))
    }

    @Test(arguments: ["<html><body>Hi</body></html>", "plain text", ""])
    func rejectsOtherDocuments(document: String) {
        #expect(throws: FeedError.self) { try FeedParser.parse(Data(document.utf8)) }
    }

    @Test(arguments: [
        "2026-03-04T05:06:07Z", "2026-03-04T05:06:07.000Z", "Wed, 04 Mar 2026 05:06:07 GMT", "Wed, 4 Mar 2026 02:06:07 -0300",
        " 04 Mar 2026 05:06:07 +0000\n"
    ])
    func parsesFeedDates(string: String) throws {
        #expect(FeedDate.parse(string) == (try date("2026-03-04T05:06:07Z")))
    }

    @Test func ignoresInvalidFeedDates() {
        #expect(FeedDate.parse(nil) == nil)
        #expect(FeedDate.parse(" ") == nil)
        #expect(FeedDate.parse("soon") == nil)
    }
}

@Suite("FeedClient")
struct FeedClientTests {
    @Test(arguments: [
        ("someone.bearblog.dev", "https://someone.bearblog.dev"), ("feed://x.com/rss", "https://x.com/rss"),
        ("http://x.com", "https://x.com"), (" https://x.com/feed/ ", "https://x.com/feed/")
    ])
    func normalizesAddresses(input: String, expected: String) {
        #expect(FeedClient.normalize(input)?.absoluteString == expected)
    }

    @Test(arguments: ["", "two words", "localhost"])
    func rejectsInvalidAddresses(input: String) async {
        #expect(FeedClient.normalize(input) == nil)
        await #expect(throws: FeedError.self) { try await FeedClient(session: StubServer().session).discover(input) }
    }

    @Test func findsFeedLinksInHTML() throws {
        let html = """
            <link rel="stylesheet" type="text/css" href="/a.css">
            <LINK href='/feed/?a=1&amp;b=2' type='application/rss+xml' rel='alternate'>
            <link rel="alternate" hreflang="pt" href="/pt/">
            <link rel="alternate" type="application/atom+xml" href="https://other.dev/atom">
            """
        let base = try #require(URL(string: "https://blog.dev/post/"))
        let links = FeedClient.alternateLinks(in: html, base: base).map(\.absoluteString)
        #expect(links == ["https://blog.dev/feed/?a=1&b=2", "https://other.dev/atom"])
    }

    @Test func discoversADirectFeed() async throws {
        let server = StubServer(pages: ["https://blog.dev/feed/": rss])
        let found = try await FeedClient(session: server.session).discover("blog.dev/feed/")
        #expect(found.url.absoluteString == "https://blog.dev/feed/")
        #expect(found.feed.title == "My blog")
    }

    @Test func discoversTheFeedLinkedFromAPage() async throws {
        let page = #"<html><link rel="alternate" type="application/rss+xml" href="/posts.rss"></html>"#
        let server = StubServer(pages: ["https://blog.dev": page, "https://blog.dev/posts.rss": rss])
        #expect(try await FeedClient(session: server.session).discover("blog.dev").url.absoluteString == "https://blog.dev/posts.rss")
    }

    @Test func fallsBackToCommonPaths() async throws {
        let server = StubServer(pages: ["https://blog.dev/about": "<html></html>", "https://blog.dev/atom.xml": atom])
        #expect(try await FeedClient(session: server.session).discover("blog.dev/about").url.absoluteString == "https://blog.dev/atom.xml")
    }

    @Test func reportsFailures() async throws {
        let pageOnly = FeedClient(session: StubServer(pages: ["https://blog.dev": "<html></html>"]).session)
        let noFeed = await #expect(throws: FeedError.self) { try await pageOnly.discover("blog.dev") }
        #expect(noFeed?.errorDescription == "Couldn't find a feed at that address.")

        let missing = await #expect(throws: FeedError.self) { try await pageOnly.discover("gone.dev") }
        #expect(missing?.errorDescription == "The site answered with an error (404).")
    }
}

@MainActor
@Suite("FeedStore")
struct FeedStoreTests {
    private let folder: TemporaryFolder
    private let feedURL = URL(string: "https://blog.dev/feed/")!

    init() throws { folder = try TemporaryFolder() }

    private func store(_ server: StubServer = StubServer(status: 500)) -> FeedStore {
        FeedStore(directory: folder.url, client: FeedClient(session: server.session))
    }

    private func feed(_ ids: String..., published: Date? = nil) -> ParsedFeed {
        ParsedFeed(title: "Blog", entries: ids.map { FeedEntry(id: $0, title: $0, published: published) })
    }

    @Test func subscribesOnce() throws {
        let store = store()
        try store.subscribe(feedURL: feedURL, feed: feed("a", "b", "a"))
        #expect(store.isSubscribed(to: feedURL))
        #expect(store.entries.map(\.entry.id) == ["a", "b"], "Repeated ids are dropped")
        #expect(throws: FeedStoreError.self) { try store.subscribe(feedURL: feedURL, feed: feed("a")) }
    }

    @Test func tracksAndRemembersReadState() throws {
        let first = store()
        try first.subscribe(feedURL: feedURL, feed: feed("a", "b", "c"))
        first.markRead(first.entries[0])
        first.markRead(first.entries[1])
        first.markUnread(first.entries[1])
        #expect(first.unreadCount() == 2)

        let reopened = store()
        #expect(reopened.subscriptions == first.subscriptions)
        #expect(reopened.isRead(reopened.entries[0]))
        #expect(reopened.unreadCount() == 2)

        reopened.markAllRead(feedID: reopened.subscriptions[0].id)
        #expect(reopened.unreadCount() == 0)
        reopened.clearReadHistory()
        #expect(reopened.unreadCount() == 3)
    }

    @Test func sortsNewestFirst() throws {
        let store = store()
        try store.subscribe(feedURL: feedURL, feed: feed("old", published: try date("2020-01-01T00:00:00Z")))
        let other = try #require(URL(string: "https://other.dev/feed/"))
        try store.subscribe(feedURL: other, feed: feed("new", published: try date("2026-01-01T00:00:00Z")))
        #expect(store.timeline.map(\.entry.id) == ["new", "old"])
        #expect(store.entries(for: store.subscriptions[0].id).map(\.entry.id) == ["old"])
    }

    @Test func removingAFeedRemovesItsEntries() throws {
        let store = store()
        try store.subscribe(feedURL: feedURL, feed: feed("a"))
        store.remove(store.subscriptions[0])
        #expect(store.subscriptions.isEmpty)
        #expect(store.entries.isEmpty)
    }

    @Test func addFindsTheFeedAndRefreshKeepsReadState() async throws {
        let store = store(StubServer(pages: ["https://blog.dev/feed/": rss]))
        try await store.add("blog.dev/feed/")
        store.markRead(store.entries[0])
        await store.refreshAll()
        #expect(store.refreshError == nil)
        #expect(store.entries.count == 2)
        #expect(store.unreadCount() == 1)
    }

    @Test func failedRefreshKeepsTheOldEntries() async throws {
        let store = store()
        try store.subscribe(feedURL: feedURL, feed: feed("a"))
        await store.refreshIfNeeded()
        #expect(store.refreshError == "Couldn't refresh: Blog")
        #expect(store.entries.count == 1)
        #expect(!store.isRefreshing)
    }

    @Test func ownBlogIsSubscribedEvenWhenItsFeedIsDown() async {
        let store = store()
        await store.ensureSubscribed(to: feedURL, title: "Mine")
        await store.ensureSubscribed(to: feedURL, title: "Mine")
        #expect(store.subscriptions.map(\.title) == ["Mine"])
    }

    @Test func labelsAggregatedEntriesWithTheirOwnSite() throws {
        let store = store()
        let site = URL(string: "https://blog.dev/")
        let entries = ["https://blog.dev/a/", "https://other.dev/b/"].map { FeedEntry(id: $0, title: "", link: URL(string: $0)) }
        try store.subscribe(feedURL: feedURL, feed: ParsedFeed(title: "Blog", siteURL: site, entries: entries))
        #expect(store.entries.map(store.sourceLabel) == ["Blog", "other.dev"])
    }

    /// It used to start empty and then save over the old file, losing every subscription.
    @Test func keepsADamagedFileInsteadOfReplacingIt() throws {
        let data = folder.url.appendingPathComponent("BearBlogMac")
        try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
        try Data("{ damaged".utf8).write(to: data.appendingPathComponent("reader.json"))

        let store = store()
        #expect(store.loadError != nil)
        try store.subscribe(feedURL: feedURL, feed: feed("1"))

        let copies = folder.files(in: "BearBlogMac").filter { $0.hasPrefix("reader-damaged") }
        #expect(copies.count == 1)
        #expect(try String(contentsOf: data.appendingPathComponent(copies[0]), encoding: .utf8) == "{ damaged")
        #expect(self.store().subscriptions.count == 1)
        #expect(self.store().loadError == nil)
    }

    @Test func dropsUnsafeLinksSavedByOlderVersions() throws {
        var unsafe = feed("1")
        unsafe.entries[0].link = URL(string: "smb://evil.example/share")
        try store().subscribe(feedURL: feedURL, feed: unsafe)
        #expect(store().entries.first?.entry.link == nil)
    }

    @Test(arguments: [
        ("https://blog.dev/article/", "https://blog.dev/article/"),
        ("http://blog.dev/article/", "http://blog.dev/article/"),
        ("file:///etc/passwd", nil),
        ("smb://evil.example/share", nil),
        (nil, nil)
    ])
    func sharesOnlyWebArticleLinks(raw: String?, expected: String?) {
        let entry = FeedEntry(id: "1", title: "Article", link: raw.flatMap(URL.init(string:)))
        #expect(entry.shareURL?.absoluteString == expected)
    }

    /// The articles used to stay in All Feeds with no way to remove them.
    @Test func unsubscribingDuringARefreshLeavesNothingBehind() async throws {
        let server = StubServer { _, _ in .init(body: rss, delay: 0.2) }
        let store = store(server)
        try store.subscribe(feedURL: feedURL, feed: feed("a"))
        store.markAllRead()
        let refresh = Task { await store.refreshAll() }
        while server.requests.isEmpty { await Task.yield() }
        store.remove(store.subscriptions[0])
        await refresh.value
        #expect(store.entries.isEmpty)
        #expect(store.readIDs.isEmpty)
    }

    @Test func anEmptyFeedKeepsTheOldEntries() async throws {
        let store = store(StubServer("<rss><channel><title>Blog</title></channel></rss>"))
        try store.subscribe(feedURL: feedURL, feed: feed("a"))
        await store.reload(store.subscriptions[0])
        #expect(store.entries.count == 1)
    }

    /// It used to come back at every launch.
    @Test func ownBlogStaysUnsubscribed() async throws {
        let server = StubServer(rss)
        let first = store(server)
        await first.ensureSubscribed(to: feedURL, title: "Mine")
        #expect(first.subscriptions.map(\.title) == ["My blog"])
        first.remove(first.subscriptions[0])

        let relaunched = store(server)
        await relaunched.ensureSubscribed(to: feedURL, title: "Mine")
        #expect(relaunched.subscriptions.isEmpty)
    }
}
