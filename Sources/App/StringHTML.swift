import Foundation

extension String {
    var htmlEscaped: String {
        self.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    /// Plain text for list snippets: tags removed, common entities decoded, whitespace collapsed.
    var strippingHTML: String {
        var text = replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        let entities = [
            ("&nbsp;", " "), ("&lt;", "<"), ("&gt;", ">"),
            ("&quot;", "\""), ("&#39;", "'"), ("&#8217;", "’"), ("&hellip;", "…"),
            ("&amp;", "&") // last, so "&amp;lt;" stays "&lt;"
        ]
        for (entity, value) in entities {
            text = text.replacingOccurrences(of: entity, with: value)
        }
        return
            text
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
