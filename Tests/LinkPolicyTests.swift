import Foundation
import Testing
import WebKit

@Suite("Links and web views")
struct LinkPolicyTests {
    private let article = URL(string: "https://blog.example/post/")

    private func decide(
        _ type: WKNavigationType, _ url: String, mainFrame: Bool = true, livePage: Bool = false, ownLoad: Bool = false
    ) -> LinkPolicy.Decision {
        LinkPolicy.decide(
            type, to: URL(string: url), inMainFrame: mainFrame, page: .init(baseURL: article, isLive: livePage, isOwnLoad: ownLoad))
    }

    @Test(arguments: ["https://a.example", "http://a.example", "HTTPS://a.example", "mailto:a@a.example"])
    func opensWebAndMailLinks(link: String) {
        #expect(decide(.linkActivated, link) == .openExternally)
    }

    @Test(arguments: ["file:///System/Applications/Calculator.app", "smb://evil.example/share", "javascript:alert(1)", "shortcuts://run"])
    func blocksOtherLinks(link: String) {
        #expect(decide(.linkActivated, link) == .cancel)
    }

    @Test func followsAnchorsInPlace() {
        #expect(decide(.linkActivated, "https://blog.example/post/#fn1") == .allow)
        #expect(decide(.linkActivated, "about:blank#fn1") == .allow)
        #expect(decide(.linkActivated, "https://blog.example/other/#fn1") == .openExternally)
    }

    /// `<meta http-equiv="refresh">` works without JavaScript and could show a fake sign-in page.
    @Test func articlesCannotReplaceThemselves() {
        #expect(decide(.other, "https://blog.example/post/", ownLoad: true) == .allow)
        #expect(decide(.other, "https://evil.example") == .cancel)
        #expect(decide(.other, "https://blog.example/post/") == .cancel)
        #expect(decide(.reload, "https://blog.example/post/") == .cancel)
        #expect(decide(.other, "https://video.example/embed", mainFrame: false) == .allow)
    }

    @Test func livePagesMayRedirectOnTheWeb() {
        #expect(decide(.other, "https://blog.example/moved/", livePage: true) == .allow)
        #expect(decide(.other, "file:///etc/hosts", livePage: true) == .cancel)
    }

    @Test(arguments: [true, false])
    func formsAreNeverSent(livePage: Bool) {
        #expect(decide(.formSubmitted, "https://blog.example/", livePage: livePage) == .cancel)
        #expect(decide(.formResubmitted, "https://blog.example/", mainFrame: false, livePage: livePage) == .cancel)
    }

    @Test func feedsKeepOnlyWebLinks() throws {
        let rss = """
            <rss version="2.0"><channel><title>T</title><link>smb://evil.example/share</link>
            <item><title>a</title><link>file:///System/Applications/Calculator.app</link></item>
            <item><title>b</title><link>https://a.example/b</link></item></channel></rss>
            """
        let feed = try FeedParser.parse(Data(rss.utf8), baseURL: URL(string: "https://a.example/feed"))
        #expect(feed.entries.map(\.link) == [nil, URL(string: "https://a.example/b")])
        #expect(feed.siteURL == nil)
    }
}
