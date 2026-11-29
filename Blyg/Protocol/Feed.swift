import CryptoKit
import Foundation

// Plain RSS and Atom feeds: the spec's legacy L0 subscription (spec 0.4 §12.1 step 6, §13.6). A feed that isn't a
// blyg is followed as a wrapper: each entry becomes a summary item and a link, best-effort by design. Blygger
// Studio does the same (`src/importer/l0.ts`), and the choices here follow it: the entry's title linking to the
// entry, then at most 2,000 characters of its summary as plain text; the HTML shown is always this app's own,
// never the feed's.

/// What a feed says, as far as this app reads it.
nonisolated struct ParsedFeed: Sendable, Equatable {
    var title: String?
    /// The site the feed is for: RSS `<channel><link>`, or Atom's `rel="alternate"` link.
    var site: URL?
    var entries: [Entry] = []

    nonisolated struct Entry: Sendable, Equatable {
        /// RSS `<guid>`, Atom `<id>`, or RSS 1.0's `rdf:about`.
        var guid: String?
        /// The entry's own page, absolute.
        var link: URL?
        var title: String?
        /// The description or content as the feed gives it: HTML, to be read as plain text.
        var summaryHTML: String?
        /// When it was published: RSS `pubDate` or `dc:date`, Atom `published` or else `updated`.
        var date: Date?

        /// What identifies it across fetches (§13.6): its guid, else its link. Nil for one with neither, which is skipped.
        var key: String? {
            if let guid = guid?.trimmingCharacters(in: .whitespacesAndNewlines), !guid.isEmpty { return guid }
            return link?.absoluteString
        }
    }
}

/// Reads RSS 2.0, RSS 1.0 (RDF) and Atom 1.0 with Foundation's `XMLParser`. Elements are matched by namespace,
/// so an RSS item's `<atom:link rel="self">` isn't mistaken for its link. A document that isn't well-formed XML
/// is no feed at all, as in Studio: nothing is salvaged from it.
nonisolated final class FeedParser: NSObject, XMLParserDelegate {
    /// A feed is someone else's file: only this many entries are read from it.
    static let maxEntries = 200

    private static let atom = "http://www.w3.org/2005/Atom"
    private static let rss1 = "http://purl.org/rss/1.0/"
    private static let rdf = "http://www.w3.org/1999/02/22-rdf-syntax-ns#"
    private static let content = "http://purl.org/rss/1.0/modules/content/"
    private static let dc = "http://purl.org/dc/elements/1.1/"
    private static let xhtml = "http://www.w3.org/1999/xhtml"
    private static let xhtmlBlocks: Set<String> = ["p", "div", "br", "li", "blockquote", "pre", "h1", "h2", "h3", "h4", "h5", "h6", "tr"]

    /// Parses `data` as a feed, resolving its links against `base` (the URL it was fetched from).
    /// Nil if it isn't RSS or Atom, or isn't well-formed.
    static func parse(_ data: Data, base: URL) -> ParsedFeed? {
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        let delegate = FeedParser(base: base)
        parser.delegate = delegate
        let finished = parser.parse()
        // Stopping at the cap aborts the parse too, which isn't a malformed feed.
        guard delegate.format != nil, finished || delegate.stoppedAtCap else { return nil }
        return delegate.feed
    }

    private enum Format { case rss2, rss1, atom }
    /// How a captured field's text is to be read: as the HTML it is, as plain text, or as Atom's inline XHTML.
    private enum Mode { case html, text, xhtml }

    private let base: URL
    private var format: Format?
    private var depth = 0
    private var channelDepth: Int?
    private var entryDepth: Int?
    private var field: (key: String, depth: Int, mode: Mode)?
    private var text = ""
    private var values: [String: String] = [:]
    private var entryLink: URL?
    private var channel: [String: String] = [:]
    private var feed = ParsedFeed()
    private var stoppedAtCap = false

    private init(base: URL) { self.base = base }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes: [String: String] = [:]) {
        depth += 1
        let ns = namespaceURI ?? ""
        if depth == 1 {
            switch (name, ns) {
            case ("rss", ""): format = .rss2
            case ("RDF", Self.rdf): format = .rss1
            case ("feed", Self.atom): format = .atom; channelDepth = 1
            default: parser.abortParsing() // not a feed: an HTML page, an OPML file, a manifest
            }
            return
        }
        if let field {
            // Atom's inline XHTML: keep its paragraphs apart, since only its text is read.
            if field.mode == .xhtml, ns == Self.xhtml, Self.xhtmlBlocks.contains(name) { text += "<p>" }
            return
        }
        guard let format else { return }
        switch format {
        case .rss2:
            if name == "channel", ns.isEmpty, depth == 2 { channelDepth = depth; return }
            if name == "item", ns.isEmpty, channelDepth != nil, entryDepth == nil { startEntry(); return }
        case .rss1:
            if name == "channel", ns == Self.rss1, depth == 2 { channelDepth = depth; return }
            if name == "item", ns == Self.rss1, depth == 2 {
                startEntry()
                if let about = attributes["rdf:about"] ?? attributes["about"] { values["guid"] = about }
                return
            }
        case .atom:
            if name == "entry", ns == Self.atom, depth == 2 { startEntry(); return }
        }
        let inEntry = entryDepth.map { depth == $0 + 1 } ?? false
        let inChannel = entryDepth == nil && channelDepth.map { depth == $0 + 1 } ?? false
        guard inEntry || inChannel else { return }

        if format == .atom, name == "link", ns == Self.atom {
            // Atom links are attributes. The entry's page is its alternate link (or one with no rel); never self, enclosure or replies.
            let rel = attributes["rel"]?.trimmingCharacters(in: .whitespaces).lowercased() ?? "alternate"
            guard rel == "alternate", let href = attributes["href"], let url = resolve(href) else { return }
            if inEntry, entryLink == nil { entryLink = url }
            if inChannel, feed.site == nil { feed.site = url }
            return
        }
        guard let key = fieldKey(name, ns, format) else { return }
        var mode = Mode.html
        if format == .atom, ["title", "summary", "content"].contains(key) {
            switch attributes["type"]?.lowercased() {
            case "xhtml": mode = .xhtml
            case "html", "text/html": mode = .html
            default: mode = .text // Atom's default is plain text
            }
        }
        field = (key, depth, mode)
        text = ""
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard let field else { return }
        // Plain text is escaped, so reading it as HTML later gives back the same text.
        text += field.mode == .html ? string : HTMLText.escape(string)
    }

    func parser(_ parser: XMLParser, foundCDATA data: Data) {
        guard let field, let string = String(data: data, encoding: .utf8) else { return }
        text += field.mode == .html ? string : HTMLText.escape(string)
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName qName: String?) {
        defer { depth -= 1 }
        if let current = field, current.depth == depth {
            field = nil
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty else { return }
            if entryDepth != nil {
                if values[current.key] == nil { values[current.key] = value }
            } else if channel[current.key] == nil {
                channel[current.key] = value
            }
            if entryDepth == nil, current.key == "title" { feed.title = HTMLText.plainText(from: value) }
            if entryDepth == nil, current.key == "link", feed.site == nil { feed.site = resolve(HTMLText.decodeEntities(value)) }
            return
        }
        if let entryDepth, entryDepth == depth {
            finishEntry()
            if feed.entries.count >= Self.maxEntries {
                stoppedAtCap = true
                parser.abortParsing()
            }
        }
    }

    private func startEntry() {
        entryDepth = depth
        values = [:]
        entryLink = nil
    }

    private func finishEntry() {
        entryDepth = nil
        var link = entryLink ?? values["link"].flatMap { resolve(HTMLText.decodeEntities($0)) }
        // An RSS guid that is itself a web address is the entry's page when it has no link.
        if link == nil, let guid = values["guid"], guid.hasPrefix("http"), let url = resolve(guid) { link = url }
        let title = values["title"].map { HTMLText.plainText(from: $0) }
        let summary = format == .atom ? (values["content"] ?? values["summary"]) : (values["description"] ?? values["encoded"])
        let dateText = format == .atom ? (values["published"] ?? values["updated"]) : (values["pubDate"] ?? values["dcdate"])
        let entry = ParsedFeed.Entry(guid: values["guid"], link: link, title: title?.isEmpty == false ? title : nil,
                                     summaryHTML: summary, date: dateText.flatMap(FeedDate.parse))
        // One with neither a guid nor a link can't be told apart from the next fetch's entries: skipped (§13.6).
        if entry.key != nil { feed.entries.append(entry) }
    }

    private func fieldKey(_ name: String, _ ns: String, _ format: Format) -> String? {
        if ns == Self.content, name == "encoded" { return "encoded" }
        if ns == Self.dc, name == "date" { return "dcdate" }
        switch format {
        case .rss2:
            guard ns.isEmpty else { return nil }
            return ["title", "link", "guid", "description", "pubDate"].contains(name) ? name : nil
        case .rss1:
            guard ns == Self.rss1 else { return nil }
            return ["title", "link", "description"].contains(name) ? name : nil
        case .atom:
            guard ns == Self.atom else { return nil }
            if name == "id" { return "guid" }
            return ["title", "summary", "content", "published", "updated"].contains(name) ? name : nil
        }
    }

    /// An http(s) URL resolved against the feed's own address; anything else (javascript:, mailto:) is dropped.
    private func resolve(_ reference: String) -> URL? {
        guard let url = BlygURL.resolve(reference, against: base), let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http", url.host() != nil else { return nil }
        return url
    }
}

/// Feed dates: ISO 8601 (Atom, `dc:date`) or RFC 822 (RSS `pubDate`) in its common spellings.
nonisolated enum FeedDate {
    /// DateFormatter is thread-safe for parsing; these are made once because making one is slow.
    nonisolated(unsafe) private static let rfc822: [DateFormatter] = [
        "EEE, d MMM yyyy HH:mm:ss zzz", "EEE, d MMM yyyy HH:mm:ss Z", "EEE, d MMM yyyy HH:mm zzz", "EEE, d MMM yyyy HH:mm Z",
        "d MMM yyyy HH:mm:ss zzz", "d MMM yyyy HH:mm:ss Z", "d MMM yyyy HH:mm zzz", "d MMM yyyy HH:mm Z",
    ].map { format in
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = format
        return formatter
    }

    static func parse(_ text: String) -> Date? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if let date = BlygDate.parse(text) { return date }
        // With an offset rather than Z ("2026-11-19T10:00:00+01:00"), with or without fractional seconds.
        let iso = ISO8601DateFormatter()
        if let date = iso.date(from: text) { return date }
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = iso.date(from: text) { return date }
        for formatter in rfc822 {
            if let date = formatter.date(from: text) { return date }
        }
        return nil
    }

    /// How a date is written into an item document: ISO 8601 UTC, as the protocol's own (§4).
    static func iso(_ date: Date) -> String { date.formatted(Date.ISO8601FormatStyle()) }
}

/// How a feed's address is spelled, so "the same feed" means the same thing everywhere: as its identity, on a
/// Studio's list, in a blogroll and when typed in. Unlike a blyg's origin (`BlygURL.candidateOrigin`), the path
/// and query are the feed's own and are kept exactly: `…/feed?format=rss` is not `…/feed/`.
nonisolated enum FeedURL {
    /// The scheme and host lowercased, the fragment and a default port dropped, an empty path made "/".
    static func normalized(_ url: URL) -> URL {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: true) else { return url }
        parts.scheme = parts.scheme?.lowercased()
        parts.host = parts.host?.lowercased()
        parts.fragment = nil
        if (parts.scheme == "https" && parts.port == 443) || (parts.scheme == "http" && parts.port == 80) { parts.port = nil }
        if parts.path.isEmpty { parts.path = "/" }
        return parts.url ?? url
    }

    /// The same for text: http(s) only, with a host. "https://" is assumed when there's no scheme.
    static func normalized(from text: String) -> URL? {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if !text.contains("://") { text = "https://" + text }
        guard let url = URL(string: text), let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
              url.host()?.isEmpty == false else { return nil }
        return normalized(url)
    }

    /// The site's front page, for a feed known only by its address: where "Open" goes rather than the raw XML.
    static func site(of feed: URL) -> URL? {
        guard var parts = URLComponents(url: feed, resolvingAgainstBaseURL: true), parts.host != nil else { return nil }
        parts.path = "/"
        parts.query = nil
        parts.fragment = nil
        return parts.url
    }
}

/// Turning a feed's entries into item documents (§13.6), so the feed, a feed's own page, the counts and
/// unfollowing all work as they do for a blyg's posts.
nonisolated enum FeedEntries {
    /// How much of an entry's summary is kept, as plain text. Studio keeps the same (`L0_EXCERPT_MAX`).
    static let summaryLimit = 2_000

    /// The local id (§13.6): derived from the entry's guid or link, scoped to the feed, and never a valid blyg id
    /// (those are 26 characters of Crockford base32, §5.1). Never sent anywhere. The same form as Studio's.
    static func syntheticID(feed: URL, key: String) -> String {
        let digest = SHA256.hash(data: Data("\(feed.absoluteString) \(key)".utf8))
        return "l0-" + digest.map { String(format: "%02x", $0) }.joined().prefix(32)
    }

    /// The entry as this app shows it: its title linking to its page, then its summary as plain paragraphs.
    /// Escaped text only, so no markup from the feed ever reaches a web view.
    static func contentHTML(for entry: ParsedFeed.Entry) -> String {
        let title = entry.title ?? entry.link?.absoluteString ?? "(untitled)"
        var html = entry.link.map { "<p><a href=\"\(HTMLText.escape($0.absoluteString))\">\(HTMLText.escape(title))</a></p>" }
            ?? "<p>\(HTMLText.escape(title))</p>"
        let summary = String(HTMLText.plainText(from: entry.summaryHTML ?? "").prefix(summaryLimit))
        for paragraph in summary.split(separator: "\n") where !paragraph.isEmpty {
            html += "\n<p>\(HTMLText.escape(String(paragraph)))</p>"
        }
        return html
    }

    /// Merges a fetch of the feed into what's saved. An entry seen before with the same content is left as it is;
    /// with changed content it's an edit, a local version bump (§13.6). Entries the feed no longer lists are kept:
    /// a feed is a window, and an entry scrolling out of it hasn't been withdrawn.
    static func apply(_ parsed: ParsedFeed, to blyg: inout SavedBlyg, now: Date) {
        if let title = parsed.title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty { blyg.manifest.title = title }
        if let site = parsed.site { blyg.feed?.site = site }
        for entry in parsed.entries {
            guard let key = entry.key else { continue }
            let id = syntheticID(feed: blyg.origin, key: key)
            let html = contentHTML(for: entry)
            let saved = blyg.items[id]
            if let document = saved?.document, document.contentHTML == html { continue }
            let version = (saved?.version ?? 0) + 1
            let stated = entry.date.map(FeedDate.iso)
            let document = ItemDocument(id: id, kind: ItemKind.fragment.rawValue, version: version,
                                        created: saved?.document?.created ?? stated ?? FeedDate.iso(now),
                                        updated: stated ?? FeedDate.iso(now), page: entry.link?.absoluteString,
                                        contentHTML: html)
            blyg.items[id] = SavedItem(id: id, kind: ItemKind.fragment.rawValue, version: version, versionSeenAt: now, document: document)
        }
    }
}
