import Foundation
import JavaScriptCore

/// Renders Markdown to HTML with a bundled markdown-it build (see Resources/markdown.js).
/// It runs in JavaScriptCore, so no web view JavaScript is needed and user HTML can't run scripts.
///
/// Supported like Bear: bold/italic/strikethrough, ==mark==, headings (with ids for #links),
/// lists, links (including `tab:` links), typographic replacements, sub/superscript, footnotes,
/// quotes, images, tables, code blocks and raw HTML.
@MainActor
final class MarkdownRenderer {
    static let shared = MarkdownRenderer()

    private let context: JSContext?

    private init() {
        let context = JSContext()
        if let url = Bundle.main.url(forResource: "markdown", withExtension: "js"),
            let script = try? String(contentsOf: url, encoding: .utf8)
        {
            context?.evaluateScript(script)
        }
        self.context = context
    }

    func render(_ markdown: String, hardBreaks: Bool) -> String {
        guard let render = context?.objectForKeyedSubscript("BearMD")?.objectForKeyedSubscript("render"),
            !render.isUndefined,
            let result = render.call(withArguments: [markdown, ["breaks": hardBreaks]]),
            result.isString,
            let html = result.toString()
        else {
            return "<p class=\"placeholder\">Preview unavailable (markdown.js missing from the app bundle).</p>"
        }
        return html
    }
}
