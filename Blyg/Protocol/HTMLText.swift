import Foundation

/// Plain text and first image from an item's `content_html`, for timeline rows.
/// A small scanner rather than an HTML parser: rows only need readable text.
nonisolated enum HTMLText {
    private static let blockTags: Set<String> = [
        "p", "br", "div", "li", "ul", "ol", "blockquote", "pre", "h1", "h2", "h3", "h4", "h5", "h6",
        "hr", "tr", "table", "figure", "figcaption", "section", "article", "math",
    ]
    private static let skippedTags: Set<String> = ["script", "style", "template", "annotation"]

    static func plainText(from html: String) -> String {
        normalize(decodeEntities(scan(html, trackLinks: false, rawLimit: nil).raw))
    }

    /// One `<a href>` in the text of a row.
    nonisolated struct Link: Sendable, Hashable {
        /// Character offsets into the row's text, `plainText` of the same HTML cut to some length; always inside it.
        var range: Range<Int>
        /// The href as written, entities decoded, possibly empty; it isn't resolved against the post's blyg.
        var href: String
    }

    /// An anchor's text is the unicode scalars `from..<to` of a `scan`'s raw text.
    private struct Anchor {
        var from: Int
        var to: Int
        var href: String
    }

    /// The tag loop `plainText` always ran: the text of `html` before entities and whitespace are dealt with. Where a
    /// tag ends for the text is unchanged (its first `>`), so the words are the same either way. With `trackLinks`,
    /// it also records where each `<a href>` starts, at the real end of its opening tag, and ends. Anchors inside
    /// comments aren't real, so they're left out. `rawLimit` stops the scan once that many scalars are read.
    private static func scan(_ html: String, trackLinks: Bool, rawLimit: Int?) -> (raw: String, anchors: [Anchor]) {
        var out = ""
        var scalars = 0
        var anchors: [Anchor] = []
        var open: (from: Int, href: String)?
        var openAt: (index: String.Index, href: String)? // an opening tag whose real end the text hasn't reached yet
        var commentEnd: String.Index?
        func append(_ char: Character) {
            out.append(char)
            scalars += char.unicodeScalars.count
        }
        func closeAnchor() {
            openAt = nil
            if let anchor = open { anchors.append(Anchor(from: anchor.from, to: scalars, href: anchor.href)) }
            open = nil
        }
        var index = html.startIndex
        while index < html.endIndex {
            if let rawLimit, scalars > rawLimit { break }
            if let pending = openAt, index >= pending.index {
                open = (scalars, pending.href)
                openAt = nil
            }
            if let end = commentEnd, index >= end { commentEnd = nil }
            let char = html[index]
            guard char == "<", let close = html[index...].firstIndex(of: ">") else {
                append(char)
                index = html.index(after: index)
                continue
            }
            let tag = html[html.index(after: index)..<close]
            let name = tagName(tag)
            let tagStart = index
            index = html.index(after: close)
            if skippedTags.contains(name), !tag.hasPrefix("/") {
                // Skip to the matching close tag.
                if let end = html.range(of: "</\(name)", options: .caseInsensitive, range: index..<html.endIndex),
                   let gt = html[end.upperBound...].firstIndex(of: ">") {
                    index = html.index(after: gt)
                }
                continue
            }
            if trackLinks {
                if tag.hasPrefix("!--"), commentEnd == nil {
                    let from = html.index(tagStart, offsetBy: 4, limitedBy: html.endIndex) ?? html.endIndex
                    commentEnd = html.range(of: "-->", range: from..<html.endIndex)?.upperBound ?? html.endIndex
                } else if commentEnd == nil, let anchor = anchorTag(in: html, tagStart: tagStart, textEnd: close) {
                    closeAnchor()
                    if let href = anchor.href { openAt = (html.index(after: anchor.end), href) }
                }
            }
            if blockTags.contains(name) { append("\n") }
        }
        closeAnchor()
        return (out, anchors)
    }

    /// What `plainText` makes of decoded text: one line per block, whitespace collapsed within a line, empty lines gone.
    private static func normalize(_ decoded: String) -> String {
        let lines = decoded.split(separator: "\n", omittingEmptySubsequences: true).map { line in
            line.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\r" || $0 == "\u{00A0}" }).joined(separator: " ")
        }
        return lines.filter { !$0.isEmpty }.joined(separator: "\n")
    }

    /// Where each `<a href>` of `html` sits in `text`, which is `plainText(from: html)` cut to some length. The
    /// text is never touched, so what a row says and what a reply quotes stay what `plainText` gives. The work is
    /// bounded by the excerpt: the HTML is read until well past it, and an anchor's edges are placed by running
    /// `plainText`'s own decoding and normalizing over the raw text before each. A link the cut runs through is
    /// shortened and one past the cut is left out. An edge that can't be placed (inside an entity or a composed
    /// character) costs only its own link.
    static func links(in html: String, text: String) -> [Link] {
        guard html.range(of: "<a", options: .caseInsensitive) != nil else { return [] }
        let limit = text.count
        let scanned = scan(html, trackLinks: true, rawLimit: 16 * limit + 4096)
        let raw = scanned.raw.unicodeScalars
        let shown = Array(text)

        func place(_ offset: Int) -> Int? {
            guard let end = raw.index(raw.startIndex, offsetBy: offset, limitedBy: raw.endIndex) else { return nil }
            let before = normalize(decodeEntities(String(raw[..<end])))
            if text.hasPrefix(before) { return before.count }
            return before.hasPrefix(text) ? limit : nil
        }
        var links: [Link] = []
        for anchor in scanned.anchors {
            guard var start = place(anchor.from) else { continue }
            if start >= limit { break }
            guard let end = place(anchor.to) else { continue }
            while start < end, shown[start].isWhitespace { start += 1 }
            if start < end { links.append(Link(range: start..<end, href: anchor.href)) }
        }
        return links
    }

    /// For the tag starting at `tagStart` (whose text-wise end is `textEnd`): nil unless it opens or closes an `<a>`;
    /// else the href of an opening one (nil for a closing one or one without) and where the tag really ends. `<a-b>`
    /// and `</abbr>` are other elements. Attributes are read to the first `>` outside quotes, though the text goes
    /// on from the first `>`.
    private static func anchorTag(in html: String, tagStart: String.Index, textEnd: String.Index) -> (href: String?, end: String.Index)? {
        let inner = html[html.index(after: tagStart)..<textEnd]
        let closing = inner.first == "/"
        let body = closing ? inner.drop(while: { $0 == "/" || $0 == " " }) : inner
        guard let first = body.first, first == "a" || first == "A",
              body.dropFirst().first.map({ $0.isWhitespace || $0 == "/" }) ?? true else { return nil }
        if closing { return (nil, textEnd) }
        var end = textEnd
        var quote: Character?
        var scanned = 0
        var i = html.index(after: tagStart)
        while i < html.endIndex, scanned < 4096 {
            let c = html[i]
            if let q = quote { if c == q { quote = nil } } else if c == "\"" || c == "'" { quote = c } else if c == ">" { end = i; break }
            i = html.index(after: i)
            scanned += 1
        }
        return (anchorHref(html[html.index(after: tagStart)..<end]), end)
    }

    /// The href of an `<a ...>` tag's contents (what's between the angle brackets), or nil when it has none:
    /// `title="x href=y"` holds no attribute. An empty href is still one.
    private static func anchorHref(_ tag: Substring) -> String? {
        var rest = tag.dropFirst()
        while true {
            rest = rest.drop(while: { $0.isWhitespace || $0 == "/" })
            let name = rest.prefix(while: { !$0.isWhitespace && $0 != "=" && $0 != "/" })
            guard !name.isEmpty else { return nil }
            rest = rest.dropFirst(name.count).drop(while: \.isWhitespace)
            guard rest.first == "=" else { continue }
            rest = rest.dropFirst().drop(while: \.isWhitespace)
            var value: Substring
            if let quote = rest.first, quote == "\"" || quote == "'" {
                rest = rest.dropFirst()
                value = rest.prefix(while: { $0 != quote })
                rest = rest.dropFirst(value.count + 1)
            } else {
                value = rest.prefix(while: { !$0.isWhitespace })
                rest = rest.dropFirst(value.count)
            }
            if name.lowercased() == "href" { return decodeEntities(String(value)).trimmingCharacters(in: .whitespacesAndNewlines) }
        }
    }

    /// Spec 0.4 §2's "text content", what a quoted passage is checked against (§10.2): script, style and comments
    /// removed with their contents; a line break at each block tag listed there and at every br and hr; other
    /// tags stripped; entities decoded; whitespace collapsed and trimmed within each line; empty lines dropped.
    /// A passage chosen from this text is one Studio can find, unless its copy of the post is older.
    static func textContent(from html: String) -> String {
        var runs: [String] = []
        var run = ""
        func boundary() {
            let collapsed = decodeEntities(run).split(whereSeparator: \.isWhitespace).joined(separator: " ")
            if !collapsed.isEmpty { runs.append(collapsed) }
            run = ""
        }
        var index = html.startIndex
        while index < html.endIndex {
            if html[index...].hasPrefix("<!--") {
                let end = html.range(of: "-->", range: html.index(index, offsetBy: 4)..<html.endIndex)
                index = end?.upperBound ?? html.endIndex
                continue
            }
            guard html[index] == "<", let close = html[index...].firstIndex(of: ">") else {
                run.append(html[index])
                index = html.index(after: index)
                continue
            }
            let tag = html[html.index(after: index)..<close]
            let name = tagName(tag)
            index = html.index(after: close)
            if ["script", "style"].contains(name), !tag.hasPrefix("/") {
                if let end = html.range(of: "</\(name)", options: .caseInsensitive, range: index..<html.endIndex),
                   let gt = html[end.upperBound...].firstIndex(of: ">") {
                    index = html.index(after: gt)
                } else {
                    index = html.endIndex
                }
                continue
            }
            if textContentBoundaries.contains(name) { boundary() }
        }
        boundary()
        return runs.joined(separator: "\n")
    }

    private static let textContentBoundaries: Set<String> = [
        "p", "h1", "h2", "h3", "h4", "h5", "h6", "li", "ul", "ol", "dl", "dt", "dd", "blockquote", "pre", "div",
        "table", "thead", "tbody", "tfoot", "tr", "td", "th", "figure", "figcaption", "section", "article", "aside",
        "header", "footer", "details", "summary", "br", "hr",
    ]

    /// A thread's own words: its HTML without the other people's writing baked into it as
    /// `blockquote.blyg-transclusion` (§10), plus how many quotes were taken out. Nesting-aware, so a
    /// transclusion that itself contains blockquotes is removed whole. Studio does the same for every
    /// one-line summary (its `authorOwnHtml`), so a thread that opens with a quote isn't shown as the quoted words.
    static func withoutTransclusions(_ html: String) -> (html: String, quotes: Int) {
        guard html.range(of: "blyg-transclusion") != nil,
              let regex = try? NSRegularExpression(pattern: "<blockquote\\b[^>]*>|</blockquote\\s*>", options: [.caseInsensitive])
        else { return (html, 0) }
        let text = html as NSString
        var out = ""
        var kept = 0 // where the next kept run starts
        var stack: [Bool] = [] // is each open blockquote a transclusion?
        var quotes = 0
        for match in regex.matches(in: html, range: NSRange(location: 0, length: text.length)) {
            let tag = text.substring(with: match.range)
            let inside = stack.contains(true)
            if tag.hasPrefix("</") {
                guard let wasQuote = stack.popLast() else { continue }
                if wasQuote, !stack.contains(true) { kept = match.range.location + match.range.length }
            } else {
                let isQuote = HTMLText.attribute("class", in: Substring(tag.dropFirst("<blockquote".count)))?
                    .split(separator: " ").contains("blyg-transclusion") ?? false
                if isQuote, !inside {
                    out += text.substring(with: NSRange(location: kept, length: match.range.location - kept))
                    quotes += 1
                }
                stack.append(isQuote)
            }
        }
        // An unclosed transclusion swallows the rest, as a browser would put the rest inside it.
        if !stack.contains(true) { out += text.substring(from: kept) }
        return (out, quotes)
    }

    /// The first `<img src>` as an absolute URL, if any.
    static func firstImageURL(in html: String, origin: URL) -> URL? {
        guard let img = html.range(of: "<img", options: .caseInsensitive),
              let end = html[img.upperBound...].firstIndex(of: ">") else { return nil }
        let tag = html[img.upperBound..<end]
        guard let src = attribute("src", in: tag) else { return nil }
        return BlygURL.resolve(decodeEntities(src), against: origin)
    }

    static func attribute(_ name: String, in tag: Substring) -> String? {
        let pattern = "(?:^|\\s)" + name + "\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)'|([^\\s>]+))"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let text = String(tag)
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, range: range) else { return nil }
        for group in 1...3 {
            if let r = Range(match.range(at: group), in: text) { return String(text[r]) }
        }
        return nil
    }

    private static func tagName(_ tag: Substring) -> String {
        var body = tag.drop(while: { $0 == "/" || $0 == " " })
        if body.hasPrefix("!") { return "!" }
        body = body.prefix(while: { $0.isLetter || $0.isNumber })
        return body.lowercased()
    }

    static func decodeEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        let named: [String: String] = [
            "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{00A0}",
            "mdash": "—", "ndash": "–", "hellip": "…", "rsquo": "’", "lsquo": "‘", "rdquo": "”", "ldquo": "“",
        ]
        var out = ""
        var rest = Substring(text)
        while let amp = rest.firstIndex(of: "&") {
            out += rest[..<amp]
            let after = rest[rest.index(after: amp)...]
            if let semi = after.prefix(12).firstIndex(of: ";") {
                let entity = after[..<semi]
                var replacement: String?
                if entity.hasPrefix("#x") || entity.hasPrefix("#X"), let code = UInt32(entity.dropFirst(2), radix: 16) {
                    replacement = Unicode.Scalar(code).map(String.init)
                } else if entity.hasPrefix("#"), let code = UInt32(entity.dropFirst()) {
                    replacement = Unicode.Scalar(code).map(String.init)
                } else {
                    replacement = named[String(entity)]
                }
                if let replacement {
                    out += replacement
                    rest = after[after.index(after: semi)...]
                    continue
                }
            }
            out += "&"
            rest = after
        }
        out += rest
        return out
    }

    /// Escapes text for safe insertion into the post page's HTML.
    static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}
