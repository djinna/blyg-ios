import Foundation

/// Plain text and first image from an item's `content_html`, for timeline rows.
/// A small scanner rather than an HTML parser: rows only need readable text.
nonisolated enum HTMLText {
    private static let blockTags: Set<String> = [
        "p", "br", "div", "li", "ul", "ol", "blockquote", "pre", "h1", "h2", "h3", "h4", "h5", "h6",
        "hr", "tr", "table", "figure", "figcaption", "section", "article", "math",
    ]
    private static let skippedTags: Set<String> = ["script", "style", "template", "annotation"]
    /// Elements whose contents are literal text on the post page, not markup, so a link inside isn't one there.
    private static let literalTextTags: Set<String> = ["textarea", "title", "xmp", "iframe", "noembed", "noframes"]

    static func plainText(from html: String) -> String {
        var ahead = Ahead()
        return normalize(decodeEntities(scan(html, tracker: nil, ahead: &ahead)))
    }

    /// Looks ahead in one post for the scans that walk it from start to end. A search that finds nothing has read to the
    /// post's end, and what isn't ahead of one place isn't ahead of a later one, so it's never made again: a post that
    /// leaves thousands of tags open costs its length, not its length for each of them.
    private struct Ahead {
        private var noTagEnd = false // no ">" is left
        private var unclosed: Set<String> = [] // elements with no closing tag left
        private(set) var misses = 0 // searches that read to the post's end, for the tests that guard the cost

        /// The first ">" from `index` on. Ask in order: a place no earlier than the last one asked about.
        mutating func tagEnd(in html: String, from index: String.Index) -> String.Index? {
            if noTagEnd { return nil }
            let end = html[index...].firstIndex(of: ">")
            if end == nil { noTagEnd = true; misses += 1 }
            return end
        }

        /// Just past the first closing tag of a `name` element from `index` on. Asked in order too. Its ">" may be missing
        /// although tags before it have theirs, so that says nothing about `tagEnd`.
        mutating func pastClose(of name: String, in html: String, from index: String.Index) -> String.Index? {
            if unclosed.contains(name) { return nil }
            if let end = html.range(of: "</\(name)", options: .caseInsensitive, range: index..<html.endIndex),
               let gt = html[end.upperBound...].firstIndex(of: ">") {
                return html.index(after: gt)
            }
            unclosed.insert(name)
            misses += 1
            return nil
        }

        /// Where a literal-text element's contents end: after the first closing tag with exactly that name, or the post's end.
        mutating func literalTextEnd(of name: String, in html: String, from: String.Index) -> String.Index {
            var search = from
            while let close = html.range(of: "</\(name)", options: .caseInsensitive, range: search..<html.endIndex) {
                search = close.upperBound
                guard let next = html[search...].first, next.isWhitespace || next == ">" || next == "/" else { continue }
                if let gt = html[search...].firstIndex(of: ">") { return html.index(after: gt) }
                break // no later closing tag has its ">" either
            }
            misses += 1
            return html.endIndex
        }
    }

    /// How much needless reading the scans here do, for tests that guard their cost: searches that read to the end of
    /// `html` and found nothing (a few for any post, however many of its tags are left open), and the length of the
    /// list items' leads read (no more than the post's).
    static func scanWork(in html: String) -> (fruitless: Int, leads: Int) {
        var plain = Ahead(), tracked = Ahead(), content = Ahead()
        _ = scan(html, tracker: nil, ahead: &plain)
        _ = scan(html, tracker: LinkTracker(limit: .max), ahead: &tracked)
        _ = textContent(from: html, ahead: &content)
        let row = readForRow(html)
        return (plain.misses + tracked.misses + content.misses + row.fruitless, row.leads)
    }

    /// One `<a href>` in the text of a row; the row styles it and doesn't use where it points.
    nonisolated struct Link: Sendable, Hashable {
        /// Character offsets into the row's text, `plainText` of the same HTML cut to some length; always inside it.
        var range: Range<Int>
    }

    /// What a row keeps of a post's markup besides its links.
    nonisolated enum Style: Sendable, Hashable, CaseIterable {
        case italic, bold, strikethrough, code, quote
    }

    /// A styled stretch of a row's text, in character offsets like `Link`.
    nonisolated struct StyleSpan: Sendable, Hashable {
        var style: Style
        var range: Range<Int>
    }

    /// Exact element names: `<s>` is not `<section>`, and `<b>` is not `<br>`.
    private static let styleTags: [String: Style] = [
        "em": .italic, "i": .italic, "strong": .bold, "b": .bold,
        "s": .strikethrough, "del": .strikethrough, "strike": .strikethrough,
        "code": .code, "blockquote": .quote,
    ]

    /// Whether `html` may hold anything `spans(in:text:)` would find, so a plain post costs one look at its bytes
    /// instead of a second reading.
    private static func mayHaveSpans(_ html: String) -> Bool {
        var html = html
        return html.withUTF8 { bytes in
            func lower(_ i: Int) -> UInt8 { i < bytes.count ? bytes[i] | 0x20 : 0 }
            for i in bytes.indices where bytes[i] == UInt8(ascii: "<") {
                let second = lower(i + 2)
                let endsName = !(UInt8(ascii: "a")...UInt8(ascii: "z")).contains(second)
                // By the first two letters, so `<br>`, `<img>`, `<div>` and `<p>` don't count.
                switch lower(i + 1) {
                case UInt8(ascii: "a"), UInt8(ascii: "i"): if endsName { return true }
                case UInt8(ascii: "b"): if endsName || second == UInt8(ascii: "l") { return true }
                case UInt8(ascii: "s"): if endsName || second == UInt8(ascii: "t") { return true }
                case UInt8(ascii: "e"): if second == UInt8(ascii: "m") { return true }
                case UInt8(ascii: "d"): if second == UInt8(ascii: "e") { return true }
                case UInt8(ascii: "c"): if second == UInt8(ascii: "o") { return true }
                default: break
                }
            }
            return false
        }
    }

    /// The tag loop `plainText` always ran: the text of `html` before entities and whitespace are dealt with. Where a
    /// tag ends for the text is unchanged (its first `>`), so the words are the same either way. With a `tracker`,
    /// the text goes to it instead, to be decoded and normalized as it arrives, and the loop stops once the tracker
    /// has all the excerpt it needs; the tracker is told where each `<a href>` starts, at the real end of its opening
    /// tag, and ends, and where each styled element does. Tags inside comments aren't real, so they're left out.
    private static func scan(_ html: String, tracker: LinkTracker?, ahead: inout Ahead) -> String {
        var out = ""
        var openAt: String.Index? // an opening tag whose real end the text hasn't reached yet
        var open = false
        var commentEnd: String.Index? // where a comment or literal-text element ends: no anchors count before it
        var realTagEnd = html.startIndex // where the latest tag really ends, quotes respected
        var preDepth = 0 // inside `<pre>` a `<code>` is a fenced block, not inline code
        func append(_ char: Character) {
            if let tracker { tracker.feed(char) } else { out.append(char) }
        }
        func closeAnchor() {
            openAt = nil
            if open { tracker?.close() }
            open = false
        }
        var index = html.startIndex
        while index < html.endIndex {
            if tracker?.done == true { break }
            if let pending = openAt, index >= pending {
                tracker?.open()
                open = true
                openAt = nil
            }
            if let end = commentEnd, index >= end { commentEnd = nil }
            let char = html[index]
            guard char == "<", let close = ahead.tagEnd(in: html, from: index) else {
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
                if let past = ahead.pastClose(of: name, in: html, from: index) { index = past }
                continue
            }
            if tracker != nil, commentEnd == nil, tagStart >= realTagEnd {
                // Comments and anchors only count outside any earlier tag's quoted attributes, where the text
                // still sees them as markup.
                if tag.hasPrefix("!--") {
                    let from = html.index(tagStart, offsetBy: 4, limitedBy: html.endIndex) ?? html.endIndex
                    commentEnd = html.range(of: "-->", range: from..<html.endIndex)?.upperBound ?? html.endIndex
                } else {
                    let (end, closed) = quoteAwareEnd(in: html, tagStart: tagStart)
                    realTagEnd = end
                    if closed, !tag.hasPrefix("/"), literalTextTags.contains(exactTagName(tag)) {
                        commentEnd = ahead.literalTextEnd(of: exactTagName(tag), in: html, from: html.index(after: end))
                    } else if closed, let anchor = anchorTag(in: html, tagStart: tagStart, textEnd: close, end: end) {
                        closeAnchor()
                        if anchor.hasHref { openAt = html.index(after: end) }
                    } else if closed, !tag.hasSuffix("/") {
                        let element = exactTagName(tag)
                        let opens = !tag.hasPrefix("/")
                        if element == "pre" {
                            preDepth = max(preDepth + (opens ? 1 : -1), 0)
                        } else if let style = styleTags[element], style != .code || preDepth == 0 {
                            tracker?.mark(style, opens: opens)
                        }
                    }
                }
            }
            if blockTags.contains(name) { append("\n") }
        }
        closeAnchor()
        tracker?.finish()
        return out
    }

    /// What `plainText` makes of decoded text: one line per block, whitespace collapsed within a line, empty lines gone.
    private static func normalize(_ decoded: String) -> String {
        let lines = decoded.split(separator: "\n", omittingEmptySubsequences: true).map { line in
            line.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\r" || $0 == "\u{00A0}" }).joined(separator: " ")
        }
        return lines.filter { !$0.isEmpty }.joined(separator: "\n")
    }

    /// `decodeEntities` and then `normalize`, done as the text arrives, so it can say where in the result each
    /// link and styled element starts and ends, and stop once it has `limit` scalars and one more. Places are counted in unicode
    /// scalars, because a scalar that joins the letter before it (an accent from `&#769;`) only becomes part of a
    /// character in the finished text; `spans(in:text:)` maps them onto its characters. A place inside an entity
    /// that hasn't resolved yet is unknown, and costs only the link or style that starts or ends there.
    private final class LinkTracker {
        let limit: Int
        private(set) var text = ""
        private(set) var count = 0
        private(set) var links: [Range<Int>] = []
        private var pending: [Character]? // what follows an "&" until it's known whether it's an entity
        // Link and style edges that arrived while `pending` was open, placed once it's known whether it was an
        // entity: how many of its characters came before, which style (nil is a link), and what the tags there came
        // to, some closes and then some opens. One entry for each place and style, so what's held stays small however
        // many tags follow an "&".
        private var edges: [(after: Int, style: Style?, closes: Int, opens: Int)] = []
        private(set) var spans: [(style: Style, range: Range<Int>)] = []
        // How deep each style is nested, and where its outermost element started.
        private var depth: [Style: Int] = [:]
        private var spanStart: [Style: Int] = [:]
        private var held = "" // the decoded scalars of the character being built, which later scalars may join
        private var committed = false // `held` is a character of two or more scalars, already in `text`
        // Tests' view of the work done, kept only when `measuring`, so the launch path doesn't pay for it.
        let measuring: Bool
        private(set) var peakEdges = 0 // the most edges ever held at once
        private(set) var joinWork = 0 // scalars looked at deciding whether scalars join
        private var lineHasWords = false
        private var pendingSpace = false
        private var isOpen = false // a link has started; `startedAt` is where, nil when that place was unknown
        private var startedAt: Int?

        init(limit: Int, measuring: Bool = false) {
            self.limit = limit
            self.measuring = measuring
        }

        var done: Bool { count > limit }

        /// Where the text is now, in scalars, counting what `held` will add; nil inside an unresolved entity.
        private var place: Int? {
            guard pending == nil else { return nil }
            if committed { return count }
            guard let first = held.first, !LinkTracker.separates(first) else { return count }
            let lead = lineHasWords ? (pendingSpace ? 1 : 0) : (count > 0 ? 1 : 0)
            return count + lead + 1
        }

        private static func separates(_ char: Character) -> Bool {
            char == "\n" || char == " " || char == "\t" || char == "\r" || char == "\u{00A0}"
        }

        func open() {
            if let pending { hold(nil, closes: 0, opens: 1, after: pending.count); return }
            isOpen = true
            startedAt = place
        }

        func close() {
            if let pending { hold(nil, closes: 1, opens: 0, after: pending.count); return }
            defer { isOpen = false; startedAt = nil }
            // A link with no visible words is dropped here, so what's kept grows with the excerpt, not the post.
            if isOpen, let from = startedAt, let to = place, to > from { links.append(from..<to) }
        }

        private func hold(_ style: Style?, closes: Int, opens: Int, after: Int) {
            // Places only grow, so the entries for this one are the last ones.
            let here = edges.indices.reversed().prefix(while: { edges[$0].after == after })
            var index = edges.count
            if let found = here.first(where: { edges[$0].style == style }) {
                index = found
            } else {
                edges.append((after, style, 0, 0))
                if measuring { peakEdges = max(peakEdges, edges.count) }
            }
            let empty = min(closes, edges[index].opens) // elements with nothing in them
            edges[index].opens += opens - empty
            edges[index].closes += closes - empty
            if edges[index].opens == 0, edges[index].closes == 0 { edges.remove(at: index) }
        }

        func mark(_ style: Style, opens: Bool) {
            mark(style, closes: opens ? 0 : 1, opens: opens ? 1 : 0)
        }

        /// `closes` closing tags and then `opens` opening ones, all at this place in the text.
        private func mark(_ style: Style, closes: Int, opens: Int) {
            if let pending { hold(style, closes: closes, opens: opens, after: pending.count); return }
            var open = depth[style, default: 0]
            if open > 0, closes > 0 {
                open = max(open - closes, 0) // a stray close is ignored
                if open == 0 { endSpan(style) }
            }
            if opens > 0 {
                if open == 0 { spanStart[style] = place }
                open += opens
            }
            depth[style] = open
        }

        private func endSpan(_ style: Style) {
            if let from = spanStart.removeValue(forKey: style), let to = place, to > from { spans.append((style, from..<to)) }
        }

        func finish() {
            while pending != nil { resolve() }
            flush()
            // An element the cut or the post's end leaves open is styled as far as the text goes.
            for style in Style.allCases where depth[style, default: 0] > 0 {
                depth[style] = 0
                endSpan(style)
            }
        }

        func feed(_ char: Character) {
            if pending != nil {
                pending?.append(char)
                // Anything but a name, number or sign before the `;` means it was a plain "&" all along.
                let entityLike = char.isLetter || char.isNumber || char == "#" || char == "+" || char == "-"
                if char == ";" || pending?.count == 12 || !entityLike { resolve() }
            } else if char == "&" {
                pending = []
            } else {
                for scalar in char.unicodeScalars {
                    if done { break }
                    emit(scalar)
                }
            }
        }

        /// The entity rules of `decodeEntities`: a `;` within the 12 characters after the `&`, naming a known entity.
        /// An edge inside a decoded entity drops its link; next to a plain "&" and what followed it, it stands.
        private func resolve() {
            let after = pending ?? []
            pending = nil
            let todo = edges
            edges = []
            func place(_ edge: (after: Int, style: Style?, closes: Int, opens: Int)) {
                if let style = edge.style {
                    mark(style, closes: edge.closes, opens: edge.opens)
                } else {
                    // A link is open or not, so there is at most one of each.
                    if edge.closes > 0 { close() }
                    if edge.opens > 0 { open() }
                }
            }
            if after.last == ";", let replacement = HTMLText.entityReplacement(String(after.dropLast())) {
                replacement.unicodeScalars.forEach(emit)
                for edge in todo {
                    if edge.style != nil {
                        place(edge)
                    } else {
                        isOpen = edge.opens > 0
                        startedAt = nil
                    }
                }
                return
            }
            "&".unicodeScalars.forEach(emit)
            for (i, char) in after.enumerated() {
                todo.filter { $0.after == i }.forEach(place)
                feed(char)
            }
            todo.filter { $0.after == after.count }.forEach(place)
        }

        /// Gathers decoded scalars into the characters the finished text will hold, so whitespace and line breaks
        /// are told apart as `normalize` does (a decoded CRLF is one character, and not a separator). One scalar
        /// alone may be a separator; a character of two or more never is, so it goes to the text as soon as it
        /// has two. After that only its last 32 scalars are kept to tell whether the next one joins, so each scalar
        /// costs a bounded amount however long the character grows.
        private func emit(_ scalar: Unicode.Scalar) {
            if done { return } // the excerpt is complete; nothing past it is copied
            if !held.isEmpty {
                var joined = held
                joined.unicodeScalars.append(scalar)
                if measuring { joinWork += joined.unicodeScalars.count }
                if joined.count == 1 {
                    if committed {
                        text.unicodeScalars.append(scalar)
                        count += 1
                        if joined.unicodeScalars.count > 32 { joined.unicodeScalars.removeFirst() }
                    } else {
                        if lineHasWords {
                            if pendingSpace { add(" ") }
                        } else if count > 0 {
                            add("\n")
                        }
                        lineHasWords = true
                        pendingSpace = false
                        text.append(joined)
                        count += joined.unicodeScalars.count
                        committed = true
                    }
                    held = joined
                    return
                }
            }
            flush()
            held = String(scalar)
        }

        private func flush() {
            defer {
                held = ""
                committed = false
            }
            guard !committed, let char = held.first else { return }
            if char == "\n" {
                lineHasWords = false
                pendingSpace = false
            } else if LinkTracker.separates(char) {
                if lineHasWords { pendingSpace = true }
            } else {
                if lineHasWords {
                    if pendingSpace { add(" ") }
                } else if count > 0 {
                    add("\n")
                }
                add(char)
                lineHasWords = true
                pendingSpace = false
            }
        }

        private func add(_ char: Character) {
            guard count <= limit else { return }
            text.append(char)
            count += char.unicodeScalars.count
        }
    }

    /// How much work finding the links and styles of `html` took, for tests that guard its cost: the most edges held
    /// at once, and the scalars examined deciding which scalars join into one character.
    static func linkScanWork(in html: String, text: String) -> (peakEdges: Int, joinWork: Int, scalars: Int) {
        let tracker = LinkTracker(limit: text.unicodeScalars.count, measuring: true)
        var ahead = Ahead()
        _ = scan(html, tracker: tracker, ahead: &ahead)
        return (tracker.peakEdges, tracker.joinWork, tracker.count)
    }

    /// Where each `<a href>` of `html` sits in `text`, which is `plainText(from: html)` cut to some length.
    static func links(in html: String, text: String) -> [Link] {
        spans(in: html, text: text).links
    }

    /// Where the links and styled elements of `html` sit in `text`, which is `plainText(from: html)` cut to some
    /// length. The text is never touched, so what a row says and what a reply quotes stay what `plainText` gives.
    /// One pass, which stops at the end of the displayed text, so what it keeps is bounded by the excerpt; the scan
    /// itself still walks any markup before that text. A span the cut runs through is shortened, one past it is left
    /// out, and one with no visible words isn't a span here.
    static func spans(in html: String, text: String) -> (links: [Link], styles: [StyleSpan]) {
        guard mayHaveSpans(html) else { return ([], []) }
        let tracker = LinkTracker(limit: text.unicodeScalars.count)
        var ahead = Ahead()
        _ = scan(html, tracker: tracker, ahead: &ahead)
        return spans(from: tracker, in: text)
    }

    /// The first `length` characters of `plainText(from: html)` and the `spans` in them. A post that may have any
    /// is read once, and only up to where the excerpt ends, the tracker's text being the excerpt: so styling a row
    /// costs the timeline build little or nothing over its words alone. When characters of several scalars stop
    /// that read before 600 characters, the text is read again in full (`plainText`) and scanned a second time for
    /// its spans.
    static func excerpt(from html: String, length: Int) -> (text: String, links: [Link], styles: [StyleSpan]) {
        if mayHaveSpans(html) {
            let tracker = LinkTracker(limit: length)
            var ahead = Ahead()
            _ = scan(html, tracker: tracker, ahead: &ahead)
            // The tracker stops by scalars. A character past the excerpt says the excerpt's last one is whole;
            // characters of several scalars (emoji, accents) can stop it sooner, and then the post is read in full.
            if !tracker.done || tracker.text.count > length {
                let text = String(tracker.text.prefix(length))
                let found = spans(from: tracker, in: text)
                return (text, found.links, found.styles)
            }
        }
        let text = String(plainText(from: html).prefix(length))
        let found = spans(in: html, text: text)
        return (text, found.links, found.styles)
    }

    private static func spans(from tracker: LinkTracker, in text: String) -> (links: [Link], styles: [StyleSpan]) {
        guard !tracker.links.isEmpty || !tracker.spans.isEmpty,
              tracker.text.unicodeScalars.starts(with: text.unicodeScalars)
        else { return ([], []) }
        let shown = Array(text)
        // Where each character of the text starts, in scalars; a span that starts or ends inside one is dropped.
        var starts: [Int: Int] = [:]
        var scalars = 0
        for (i, char) in shown.enumerated() {
            starts[scalars] = i
            scalars += char.unicodeScalars.count
        }
        starts[scalars] = shown.count
        func characters(_ span: Range<Int>) -> Range<Int>? {
            guard var start = starts[span.lowerBound] else { return nil }
            guard var end = span.upperBound >= scalars ? shown.count : starts[span.upperBound] else { return nil }
            while start < end, shown[start].isWhitespace { start += 1 }
            while start < end, shown[end - 1].isWhitespace { end -= 1 }
            return start < end ? start..<end : nil
        }
        return (tracker.links.compactMap { characters($0).map { Link(range: $0) } },
                tracker.spans.compactMap { span in characters(span.range).map { StyleSpan(style: span.style, range: $0) } })
    }

    /// For the tag starting at `tagStart` (whose text-wise end is `textEnd`): nil unless it opens or closes an `<a>`;
    /// else whether an opening one has an href (a closing one doesn't). `<a-b>` and `</abbr>` are other
    /// elements. Attributes are read up to `end`, the tag's real end, though the text goes on from its first `>`.
    private static func anchorTag(in html: String, tagStart: String.Index, textEnd: String.Index, end: String.Index) -> (hasHref: Bool, Void)? {
        let inner = html[html.index(after: tagStart)..<textEnd]
        let closing = inner.first == "/"
        let body = closing ? inner.drop(while: { $0 == "/" || $0 == " " }) : inner
        guard let first = body.first, first == "a" || first == "A",
              body.dropFirst().first.map({ $0.isWhitespace || $0 == "/" }) ?? true else { return nil }
        if closing { return (false, ()) }
        return (anchorHasHref(html[html.index(after: tagStart)..<end]), ())
    }

    /// Where the tag starting at `tagStart` really ends: its first `>` outside quotes, however long its attributes
    /// are. A tag never closed runs to the end of the post. Each tag is measured once, since the scan skips what
    /// the tag covers, so this costs the length of the post in all.
    private static func quoteAwareEnd(in html: String, tagStart: String.Index) -> (end: String.Index, closed: Bool) {
        var quote: Character?
        var i = html.index(after: tagStart)
        while i < html.endIndex {
            let c = html[i]
            if let q = quote { if c == q { quote = nil } } else if c == "\"" || c == "'" { quote = c } else if c == ">" { return (i, true) }
            i = html.index(after: i)
        }
        return (i, false)
    }

    /// Whether an `<a ...>` tag's contents (what's between the angle brackets) hold an href attribute:
    /// `title="x href=y"` holds none. An empty or valueless href is still one. The value is never copied.
    private static func anchorHasHref(_ tag: Substring) -> Bool {
        var rest = tag.dropFirst()
        while true {
            rest = rest.drop(while: { $0.isWhitespace || $0 == "/" })
            let name = rest.prefix(while: { !$0.isWhitespace && $0 != "=" && $0 != "/" })
            guard !name.isEmpty else { return false }
            rest = rest.dropFirst(name.count).drop(while: \.isWhitespace)
            guard rest.first == "=" else {
                if name.lowercased() == "href" { return true } // present without a value, as `href=""`
                continue
            }
            rest = rest.dropFirst().drop(while: \.isWhitespace)
            let value: Substring
            if let quote = rest.first, quote == "\"" || quote == "'" {
                rest = rest.dropFirst()
                value = rest.prefix(while: { $0 != quote })
                rest = rest.dropFirst(value.count + 1)
            } else {
                value = rest.prefix(while: { !$0.isWhitespace })
                rest = rest.dropFirst(value.count)
            }
            if name.lowercased() == "href" { return true }
        }
    }

    /// Spec 0.4 §2's "text content", what a quoted passage is checked against (§10.2): script, style and comments
    /// removed with their contents; a line break at each block tag listed there and at every br and hr; other
    /// tags stripped; entities decoded; whitespace collapsed and trimmed within each line; empty lines dropped.
    /// A passage chosen from this text is one Studio can find, unless its copy of the post is older.
    static func textContent(from html: String) -> String {
        var ahead = Ahead()
        return textContent(from: html, ahead: &ahead)
    }

    private static func textContent(from html: String, ahead: inout Ahead) -> String {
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
            guard html[index] == "<", let close = ahead.tagEnd(in: html, from: index) else {
                run.append(html[index])
                index = html.index(after: index)
                continue
            }
            let tag = html[html.index(after: index)..<close]
            let name = tagName(tag)
            index = html.index(after: close)
            if ["script", "style"].contains(name), !tag.hasPrefix("/") {
                index = ahead.pastClose(of: name, in: html, from: index) ?? html.endIndex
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
        guard mayHaveQuotes(html), let blockquoteTags else { return (html, 0) }
        let text = html as NSString
        var out = ""
        var kept = 0 // where the next kept run starts
        var stack: [Bool] = [] // is each open blockquote a transclusion?
        var openQuotes = 0 // how many of those are
        var quotes = 0
        for match in blockquoteTags.matches(in: html, range: tagRange(of: text)) {
            let tag = text.substring(with: match.range)
            if tag.hasPrefix("</") {
                guard let wasQuote = stack.popLast(), wasQuote else { continue }
                openQuotes -= 1
                if openQuotes == 0 { kept = match.range.location + match.range.length }
            } else {
                let isQuote = HTMLText.attribute("class", in: Substring(tag.dropFirst("<blockquote".count)))?
                    .split(separator: " ").contains("blyg-transclusion") ?? false
                if isQuote, openQuotes == 0 {
                    out += text.substring(with: NSRange(location: kept, length: match.range.location - kept))
                    quotes += 1
                }
                stack.append(isQuote)
                if isQuote { openQuotes += 1 }
            }
        }
        // An unclosed transclusion swallows the rest, as a browser would put the rest inside it.
        if openQuotes == 0 { out += text.substring(from: kept) }
        return (out, quotes)
    }

    /// Whether `html` may hold a baked quote, by its bytes: most posts have none, and Foundation's search is slow.
    static func mayHaveQuotes(_ html: String) -> Bool {
        var html = html
        let name: StaticString = "blyg-transclusion"
        return html.withUTF8 { memmem($0.baseAddress, $0.count, name.utf8Start, name.utf8CodeUnitCount) != nil }
    }

    /// The post up to its last ">". No tag ends after that, and a pattern looking for one from each "<" would read to the
    /// post's end each time.
    static func tagRange(of text: NSString) -> NSRange {
        let last = text.range(of: ">", options: [.backwards, .literal])
        return NSRange(location: 0, length: last.location == NSNotFound ? 0 : last.location + 1)
    }

    // Each pattern is compiled once: that takes longer than reading a short post with it.
    static let blockquoteTags = pattern("<blockquote\\b[^>]*>|</blockquote\\s*>")
    private static let rowTags = pattern("<!--[\\s\\S]*?(?:-->|\\z)|<(/?)(ul|ol|li|video)(?=[\\s/>])[^>]*>")
    private static let clipEnd = pattern("</video\\s*>")
    // From an item's start to its first words, past the blocks around them; no match when it opens with no words.
    private static let itemLead = pattern("(?:\\s|<(?:p|div|h[1-6]|blockquote|pre)(?=[\\s/>])[^>]*>)*+(?!</|<(?:li|ul|ol|img|figure|video)(?=[\\s/>]))(?=\\S)")
    // Those blocks alone, some at a time.
    private static let itemBlocks = pattern("(?:\\s|<(?:p|div|h[1-6]|blockquote|pre)(?=[\\s/>])[^>]*>){1,1000}+")

    private static func pattern(_ text: String) -> NSRegularExpression? {
        try? NSRegularExpression(pattern: text, options: .caseInsensitive)
    }

    /// A post's HTML as a row reads it, and whether it has a video clip. A row is running text, so each list item starts
    /// with the bullet or number a browser would draw, and a clip's fallback link (its "video") isn't one of the post's words.
    /// Studio's task items carry a box of their own, so they get no bullet.
    static func forRow(_ html: String) -> (html: String, hasClip: Bool) {
        let row = readForRow(html)
        return (row.html, row.hasClip)
    }

    /// `forRow`, and the work it did, as `scanWork` counts it.
    private static func readForRow(_ html: String) -> (html: String, hasClip: Bool, fruitless: Int, leads: Int) {
        guard mayHaveListOrClip(html), let rowTags, let itemLead, let itemBlocks, let clipEnd else { return (html, false, 0, 0) }
        let text = html as NSString
        var out = ""
        var kept = 0 // where the next kept run starts
        var hasClip = false
        var lists: [Int?] = [] // each open list's next number; nil for bullets
        var clipsEnd = true // whether a clip's closing tag may still be ahead
        var wordless = 0 // `itemLead` finds nothing for an item whose tag ends before here
        var fruitless = 0
        var leads = 0
        func tagEnd(_ match: NSTextCheckingResult) -> Int { match.range.location + match.range.length }
        func words(from place: Int) -> NSTextCheckingResult? {
            itemLead.firstMatch(in: html, options: .anchored, range: NSRange(location: place, length: text.length - place))
        }
        let tags = rowTags.matches(in: html, range: tagRange(of: text))
        for (index, match) in tags.enumerated() {
            // What's inside a clip is gone; a comment isn't markup.
            guard match.range.location >= kept, match.range(at: 2).location != NSNotFound else { continue }
            let tag = Substring(text.substring(with: match.range).dropFirst().dropLast())
            let end = tagEnd(match)
            let rest = NSRange(location: end, length: text.length - end)
            let closes = match.range(at: 1).length > 0
            switch text.substring(with: match.range(at: 2)).lowercased() {
            case "video" where !closes:
                hasClip = true
                out += text.substring(with: NSRange(location: kept, length: match.range.location - kept)) + " "
                kept = end
                if clipsEnd, let close = clipEnd.firstMatch(in: html, range: rest) {
                    kept = close.range.location + close.range.length
                } else if clipsEnd {
                    clipsEnd = false
                    fruitless += 1
                }
            case "ul", "ol":
                if closes {
                    _ = lists.popLast()
                } else {
                    let numbered = tagName(tag) == "ol"
                    lists.append(numbered ? attribute("start", in: tag).flatMap { Int($0) } ?? 1 : nil)
                }
            case "li" where !closes:
                var marker = lists.count > 1 ? "◦ " : "• "
                if let next = lists.last ?? nil {
                    let number = attribute("value", in: tag).flatMap { Int($0) } ?? next
                    marker = "\(number). "
                    lists[lists.count - 1] = number &+ 1
                }
                if attribute("class", in: tag)?.split(separator: " ").contains("task") == true { continue }
                guard end >= wordless else { continue }
                if let words = words(from: end) {
                    let place = words.range.location + words.range.length
                    out += text.substring(with: NSRange(location: kept, length: place - kept)) + marker
                    kept = place
                    continue
                }
                // An item can start inside this one's blocks (`<li><p <li>`), and then its own blocks end where these do. So
                // the pattern finds nothing for it either, except when it gave up here on hundreds of thousands of blocks: then
                // it does for the items near enough to their end. The first of those is found by halving.
                var blocksEnd = end
                while let some = itemBlocks.firstMatch(in: html, options: .anchored, range: NSRange(location: blocksEnd, length: text.length - blocksEnd)) {
                    blocksEnd = some.range.location + some.range.length
                }
                leads += blocksEnd - end
                var first = index + 1, last = first
                while last < tags.count, tagEnd(tags[last]) <= blocksEnd { last += 1 }
                while first < last {
                    let middle = (first + last) / 2
                    if words(from: tagEnd(tags[middle])) == nil { first = middle + 1 } else { last = middle }
                }
                wordless = tagEnd(tags[first - 1]) + 1
            default: break
            }
        }
        return (out + text.substring(from: kept), hasClip, fruitless, leads)
    }

    /// One look at the bytes for `<li` or `<vi`, so a post with neither costs nothing more.
    private static func mayHaveListOrClip(_ html: String) -> Bool {
        var html = html
        return html.withUTF8 { bytes in
            bytes.indices.dropLast(2).contains { i in
                guard bytes[i] == UInt8(ascii: "<"), bytes[i + 2] | 0x20 == UInt8(ascii: "i") else { return false }
                let first = bytes[i + 1] | 0x20
                return first == UInt8(ascii: "l") || first == UInt8(ascii: "v")
            }
        }
    }

    /// The post's first picture as an absolute URL, if any: an `<img src>`, or a video clip's still when that comes first.
    static func firstImageURL(in html: String, origin: URL) -> URL? {
        var html = html
        html.makeContiguousUTF8() // so that its indices are places in its bytes
        let img = firstTag("<img", in: html, before: html.endIndex)
        if let clip = firstTag("<video", in: html, before: img?.lowerBound ?? html.endIndex),
           let end = html[clip.upperBound...].firstIndex(of: ">"),
           let still = still(ofClip: html[clip.upperBound..<end]) {
            return BlygURL.resolve(decodeEntities(still), against: origin)
        }
        guard let img, let end = html[img.upperBound...].firstIndex(of: ">") else { return nil }
        let tag = html[img.upperBound..<end]
        guard let src = attribute("src", in: tag) else { return nil }
        return BlygURL.resolve(decodeEntities(src), against: origin)
    }

    /// Where Foundation's case-insensitive search first finds `name` (like "<img"). That search is slow, and most posts have
    /// no picture, so it starts at the first place the bytes allow. A letter outside ASCII is left for it to judge.
    private static func firstTag(_ name: StaticString, in html: String, before end: String.Index) -> Range<String.Index>? {
        let place = html.utf8.withContiguousStorageIfAvailable { bytes -> Int? in
            let found = bytes.indices.first { start in
                guard bytes[start] == UInt8(ascii: "<") else { return false }
                for i in 1..<name.utf8CodeUnitCount {
                    guard start + i < bytes.count else { return false }
                    let byte = bytes[start + i]
                    if byte >= 0x80 { return true }
                    if byte | 0x20 != name.utf8Start[i] { return false }
                }
                return true
            }
            // A sign just before the "<" can join it into one character, which isn't a match, so the search sees that too.
            guard var start = found else { return nil }
            while start > 0, bytes[start - 1] >= 0x80 { start -= 1 }
            return max(start - 1, 0)
        }
        guard let place = place ?? 0 else { return nil }
        let start = html.utf8.index(html.startIndex, offsetBy: place)
        guard start < end else { return nil }
        return html.range(of: "\(name)", options: .caseInsensitive, range: start..<end)
    }

    /// A clip's `poster`, or the one its address promises: Studio stores a clip that has a still as `{sha256}.p.mp4`, with the
    /// still beside it as `.p.jpg` (its `media-poster.ts`), but leaves `poster` out when the post gives the address without a
    /// leading slash, as this app did at first.
    private static func still(ofClip tag: Substring) -> String? {
        if let poster = attribute("poster", in: tag) { return poster }
        guard let src = attribute("src", in: tag),
              let end = src.range(of: #"(?<=media/[a-z0-9]{1,40}/[0-9a-f]{64})\.p\.(mp4|webm)$"#, options: .regularExpression) else { return nil }
        return src.replacingCharacters(in: end, with: ".p.jpg")
    }

    /// The attributes this app reads, each compiled once; any other name works too, more slowly.
    private static let attributes = Dictionary(uniqueKeysWithValues: [
        "class", "src", "poster", "start", "value", "href", "rel", "type", "data-blyg-id", "data-blyg-origin",
    ].map { ($0, pattern(attributePattern($0))) }).compactMapValues { $0 }

    private static func attributePattern(_ name: String) -> String {
        "(?:^|\\s)" + name + "\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)'|([^\\s>]+))"
    }

    static func attribute(_ name: String, in tag: Substring) -> String? {
        guard let regex = attributes[name] ?? pattern(attributePattern(name)) else { return nil }
        let text = String(tag)
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, range: range) else { return nil }
        for group in 1...3 {
            if let r = Range(match.range(at: group), in: text) { return String(text[r]) }
        }
        return nil
    }

    /// The tag's whole name, so `title-card` is not `title`; `tagName` stops at the first non-letter for the text.
    private static func exactTagName(_ tag: Substring) -> String {
        tag.drop(while: { $0 == "/" || $0 == " " }).prefix(while: { !$0.isWhitespace && $0 != "/" }).lowercased()
    }

    private static func tagName(_ tag: Substring) -> String {
        var body = tag.drop(while: { $0 == "/" || $0 == " " })
        if body.hasPrefix("!") { return "!" }
        body = body.prefix(while: { $0.isLetter || $0.isNumber })
        return body.lowercased()
    }

    /// The names HTML 4 gives characters, and `apos`. Case matters: `&Eacute;` is É and `&eacute;` é.
    private static let namedEntities: [String: String] = {
        var names = [
            "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'",
            "ensp": "\u{2002}", "emsp": "\u{2003}", "thinsp": "\u{2009}", "zwnj": "\u{200C}", "zwj": "\u{200D}", "lrm": "\u{200E}", "rlm": "\u{200F}",
        ]
        for (name, code) in zip(latin1Names.split(separator: " "), UInt8(0xA0)...0xFF) { names[String(name)] = String(Unicode.Scalar(code)) }
        let others = otherNames.split(separator: " ")
        for i in stride(from: 0, to: others.count, by: 2) { names[String(others[i])] = String(others[i + 1]) }
        return names
    }()

    /// U+00A0 to U+00FF, in order.
    private static let latin1Names = """
        nbsp iexcl cent pound curren yen brvbar sect uml copy ordf laquo not shy reg macr deg plusmn sup2 sup3 acute micro \
        para middot cedil sup1 ordm raquo frac14 frac12 frac34 iquest Agrave Aacute Acirc Atilde Auml Aring AElig Ccedil \
        Egrave Eacute Ecirc Euml Igrave Iacute Icirc Iuml ETH Ntilde Ograve Oacute Ocirc Otilde Ouml times Oslash Ugrave \
        Uacute Ucirc Uuml Yacute THORN szlig agrave aacute acirc atilde auml aring aelig ccedil egrave eacute ecirc euml \
        igrave iacute icirc iuml eth ntilde ograve oacute ocirc otilde ouml divide oslash ugrave uacute ucirc uuml yacute \
        thorn yuml
        """

    /// Each name, then its character.
    private static let otherNames = """
        OElig Œ oelig œ Scaron Š scaron š Yuml Ÿ fnof ƒ circ ˆ tilde ˜ Alpha Α Beta Β Gamma Γ Delta Δ Epsilon Ε Zeta Ζ Eta Η \
        Theta Θ Iota Ι Kappa Κ Lambda Λ Mu Μ Nu Ν Xi Ξ Omicron Ο Pi Π Rho Ρ Sigma Σ Tau Τ Upsilon Υ Phi Φ Chi Χ Psi Ψ Omega Ω \
        alpha α beta β gamma γ delta δ epsilon ε zeta ζ eta η theta θ iota ι kappa κ lambda λ mu μ nu ν xi ξ omicron ο pi π \
        rho ρ sigmaf ς sigma σ tau τ upsilon υ phi φ chi χ psi ψ omega ω thetasym ϑ upsih ϒ piv ϖ ndash – mdash — lsquo ‘ \
        rsquo ’ sbquo ‚ ldquo “ rdquo ” bdquo „ dagger † Dagger ‡ bull • hellip … permil ‰ prime ′ Prime ″ lsaquo ‹ rsaquo › \
        oline ‾ frasl ⁄ euro € image ℑ weierp ℘ real ℜ trade ™ alefsym ℵ larr ← uarr ↑ rarr → darr ↓ harr ↔ crarr ↵ lArr ⇐ \
        uArr ⇑ rArr ⇒ dArr ⇓ hArr ⇔ forall ∀ part ∂ exist ∃ empty ∅ nabla ∇ isin ∈ notin ∉ ni ∋ prod ∏ sum ∑ minus − lowast ∗ \
        radic √ prop ∝ infin ∞ ang ∠ and ∧ or ∨ cap ∩ cup ∪ int ∫ there4 ∴ sim ∼ cong ≅ asymp ≈ ne ≠ equiv ≡ le ≤ ge ≥ sub ⊂ \
        sup ⊃ nsub ⊄ sube ⊆ supe ⊇ oplus ⊕ otimes ⊗ perp ⊥ sdot ⋅ lceil ⌈ rceil ⌉ lfloor ⌊ rfloor ⌋ lang ⟨ rang ⟩ loz ◊ spades \
        ♠ clubs ♣ hearts ♥ diams ♦
        """

    /// What one entity name (the text between `&` and `;`) stands for, or nil when it isn't one we know.
    static func entityReplacement(_ entity: String) -> String? {
        if entity.hasPrefix("#x") || entity.hasPrefix("#X"), let code = UInt32(entity.dropFirst(2), radix: 16) {
            return Unicode.Scalar(code).map(String.init)
        } else if entity.hasPrefix("#"), let code = UInt32(entity.dropFirst()) {
            return Unicode.Scalar(code).map(String.init)
        }
        return namedEntities[entity]
    }

    static func decodeEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var out = ""
        var rest = Substring(text)
        while let amp = rest.firstIndex(of: "&") {
            out += rest[..<amp]
            let after = rest[rest.index(after: amp)...]
            if let semi = after.prefix(12).firstIndex(of: ";"), let replacement = entityReplacement(String(after[..<semi])) {
                out += replacement
                rest = after[after.index(after: semi)...]
                continue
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
