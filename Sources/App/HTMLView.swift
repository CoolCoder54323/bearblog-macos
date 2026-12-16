import AppKit
import SwiftUI
import WebKit

/// Wraps rendered HTML in a minimal Bear-like page.
enum PreviewDocument {
    static func wrap(title: String, meta: String = "", body: String, fontSize: Double = 16, extraCSS: String = "") -> String {
        let heading = title.isEmpty ? "" : "<h1>\(title.htmlEscaped)</h1>"
        let metaLine = meta.isEmpty ? "" : "<p class=\"meta\">\(meta.htmlEscaped)</p>"
        return """
            <!doctype html>
            <html><head>
            <meta charset="utf-8">
            <meta name="viewport" content="width=device-width, initial-scale=1">
            <style>\(css)</style>
            <style>body { font-size: \(Int(fontSize))px; } \(extraCSS)</style>
            </head><body><main>\(heading)\(metaLine)\(body)</main></body></html>
            """
    }

    private static let css = #"""
        :root { color-scheme: light dark; --fg:#222; --muted:#666; --link:#0b5fff; --code:rgba(127,127,127,.15); --line:rgba(127,127,127,.35); }
        @media (prefers-color-scheme: dark) { :root { --fg:#e6e6e6; --muted:#999; --link:#7aa7ff; } }
        body { font: 16px/1.65 -apple-system, ui-sans-serif, system-ui, sans-serif; color: var(--fg); margin: 0; padding: 20px 28px 40px; overflow-wrap: anywhere; }
        main { max-width: 720px; margin: 0 auto; }
        h1, h2, h3, h4 { line-height: 1.25; }
        a { color: var(--link); }
        img, video { max-width: 100%; height: auto; }
        pre { background: var(--code); padding: 10px; border-radius: 8px; overflow-x: auto; }
        code { background: var(--code); padding: .1em .3em; border-radius: 4px; font-family: ui-monospace, Menlo, monospace; font-size: .9em; }
        pre code { background: none; padding: 0; }
        blockquote { margin: 1em 0; padding: .1em 1em; border-left: 3px solid var(--line); color: var(--muted); }
        table { border-collapse: collapse; display: block; overflow-x: auto; }
        th, td { border: 1px solid var(--line); padding: 6px 10px; text-align: left; }
        mark { background: #ffe066; color: #222; padding: 0 .15em; }
        hr { border: 0; border-top: 1px solid var(--line); }
        .meta { color: var(--muted); font-size: .9em; margin-top: -.5em; }
        .footnotes { font-size: .9em; color: var(--muted); }
        """#
}

/// Read-only web view for the Markdown preview and feed articles. It shows either an HTML string
/// or a live page (a post on its own blog, with the blog's theme).
/// JavaScript is off, so pages can't run scripts. Clicked links open in the default browser.
struct HTMLView: NSViewRepresentable {
    fileprivate enum Source: Equatable { case html(String, URL?), page(URL) }
    private let source: Source

    init(html: String, baseURL: URL? = nil) { source = .html(html, baseURL) }
    init(url: URL) { source = .page(url) }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.customUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) BearBlogMac/1.0"
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        guard context.coordinator.source != source else { return }
        context.coordinator.source = source
        switch source {
        case .html(let html, let baseURL):
            context.coordinator.baseURL = baseURL
            webView.loadHTMLString(html, baseURL: baseURL)
        case .page(let url):
            context.coordinator.baseURL = url
            webView.load(URLRequest(url: url))
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        fileprivate var source: Source?
        var baseURL: URL?

        private func withoutFragment(_ url: URL) -> String {
            url.absoluteString.components(separatedBy: "#").first ?? ""
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
        ) {
            guard navigationAction.navigationType == .linkActivated, let url = navigationAction.request.url else {
                decisionHandler(.allow)
                return
            }
            let isAnchorInPage =
                url.scheme == "about"
                || (url.fragment != nil && baseURL.map { withoutFragment($0) == withoutFragment(url) } == true)
            if isAnchorInPage {
                decisionHandler(.allow)
            } else {
                let configuration = NSWorkspace.OpenConfiguration()
                configuration.activates = !UserDefaults.standard.bool(forKey: Prefs.linksInBackground)
                NSWorkspace.shared.open(url, configuration: configuration)
                decisionHandler(.cancel)
            }
        }
    }
}
