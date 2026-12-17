import Foundation

/// Everything the app saves: the blygs added and a copy of their items. Versioned JSON (ios.md: Data).
nonisolated struct Library: Codable, Sendable, Equatable {
    static let currentVersion = 1
    var version = Library.currentVersion
    var blygs: [SavedBlyg] = []
}

nonisolated struct SavedBlyg: Codable, Sendable, Equatable, Identifiable {
    /// Subscription identity (§12.2).
    var origin: URL
    var manifest: Manifest
    var addedAt: Date
    var lastRefresh: Date?
    /// Why the last refresh failed, for display. A failed refresh never changes stored items (§12.3, §13.2).
    var lastError: String?
    /// Items by id, scoped to this origin (§13.1 rule 7).
    var items: [String: SavedItem] = [:]
    /// The owner API this phone can post to, set when the owner connects a token (kept in the Keychain, not here).
    var postingAPI: URL?
    /// Keeping in step with this blyg's Studio: the blygs its subscriptions listed last time. Only blygs new to
    /// that list are followed on later refreshes, so one unfollowed in the app never comes back. Nil when off.
    var studioFollows: [URL]?
    /// Keeping in step: blygs on the Studio's list that couldn't be reached when this app tried to follow them.
    /// They aren't in `studioFollows` (not dealt with yet), and are tried again once each time the app opens
    /// (see `PendingFollow`). Nil when there are none; a file saved before this existed has none.
    var pendingFollows: [PendingFollow]?
    /// Set when this is a plain RSS or Atom feed, not a blyg (spec §13.6): then `origin` is the feed's own
    /// address, and `manifest` is made up here, holding only the feed's title, so a build from before feeds still
    /// reads the file (it would set aside a library with a blyg it can't decode). What a subscription is comes from
    /// this field, never from what's in the manifest. Nil for a blyg; a file saved before this existed has none.
    var feed: FeedSource?

    var id: URL { origin }

    var isFeed: Bool { feed != nil }

    var title: String {
        let title = manifest.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return title.isEmpty ? (origin.host() ?? origin.absoluteString) : title
    }
}

/// What a plain feed needs besides its entries (spec §13.6).
nonisolated struct FeedSource: Codable, Sendable, Equatable {
    /// The site the feed is for, as the feed names it.
    var site: URL?
    /// For asking the feed whether it has changed: a 304 costs nothing to send (Studio asks the same way).
    var etag: String?
    var lastModified: String?
}

/// A blyg a Studio follows that this app tried to follow too, and couldn't reach: a network error, a timeout,
/// or no blyg found at the address. It's tried again once per launch of the app, until it answers or has
/// been tried `maxAttempts` times in all; then it's remembered as dealt with, like any other on the list.
nonisolated struct PendingFollow: Codable, Sendable, Equatable {
    /// How many tries a blyg gets, the first one included, before it's given up on.
    static let maxAttempts = 3

    /// The address as the Studio lists it.
    var origin: URL
    /// The tries so far that didn't reach it, the first one included.
    var attempts: Int
}

nonisolated struct SavedItem: Codable, Sendable, Equatable {
    var id: String
    var kind: String
    /// The watermark: the highest version ever seen (§13.3). Never goes down.
    var version: Int
    /// When this app first saw `version`. Used to keep a skewed clock from dominating the timeline (§13.7).
    var versionSeenAt: Date
    /// The latest document, or nil when withdrawn or not fetched yet.
    var document: ItemDocument?

    var isShowable: Bool {
        guard let document, document.version == version else { return false }
        return document.kind == ItemKind.fragment.rawValue || document.kind == ItemKind.thread.rawValue
    }
}

/// One row of the timeline: an item and the blyg it came from.
nonisolated struct TimelineEntry: Sendable, Identifiable, Hashable {
    var origin: URL
    var blygTitle: String
    var document: ItemDocument
    var sortDate: Date
    /// Plain text for the row, worked out once rather than on every redraw.
    var excerpt: String
    /// `excerpt` with its links, inline styles and quoted passages marked, when it has any (only in the main feed,
    /// and not for a plain feed's entries). Kept apart from `excerpt`, which replies quote. Worked out here, with the
    /// row, and not as a row is drawn: a large post takes long enough to read to be felt while scrolling.
    var styledExcerpt: AttributedString?
    var imageURL: URL?
    /// How many other posts a thread quotes (baked transclusions, §10). They're kept out of `excerpt`.
    var quoteCount = 0
    /// For a thread: how many of the posts it names were published with it and are folded into this row (§13.7).
    /// They're left out of the main feed, and stay on their blyg's page and inside the thread.
    var burstCount = 0
    /// An entry of a plain feed (§13.6): a summary and a link, which opens in Safari rather than in the app.
    var isFeed = false

    /// Where a feed entry opens: its own page.
    var feedLink: URL? { isFeed ? document.page.flatMap { URL(string: $0) } : nil }

    /// Ids are scoped to their origin (§13.1 rule 7).
    var id: String { origin.absoluteString + "#" + document.id }
}

nonisolated extension TimelineEntry {
    /// The row for one post. This is the costly part of building a timeline: the post's HTML is read through
    /// for its text and first picture. So it's done only for posts that will be shown.
    /// `styled`: the row also shows the links, inline styles and quotes in the text, which only the main feed does.
    init(blyg: SavedBlyg, document: ItemDocument, sortDate: Date, styled: Bool = false) {
        // Only the author's own words and pictures: quoted posts are someone else's.
        let own = HTMLText.withoutTransclusions(document.contentHTML)
        let excerpt: String
        var marked: AttributedString?
        if styled && !blyg.isFeed {
            let found = HTMLText.excerpt(from: own.html, length: 600)
            excerpt = found.text
            marked = HTMLText.styled(found.text, links: found.links, styles: found.styles)
        } else {
            excerpt = String(HTMLText.plainText(from: own.html).prefix(600))
        }
        self.init(origin: blyg.origin, blygTitle: blyg.title, document: document, sortDate: sortDate,
                  excerpt: excerpt,
                  styledExcerpt: marked,
                  imageURL: HTMLText.firstImageURL(in: own.html, origin: blyg.origin),
                  quoteCount: own.quotes, isFeed: blyg.isFeed)
    }
}

/// Spec 0.4 §13.7: a thread version and the posts of its own blyg it names, first published within this long
/// before it, are one publication. Studio's `BURST_WINDOW_MS` is the same 15 minutes.
nonisolated enum Burst {
    static let window: TimeInterval = 15 * 60

    /// The ids of `blyg`'s showable posts (of either kind: Studio makes a thread's inline spans threads too) that the thread `document` folds: named by it (this blyg's own, never
    /// another's), first published inside the window up to this version, and not changed since (a later version
    /// of a part is an update in its own right).
    static func parts(of document: ItemDocument, in blyg: SavedBlyg) -> Set<String> {
        guard document.kind == ItemKind.thread.rawValue, !document.transclusions.isEmpty,
              let published = BlygDate.parse(document.updated) else { return [] }
        let earliest = published.addingTimeInterval(-window)
        var folded: Set<String> = []
        for quote in document.transclusions where quote.id != document.id && !folded.contains(quote.id) {
            if let origin = quote.origin, BlygURL.resolve(origin, against: blyg.origin) != blyg.origin { continue }
            guard let item = blyg.items[quote.id], item.isShowable, let part = item.document,
                  let created = BlygDate.parse(part.created), created >= earliest, created <= published,
                  let updated = BlygDate.parse(part.updated), updated <= published else { continue }
            folded.insert(quote.id)
        }
        return folded
    }
}

/// How much of what's saved the main feed shows: a recent window, so the feed has an end and building it
/// doesn't cost more every day. Older posts stay saved, and each blyg's own page lists all of its posts.
nonisolated enum FeedWindow {
    /// Posts from this many days back...
    static let days = 14
    /// ...and no more than this many, the newest. Whichever is fewer.
    static let maxPosts = 200

    /// The oldest moment the feed reaches back to, measured from `now`.
    static func cutoff(from now: Date) -> Date { now.addingTimeInterval(-Double(days) * 86_400) }

    /// The line the feed ends with: that this is the end, and how far back it goes.
    /// `shown`: the posts in the feed; `oldest`: the date on the last of them.
    static func endLine(shown: Int, oldest: Date?) -> String {
        if shown == 0 { return "No posts in the last \(days) days." }
        if shown >= maxPosts, let oldest {
            return "You're up to date. These are the newest \(maxPosts) posts, back to \(oldest.formatted(.dateTime.month(.abbreviated).day()))."
        }
        return "You're up to date. That's everything from the last \(days) days."
    }

    /// Where the rest are, said under the end line.
    static let olderLine = "Older posts are on each blyg's own page, in Your blygs."
}

nonisolated extension SavedItem {
    /// Where a post sorts, and what the feed's window is measured by. Each origin's own `updated` is
    /// self-asserted, so it is capped at the moment this app first saw that version: a future-dated post
    /// can't sit on top forever.
    func sortDate(of document: ItemDocument) -> Date {
        min(BlygDate.parse(document.updated) ?? versionSeenAt, versionSeenAt)
    }
}

nonisolated extension SavedBlyg {
    /// How many posts of this blyg are saved: all of them, not only those recent enough for the main feed.
    var postCount: Int { items.values.count(where: \.isShowable) }

    /// Every saved post of this blyg, newest first, for its own page. Unlike the main feed this has no window,
    /// so it builds a row for every post: call it off the main actor.
    func posts() -> [TimelineEntry] {
        items.values.compactMap { item -> TimelineEntry? in
            guard item.isShowable, let document = item.document else { return nil }
            return TimelineEntry(blyg: self, document: document, sortDate: item.sortDate(of: document))
        }
        .sorted { $0.sortDate != $1.sortDate ? $0.sortDate > $1.sortDate : $0.id < $1.id }
    }
}

nonisolated extension Library {
    /// Whether any post at all is saved, in the feed's window or not. Stops at the first one found.
    var hasPosts: Bool { blygs.contains { $0.items.values.contains(where: \.isShowable) } }

    /// The main feed: the posts of every blyg inside `FeedWindow`, newest first.
    ///
    /// Rows are built only for the posts that make it in. Every saved post is still looked at, but cheaply: one
    /// first seen before the cut-off is passed over without even parsing its date (its sort date can't be later
    /// than when it was seen), and the rest are sorted by date alone before any row is made.
    /// `row` is `TimelineEntry.init(blyg:document:sortDate:styled:)`, styled, in the app; tests pass their own to count the rows built.
    func timeline(now: Date = .now,
                  row: (SavedBlyg, ItemDocument, Date) -> TimelineEntry = { TimelineEntry(blyg: $0, document: $1, sortDate: $2, styled: true) }) -> [TimelineEntry] {
        struct Candidate {
            var blyg: Int
            var document: ItemDocument
            var sortDate: Date
        }
        let cutoff = FeedWindow.cutoff(from: now)
        var candidates: [Candidate] = []
        var found: [Candidate] = []
        for (index, blyg) in blygs.enumerated() {
            for item in blyg.items.values where item.versionSeenAt >= cutoff {
                guard item.isShowable, let document = item.document else { continue }
                let sortDate = item.sortDate(of: document)
                if sortDate >= cutoff { found.append(Candidate(blyg: index, document: document, sortDate: sortDate)) }
            }
        }
        // Fold a thread's burst (§13.7) before the cut, so 36 parts don't use up the window. Only threads in the
        // window are read for what they name; the parts are looked up by id, wherever they sit in time.
        var parts: [(thread: Candidate, ids: Set<String>)] = []
        for thread in found where thread.document.kind == ItemKind.thread.rawValue {
            let ids = Burst.parts(of: thread.document, in: blygs[thread.blyg])
            if !ids.isEmpty { parts.append((thread, ids)) }
        }
        // A post that heads a burst of its own is never folded under another, so each burst keeps a row to sit under
        // (and two threads naming each other can't hide both).
        let heads = Set(parts.map { blygs[$0.thread.blyg].origin.absoluteString + "#" + $0.thread.document.id })
        var folded: [Set<String>] = Array(repeating: [], count: blygs.count)
        var burstCounts: [String: Int] = [:]
        for (thread, ids) in parts {
            let origin = blygs[thread.blyg].origin.absoluteString
            let kept = ids.filter { !heads.contains(origin + "#" + $0) }
            if kept.isEmpty { continue }
            folded[thread.blyg].formUnion(kept)
            burstCounts[origin + "#" + thread.document.id] = kept.count
        }
        candidates = found.filter { !folded[$0.blyg].contains($0.document.id) }
        // The same order as the rows' own ids give (origin, then item id); the strings are only made for a tie.
        func id(_ candidate: Candidate) -> String { blygs[candidate.blyg].origin.absoluteString + "#" + candidate.document.id }
        candidates.sort { $0.sortDate != $1.sortDate ? $0.sortDate > $1.sortDate : id($0) < id($1) }
        return candidates.prefix(FeedWindow.maxPosts).map { candidate in
            var entry = row(blygs[candidate.blyg], candidate.document, candidate.sortDate)
            entry.burstCount = burstCounts[id(candidate)] ?? 0
            return entry
        }
    }
}
