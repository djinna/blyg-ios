import Foundation

/// Says whose words a baked quote is. A thread's `content_html` carries other people's posts as
/// `blockquote.blyg-transclusion` with `data-blyg-id` and, for another blyg, `data-blyg-origin` (§10.1–§10.3).
/// Readers display that baked HTML and never re-fetch it (§10.3); this only adds a line under each quote naming
/// its source and linking to it, as Studio's own item page does.
nonisolated enum QuoteSources {
    struct Source: Sendable, Equatable {
        var title: String
        var page: URL?
    }

    /// One baked quote as the thread's HTML carries it (§10.2): what it says it quotes, as the bake wrote it.
    struct Baked: Sendable, Equatable {
        var origin: URL
        var id: String
        /// `data-blyg-version`: the version the quoter baked. Nil when the bake has none.
        var version: Int?
        /// `blyg-partial`: one passage of the post, not the post.
        var partial: Bool
        /// Inside another baked quote, so quoted by that quote and not by the thread itself.
        var nested: Bool
    }

    /// `describe` names a quoted item, given its origin (already scoped: the document's own when absent, §10.3) and id.
    static func annotate(_ html: String, ownOrigin: URL, describe: (URL, String) -> Source) -> String {
        scan(html, ownOrigin: ownOrigin, render: true) { describe($0.origin, $0.id) }
    }

    /// Every baked quote in the HTML the page shows as a quote, in order, nested ones marked as such. Reads only what
    /// the quotes say about themselves, so no attribution line is built.
    static func baked(in html: String, ownOrigin: URL) -> [Baked] {
        var found: [Baked] = []
        _ = scan(html, ownOrigin: ownOrigin, render: false) { found.append($0); return Source(title: "") }
        return found
    }

    /// The one reading of a thread's baked quotes, for `annotate` (which renders each one's source line) and `baked`
    /// (which only collects them). Blockquotes inside a comment, script or literal-text element aren't there.
    private static func scan(_ html: String, ownOrigin: URL, render: Bool, visit: (Baked) -> Source) -> String {
        guard html.range(of: "blyg-transclusion") != nil else { return html }
        struct Layer { var quote: Bool; var id: String?; var origin: URL; var partial: Bool; var version: Int?; var nested: Bool }
        var out = ""
        var copied = html.startIndex
        var stack: [Layer] = []
        for tag in HTMLText.blockquoteTags(in: html) {
            if tag.closing {
                guard let layer = stack.popLast() else { continue }
                guard layer.quote, let id = layer.id, !id.isEmpty else { continue }
                let source = visit(Baked(origin: layer.origin, id: id, version: layer.version, partial: layer.partial, nested: layer.nested))
                if render {
                    out += html[copied..<tag.range.upperBound]
                    copied = tag.range.upperBound
                    out += line(for: source, partial: layer.partial)
                }
            } else {
                let attributes = tag.attributes
                let classes = HTMLText.attribute("class", in: attributes)?.split(separator: " ") ?? []
                let enclosing = stack.last(where: \.quote)?.origin ?? ownOrigin
                let origin = HTMLText.attribute("data-blyg-origin", in: attributes)
                    .flatMap { BlygURL.resolve(HTMLText.decodeEntities($0), against: ownOrigin) } ?? enclosing
                stack.append(Layer(quote: classes.contains("blyg-transclusion"),
                                   id: HTMLText.attribute("data-blyg-id", in: attributes).map(HTMLText.decodeEntities),
                                   origin: origin, partial: classes.contains("blyg-partial"),
                                   version: HTMLText.attribute("data-blyg-version", in: attributes).flatMap { Int(HTMLText.decodeEntities($0)) },
                                   nested: stack.contains(where: \.quote)))
            }
        }
        guard render else { return html }
        return out + html[copied...]
    }

    /// Every post quoted, nested quotes included, once each, in order: the posts `annotate` names.
    static func quoted(in html: String, ownOrigin: URL) -> [LinkedPosts.Candidate] {
        var found: [LinkedPosts.Candidate] = []
        _ = annotate(html, ownOrigin: ownOrigin) { origin, id in
            let quote = LinkedPosts.Candidate(origin: origin, id: id, href: nil)
            if !found.contains(quote) { found.append(quote) }
            return Source(title: "")
        }
        return found
    }

    private static func line(for source: Source, partial: Bool) -> String {
        let title = HTMLText.escape(source.title)
        let named = source.page.map { "<a href=\"\(HTMLText.escape($0.absoluteString))\">\(title)</a>" } ?? title
        return "<p class=\"quote-source\">\(partial ? "Part of a post from" : "From") \(named)</p>"
    }
}
