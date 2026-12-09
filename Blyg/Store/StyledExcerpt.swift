import SwiftUI

/// Marks the runs of a feed row's text that are links, so the row can color them with its theme's pencil.
nonisolated enum FeedLinkAttribute: AttributedStringKey {
    typealias Value = Bool
    static let name = "blyg.feedLink"
}

nonisolated extension HTMLText {
    /// The row's text with each link underlined and marked. The color isn't set here: it comes from the theme,
    /// which this runs too early to know (it's built off the main actor, once per rebuild).
    static func styled(_ text: String, links: [Link]) -> AttributedString? {
        guard !links.isEmpty else { return nil }
        var result = AttributedString(text)
        for link in links {
            let start = result.characters.index(result.startIndex, offsetBy: link.range.lowerBound)
            let end = result.characters.index(start, offsetBy: link.range.count)
            result[start..<end].underlineStyle = .single
            result[start..<end][FeedLinkAttribute.self] = true
        }
        return result
    }
}

extension AttributedString {
    /// The marked links in `color`.
    func coloringLinks(_ color: Color) -> AttributedString {
        var result = self
        for run in runs where run[FeedLinkAttribute.self] == true {
            result[run.range].foregroundColor = color
        }
        return result
    }
}
