import SwiftUI

/// Marks the runs of a feed row's text that are links, so the row can color them with its theme's pencil.
nonisolated enum FeedLinkAttribute: AttributedStringKey {
    typealias Value = Bool
    static let name = "blyg.feedLink"
}

nonisolated extension HTMLText {
    /// The row's text with each link underlined and marked. The color isn't set here: it comes from the theme,
    /// which isn't known while the rows are built with `Library.timeline`.
    static func styled(_ text: String, links: [Link]) -> AttributedString? {
        guard !links.isEmpty else { return nil }
        var result = AttributedString(text)
        let count = result.characters.count
        for link in links {
            // Offsets were measured on this text, but a bad one must cost a link, never a crash.
            guard link.range.lowerBound >= 0, link.range.lowerBound < link.range.upperBound, link.range.upperBound <= count else { continue }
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
