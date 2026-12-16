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

    private let updatesInPlace: Bool

    /// - Parameter updatesInPlace: for previews. New HTML replaces the old without moving the scroll position.
    init(html: String, baseURL: URL? = nil, updatesInPlace: Bool = false) {
        source = .html(html, baseURL)
        self.updatesInPlace = updatesInPlace
    }

    init(url: URL) {
        source = .page(url)
        updatesInPlace = false
    }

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
        context.coordinator.show(source, in: webView, inPlace: updatesInPlace)
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        private var source: Source?
        private var baseURL: URL?
        private var isLivePage = false
        /// The load we asked for, until its page starts showing. Any other load comes from the page itself.
        private var ownLoad: WKNavigation?

        fileprivate func show(_ source: Source, in webView: WKWebView, inPlace: Bool) {
            guard let previous = self.source, previous != source else {
                if self.source == nil { load(source, in: webView) }
                return
            }
            if inPlace, ownLoad == nil, case .html(let html, let url) = source, case .html(_, url) = previous {
                self.source = source
                replaceContent(with: html, in: webView)
            } else {
                load(source, in: webView)
            }
        }

        /// The page's own scripts are off, but the app may still run some.
        private func replaceContent(with html: String, in webView: WKWebView) {
            let script = """
                const page = new DOMParser().parseFromString(html, "text/html");
                document.querySelector("main").replaceWith(page.querySelector("main"));
                """
            webView.callAsyncJavaScript(script, arguments: ["html": html], in: nil, in: .defaultClient) {
                [weak self, weak webView] result in
                guard case .failure = result, let self, let webView, let source = self.source else { return }
                self.load(source, in: webView)
            }
        }

        private func load(_ source: Source, in webView: WKWebView) {
            self.source = source
            switch source {
            case .html(let html, let baseURL):
                self.baseURL = baseURL
                isLivePage = false
                ownLoad = webView.loadHTMLString(html, baseURL: baseURL)
            case .page(let url):
                baseURL = url
                isLivePage = true
                ownLoad = webView.load(URLRequest(url: url))
            }
        }

        func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) { finished(navigation) }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            finished(navigation)
        }

        private func finished(_ navigation: WKNavigation?) {
            if navigation === ownLoad { ownLoad = nil }
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
        ) {
            let url = navigationAction.request.url
            let decision = LinkPolicy.decide(
                navigationAction.navigationType, to: url, inMainFrame: navigationAction.targetFrame?.isMainFrame ?? true,
                page: .init(baseURL: baseURL, isLive: isLivePage, isOwnLoad: ownLoad != nil)
            )
            if decision == .openExternally, let url {
                LinkPolicy.open(url, inBackground: UserDefaults.standard.bool(forKey: Prefs.linksInBackground))
            }
            decisionHandler(decision == .allow ? .allow : .cancel)
        }
    }
}
