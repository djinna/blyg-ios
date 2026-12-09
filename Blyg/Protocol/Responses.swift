import Foundation

/// A reply to a post, as the post's Responses section shows it. Everything here is the replier's own,
/// self-asserted text, shown as escaped text.
nonisolated struct Response: Sendable, Hashable, Identifiable {
    var origin: URL
    var itemID: String
    /// Where tapping goes: the reply's own page, which the app opens when the reply is saved.
    var link: URL
    var blygTitle: String
    var author: String?
    var created: Date?
    var excerpt: String

    var id: String { origin.absoluteString + "#" + itemID }

    /// The row for a reply's entry, or nil when it's withdrawn or has no page. The excerpt is the entry's own text,
    /// so a reply's HTML is read through once.
    static func make(_ entry: TimelineEntry) -> Response? {
        let document = entry.document
        guard document.kind == ItemKind.fragment.rawValue || document.kind == ItemKind.thread.rawValue,
              let link = BlygURL.page(for: document, origin: entry.origin) else { return nil }
        let author = document.author?.name?.trimmingCharacters(in: .whitespacesAndNewlines)
        return Response(origin: entry.origin, itemID: document.id, link: link, blygTitle: entry.blygTitle,
                        author: author?.isEmpty == false ? author : nil, created: BlygDate.parse(document.created) ?? entry.sortDate,
                        excerpt: String(entry.excerpt.prefix(Responses.excerptLimit)))
    }
}

/// The replies a post has received, as far as this phone already holds them: saved posts of followed blygs whose
/// `stub_of` names the post (§10.6). Nothing is fetched here, and no blyg's own list of responses is read: a
/// publisher's public responses list is presentation that readers must not parse as protocol (§16.6d).
nonisolated enum Responses {
    /// How much of a reply the section shows.
    static let excerptLimit = 160

    /// Replies shown at first, and added by each "Show more": every one from a blyg this phone doesn't hold costs two small GETs.
    static let batch = 20

    /// A reply read from its own blyg, ready to show and to open: built off the main actor.
    struct Fetched: Sendable {
        var response: Response
        var entry: TimelineEntry
    }

    /// Whether `stub` names the post `id` on `origin`. The origin is compared as the app compares addresses
    /// everywhere else (`LinkedPosts.samePage`): case in the host and a trailing slash don't matter.
    static func names(_ stub: ItemDocument.StubOf?, origin: URL, id: String) -> Bool {
        guard let stub, stub.id == id, let item = stub.item else { return false }
        return LinkedPosts.samePage(item.origin, origin)
    }

    /// Saved replies to the post, oldest first. Withdrawn replies and plain feeds' entries are left out.
    /// Reads every saved item, so call it off the main actor.
    static func saved(toOrigin origin: URL, id: String, in blygs: [SavedBlyg]) -> [Response] {
        var found: [Response] = []
        for blyg in blygs where !blyg.isFeed {
            for item in blyg.items.values {
                guard item.isShowable, let document = item.document, names(document.stubOf, origin: origin, id: id) else { continue }
                let entry = TimelineEntry(blyg: blyg, document: document, sortDate: item.versionSeenAt)
                if let response = Response.make(entry) { found.append(response) }
            }
        }
        return oldestFirst(found)
    }

    static func oldestFirst(_ responses: [Response]) -> [Response] {
        responses.sorted {
            $0.created != $1.created ? ($0.created ?? .distantPast) < ($1.created ?? .distantPast) : $0.id < $1.id
        }
    }
}

nonisolated extension StudioMention {
    /// The reply's post as an address to read it from, when the receipt names one.
    var source: LinkedPosts.Candidate? {
        guard let sourceId, !sourceId.isEmpty,
              let text = sourceOrigin?.trimmingCharacters(in: .whitespaces), let origin = URL(string: text),
              ["http", "https"].contains(origin.scheme?.lowercased()) else { return nil }
        return LinkedPosts.Candidate(origin: origin, id: sourceId, href: nil)
    }
}
