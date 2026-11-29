import Foundation

/// A blyg's blogroll (spec 0.4 §11): plain OPML 2.0 at the manifest's `blogroll` path, listing the subscriptions
/// its publisher chose to show. Curated, never complete: it says nothing about what else they read.
nonisolated enum Blogroll {
    /// A blogroll is someone else's file, so only this many entries are read from it.
    static let maxEntries = 200

    struct Entry: Sendable, Equatable {
        var title: String?
        /// The feed's URL, which resolves to a blyg through the feed's `<blyg:manifest>` (§11, §12.1).
        var feed: URL
        /// The page it names, for a blyg its origin (§11).
        var page: URL?

        init(title: String? = nil, feed: URL, page: URL? = nil) {
            self.title = title; self.feed = feed; self.page = page
        }

        /// The origins this entry most likely resolves to, found without fetching: the page it names, the folder
        /// its feed is in (a blyg's `feed.xml` sits at its origin), and the feed itself (a plain feed's identity is
        /// its own address). For telling one followed already, or the blyg itself, before any request; anything
        /// else is settled by resolving the feed.
        var likelyOrigins: Set<URL> {
            var origins: Set<URL> = [FeedURL.normalized(feed)]
            if let page, let origin = BlygURL.candidateOrigin(from: page.absoluteString) { origins.insert(origin) }
            let folder = feed.path().hasSuffix("/") ? feed : feed.deletingLastPathComponent()
            if let origin = BlygURL.candidateOrigin(from: folder.absoluteString) { origins.insert(origin) }
            return origins
        }
    }

    /// Where the blogroll lives, or nil if the blyg doesn't publish one.
    static func url(of manifest: Manifest, origin: URL) -> URL? {
        guard let path = manifest.blogroll else { return nil }
        return BlygURL.resolve(path, against: origin)
    }

    /// Every `<outline>` with an `xmlUrl`, nested ones included (§11 entries are flat, but folders are common
    /// in OPML). The same feed twice is listed once. Entries without a usable http(s) URL are dropped.
    static func entries(in data: Data) -> [Entry] {
        let parser = XMLParser(data: data)
        let delegate = OutlineReader()
        parser.delegate = delegate
        parser.parse()
        return delegate.entries
    }

    private final class OutlineReader: NSObject, XMLParserDelegate {
        var entries: [Entry] = []
        private var seen: Set<URL> = []

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                    qualifiedName qName: String?, attributes: [String: String] = [:]) {
            guard elementName == "outline", let text = attributes["xmlUrl"]?.trimmingCharacters(in: .whitespacesAndNewlines),
                  let url = URL(string: text), let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
                  url.host() != nil, seen.insert(url).inserted else { return }
            let title = (attributes["title"] ?? attributes["text"])?.trimmingCharacters(in: .whitespacesAndNewlines)
            let page = attributes["htmlUrl"].flatMap { URL(string: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }
                .flatMap { ["https", "http"].contains($0.scheme?.lowercased() ?? "") && $0.host() != nil ? $0 : nil }
            entries.append(Entry(title: title?.isEmpty == false ? title : nil, feed: url, page: page))
            if entries.count >= Blogroll.maxEntries { parser.abortParsing() }
        }
    }
}
