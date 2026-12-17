import CryptoKit
import Foundation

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
