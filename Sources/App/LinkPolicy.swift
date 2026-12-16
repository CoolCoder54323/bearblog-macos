import AppKit
import WebKit

extension URL {
    /// Feeds can contain any kind of link. `file:` or `smb:` could start an app or contact a file server.
    var isWebPage: Bool { ["http", "https"].contains(scheme?.lowercased()) }
}

/// What a web view may load, and which links may leave the app.
enum LinkPolicy {
    enum Decision { case allow, cancel, openExternally }

    static func canOpenExternally(_ url: URL) -> Bool { url.isWebPage || url.scheme?.lowercased() == "mailto" }

    /// Opens a link from a feed or an article in its default app, if it's a kind we trust.
    @MainActor
    static func open(_ url: URL, inBackground: Bool = false) {
        guard canOpenExternally(url) else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = !inBackground
        NSWorkspace.shared.open(url, configuration: configuration)
    }

    /// - Parameters:
    ///   - isLivePage: a page loaded from the web, not HTML the app put together.
    ///   - isOwnLoad: the app itself asked for a load that hasn't started showing yet.
    static func decide(
        _ type: WKNavigationType, to url: URL?, inMainFrame: Bool, baseURL: URL?, isLivePage: Bool, isOwnLoad: Bool
    ) -> Decision {
        switch type {
        case .formSubmitted, .formResubmitted:
            return .cancel
        case .linkActivated:
            guard let url else { return .cancel }
            if url.scheme == "about" || isAnchor(url, in: baseURL) { return .allow }
            return canOpenExternally(url) ? .openExternally : .cancel
        default:
            guard inMainFrame else { return .allow }
            // An article could otherwise replace itself with another site, such as a fake sign-in page.
            return isOwnLoad || (isLivePage && url?.isWebPage == true) ? .allow : .cancel
        }
    }

    private static func isAnchor(_ url: URL, in page: URL?) -> Bool {
        guard url.fragment != nil, let page else { return false }
        return withoutFragment(url) == withoutFragment(page)
    }

    private static func withoutFragment(_ url: URL) -> String {
        url.absoluteString.components(separatedBy: "#").first ?? ""
    }
}
