import SwiftUI

/// Marks the runs of a feed row's text that are links, so the row can color them with its theme's pencil.
nonisolated enum FeedLinkAttribute: AttributedStringKey {
    typealias Value = Bool
    static let name = "blyg.feedLink"
}

/// Marks the runs of a feed row's text that are a quoted passage, numbered so two quotes in a row keep their own bars.
nonisolated enum FeedQuoteAttribute: AttributedStringKey {
    typealias Value = Int
    static let name = "blyg.feedQuote"
}

nonisolated extension HTMLText {
    /// The row's text as its HTML styles it; nil when nothing in it is styled.
    static func styled(_ text: String, from html: String) -> AttributedString? {
        let spans = spans(in: html, text: text)
        return styled(text, links: spans.links, styles: spans.styles)
    }

    /// The row's text with each link underlined and marked, its inline styles set and its quotes marked. The link
    /// color isn't set here: it comes from the theme, which isn't known while the rows are built with `Library.timeline`.
    static func styled(_ text: String, links: [Link], styles: [StyleSpan] = []) -> AttributedString? {
        guard !links.isEmpty || !styles.isEmpty else { return nil }
        var result = AttributedString(text)
        let count = result.characters.count
        // Offsets were measured on this text, but a bad one must cost a style, never a crash.
        func stretch(_ range: Range<Int>) -> Range<AttributedString.Index>? {
            guard range.lowerBound >= 0, range.lowerBound < range.upperBound, range.upperBound <= count else { return nil }
            let start = result.characters.index(result.startIndex, offsetBy: range.lowerBound)
            return start..<result.characters.index(start, offsetBy: range.count)
        }
        for link in links {
            guard let range = stretch(link.range) else { continue }
            result[range].underlineStyle = .single
            result[range][FeedLinkAttribute.self] = true
        }
        for (number, span) in styles.enumerated() {
            guard let range = stretch(span.range) else { continue }
            let intent: InlinePresentationIntent
            switch span.style {
            case .italic: intent = .emphasized
            case .bold: intent = .stronglyEmphasized
            case .strikethrough: intent = .strikethrough
            case .code: intent = .code
            case .quote:
                result[range][FeedQuoteAttribute.self] = number
                continue
            }
            // Run by run: styles overlap, and each run keeps what it already has.
            for run in result[range].runs {
                result[run.range].inlinePresentationIntent = (run.inlinePresentationIntent ?? []).union(intent)
            }
        }
        return result
    }
}

/// A stretch of a row's text that is either the author's running words or one quoted passage.
nonisolated struct FeedBlock {
    var text: AttributedString
    var isQuote: Bool
}

extension AttributedString {
    /// The text split at its marked quotes, without the line breaks that separated the blocks.
    nonisolated var feedBlocks: [FeedBlock] {
        runs[FeedQuoteAttribute.self].compactMap { quote, range in
            var text = AttributedString(self[range])
            while text.characters.first?.isNewline == true { text.characters.removeFirst() }
            while text.characters.last?.isNewline == true { text.characters.removeLast() }
            return text.characters.isEmpty ? nil : FeedBlock(text: text, isQuote: quote != nil)
        }
    }

    /// The marked links in `color`.
    func coloringLinks(_ color: Color) -> AttributedString {
        var result = self
        for run in runs where run[FeedLinkAttribute.self] == true {
            result[run.range].foregroundColor = color
        }
        return result
    }
}
