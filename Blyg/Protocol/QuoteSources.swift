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
        scan(html, ownOrigin: ownOrigin) { describe($0.origin, $0.id) }
    }

    /// Every baked quote in the HTML, in order, nested ones marked as such.
    static func baked(in html: String, ownOrigin: URL) -> [Baked] {
        var found: [Baked] = []
        _ = scan(html, ownOrigin: ownOrigin) { found.append($0); return Source(title: "") }
        return found
    }

    private static func scan(_ html: String, ownOrigin: URL, describe: (Baked) -> Source) -> String {
        guard html.range(of: "blyg-transclusion") != nil,
              let regex = try? NSRegularExpression(pattern: "<blockquote\\b[^>]*>|</blockquote\\s*>", options: [.caseInsensitive])
        else { return html }
        struct Layer { var quote: Bool; var id: String?; var origin: URL; var partial: Bool; var version: Int?; var nested: Bool }
        let text = html as NSString
        var out = ""
        var copied = 0
        var stack: [Layer] = []
        for match in regex.matches(in: html, range: NSRange(location: 0, length: text.length)) {
            let tag = text.substring(with: match.range)
            if tag.hasPrefix("</") {
                guard let layer = stack.popLast() else { continue }
                guard layer.quote, let id = layer.id, !id.isEmpty else { continue }
                let end = match.range.location + match.range.length
                out += text.substring(with: NSRange(location: copied, length: end - copied))
                copied = end
                out += line(for: describe(Baked(origin: layer.origin, id: id, version: layer.version, partial: layer.partial, nested: layer.nested)),
                            partial: layer.partial)
            } else {
                let attributes = Substring(tag.dropFirst("<blockquote".count))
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
        out += text.substring(from: copied)
        return out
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
