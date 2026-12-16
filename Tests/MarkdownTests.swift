import Foundation
import Testing

@MainActor
@Suite("Markdown")
struct MarkdownTests {
    private func render(_ markdown: String, hardBreaks: Bool = false) -> String {
        MarkdownRenderer.shared.render(markdown, hardBreaks: hardBreaks).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @Test(arguments: [
        ("**b** *i* ~~s~~", "<p><strong>b</strong> <em>i</em> <s>s</s></p>"),
        ("==m== H~2~O x^2^", "<p><mark>m</mark> H<sub>2</sub>O x<sup>2</sup></p>"),
        ("# Hello World", "<h1 id=\"hello-world\">Hello World</h1>"),
        ("[x](tab:https://a.dev)", "<p><a href=\"https://a.dev\" target=\"_blank\">x</a></p>"),
        ("<div class=\"c\">raw</div>", "<div class=\"c\">raw</div>")
    ])
    func rendersLikeBear(markdown: String, html: String) {
        #expect(render(markdown) == html)
    }

    @Test func repeatedHeadingsGetUniqueIDs() {
        let html = render("## Dup\n\n## Dup")
        #expect(html.contains("id=\"dup\""))
        #expect(html.contains("id=\"dup-2\""))
    }

    @Test func lineBreaksFollowTheSetting() {
        #expect(render("a\nb") == "<p>a\nb</p>")
        #expect(render("a\nb", hardBreaks: true) == "<p>a<br>\nb</p>")
    }

    @Test func rendersFootnotes() {
        #expect(render("Hi[^1]\n\n[^1]: Note").contains("class=\"footnotes\""))
    }
}

@Suite("String+HTML")
struct StringHTMLTests {
    @Test func escapes() {
        #expect("<a> & b".htmlEscaped == "&lt;a&gt; &amp; b")
    }

    @Test(arguments: [
        ("<p>One</p>\n<p>Two&nbsp;&amp; three</p>", "One Two & three"), ("It&#8217;s&hellip;", "It’s…"), ("", "")
    ])
    func stripsTags(html: String, text: String) {
        #expect(html.strippingHTML == text)
    }
}
