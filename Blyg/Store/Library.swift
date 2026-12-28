import Foundation

/// Everything the app saves: the blygs added and a copy of their items. Versioned JSON (ios.md: Data).
nonisolated struct Library: Codable, Sendable, Equatable {
    static let currentVersion = 1
    var version = Library.currentVersion
    var blygs: [SavedBlyg] = []
    /// With two connected Studios that can be read from, the one this device reads (Settings). Nil: the first connected.
    var readingFrom: URL?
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
    /// What the connected token can do, as its Studio said when it was connected (see `StudioAccess`). A device whose
    /// connected Studio can be read from shows that Studio's feeds, not its own follows. Nil until a Studio answers.
    var studioAccess: StudioAccess?
    /// This connected Studio has been offered the device's own follows, and that is settled: a blyg unfollowed in it later isn't
    /// offered back. Nil until then, and again once it's disconnected.
    var followsOffered: Bool?
    /// Set when this is a plain RSS or Atom feed, not a blyg (spec §13.6): then `origin` is the feed's own
    /// address, and `manifest` is made up here, holding only the feed's title, so a build from before feeds still
    /// reads the file (it would set aside a library with a blyg it can't decode). What a subscription is comes from
    /// this field, never from what's in the manifest. Nil for a blyg; a file saved before this existed has none.
    var feed: FeedSource?
    /// The color this blyg's own Studio gives its public pages, read from its `style.css` (see `PublicTheme`). Nil for
    /// a blyg that isn't a Studio, and for a file saved before this existed.
    var publicTheme: PublicTheme?
    /// For asking whether the blyg's index has changed since it was last read (see `Syncer`). Nil for a plain feed, when a
    /// post the index lists isn't held, and for a file saved before this existed.
    var indexValidator: IndexValidator?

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

/// What a blyg's index is asked with whether it has changed, when every post it listed is held (spec §12.3).
nonisolated struct IndexValidator: Codable, Sendable, Equatable {
    /// The longest an index goes without being read whole.
    static let longest: TimeInterval = 7 * 86_400

    var etag: String
    /// The saved posts it goes with (`SavedBlyg.heldMark`): with any others, "unchanged" would say nothing.
    var held: UInt64
    /// When it's read whole all the same. Three to seven days on, so blygs read together aren't all due together again.
    var readAgain: Date

    /// Nil without an ETag as HTTP writes them, in quotes: a bare `*`, say, would match whatever the file had become.
    init?(of result: FetchResult, held: UInt64, now: Date) {
        guard let etag = result.etag, etag.wholeMatch(of: /(W\/)?"[^"]*"/) != nil else { return nil }
        self.etag = etag
        self.held = held
        readAgain = now.addingTimeInterval(.random(in: Self.longest * 3 / 7...Self.longest))
    }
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
    /// Set only as the row is made, from `document`: `==` counts on that.
    private(set) var styledExcerpt: AttributedString?
    var imageURL: URL?
    /// How many other posts a thread quotes (baked transclusions, §10). They're kept out of `excerpt`.
    var quoteCount = 0
    /// Whether the post has a video clip, which plays on the post page.
    var hasClip = false
    /// An entry of a plain feed (§13.6): a summary and a link, which opens in Safari rather than in the app.
    var isFeed = false
    /// The color of the blyg's own, when its Studio has one: the row's wash in the main feed.
    var tint: BlygTint?
    /// The posts of a thread's burst that Studio lists on the thread's row (Studio's feeds only).
    var partLabels: [String] = []
    /// Where the post is in a connected Studio, when the row is from one of its feeds: what the whole post is asked for by.
    var studioItem: StudioItem?
    /// Set for a post of the owner's own that nobody else can read: it has no page, and nothing can reply to it.
    var notPublic: NotPublic?

    nonisolated struct StudioItem: Sendable, Hashable {
        /// The Studio whose feed it came in.
        var studio: URL
        /// The subscription it came by, or `ReplyQuote.ownSubscription`.
        var subscription: String
        var id: String
    }

    nonisolated enum NotPublic: String, Sendable { case draft, `private` }

    /// Where a feed entry opens: its own page.
    var feedLink: URL? { isFeed ? document.page.flatMap { URL(string: $0) } : nil }

    /// Ids are scoped to their origin (§13.1 rule 7).
    var id: String { origin.absoluteString + "#" + document.id }
}

/// Written by hand to leave out the words of `styledExcerpt`. SwiftUI compares every row of the feed several times
/// each time posts arrive, on the main actor, and comparing styled text was nearly all of what that cost. It can't differ
/// on its own: it's made from the document's HTML alone, and only for a styled row that isn't a feed's, so two rows
/// with the same document that both have one have the same one. Whether there is one is compared, as a blyg's own page
/// has the same posts unstyled. A property added to `TimelineEntry` must be compared here too (`RowEqualityTests`).
nonisolated extension TimelineEntry {
    static func == (a: TimelineEntry, b: TimelineEntry) -> Bool {
        a.origin == b.origin && a.blygTitle == b.blygTitle && a.document == b.document && a.sortDate == b.sortDate
            && a.excerpt == b.excerpt && (a.styledExcerpt == nil) == (b.styledExcerpt == nil) && a.imageURL == b.imageURL
            && a.quoteCount == b.quoteCount && a.hasClip == b.hasClip && a.isFeed == b.isFeed && a.tint == b.tint
            && a.partLabels == b.partLabels && a.studioItem == b.studioItem && a.notPublic == b.notPublic
    }

    /// Which post it is, and its version: enough to tell rows apart, and equal rows always agree on it.
    func hash(into hasher: inout Hasher) {
        hasher.combine(origin)
        hasher.combine(document.id)
        hasher.combine(document.version)
    }
}

nonisolated extension TimelineEntry {
    /// The row for one post. This is the costly part of building a timeline: the post's HTML is read through
    /// for its text and first picture. So it's done only for posts that will be shown.
    /// `styled`: the row also shows the links, inline styles and quotes in the text, which only the main feed does.
    init(blyg: SavedBlyg, document: ItemDocument, sortDate: Date, styled: Bool = false) {
        self.init(origin: blyg.origin, title: blyg.title, isFeed: blyg.isFeed, tint: blyg.publicTheme?.tint,
                  document: document, sortDate: sortDate, styled: styled)
    }

    /// The same row for a post that isn't in a saved blyg: one of Studio's feeds, whose posts come with their blyg's name.
    init(origin: URL, title: String, isFeed: Bool, tint: BlygTint?, document: ItemDocument, sortDate: Date, styled: Bool = false) {
        // Only the author's own words and pictures: quoted posts are someone else's.
        let own = HTMLText.withoutTransclusions(document.contentHTML)
        let row = HTMLText.forRow(own.html)
        let excerpt: String
        var marked: AttributedString?
        if styled && !isFeed {
            let found = HTMLText.excerpt(from: row.html, length: 600)
            excerpt = found.text
            marked = HTMLText.styled(found.text, links: found.links, styles: found.styles)
        } else {
            excerpt = String(HTMLText.plainText(from: row.html).prefix(600))
        }
        self.init(origin: origin, blygTitle: title, document: document, sortDate: sortDate,
                  excerpt: excerpt,
                  styledExcerpt: marked,
                  imageURL: HTMLText.firstImageURL(in: own.html, origin: origin),
                  quoteCount: own.quotes, hasClip: row.hasClip, isFeed: isFeed, tint: tint)
    }

    /// This main feed row as `init(blyg:document:sortDate:styled:)` would make it now, or nil when the post has to be
    /// read again. What's read from a post comes only from its HTML, its blyg's address and whether that is a plain
    /// feed: with those the same it's kept, and the rest (version, date, name, color) is taken anew.
    func updated(blyg: SavedBlyg, document: ItemDocument, sortDate: Date) -> TimelineEntry? {
        guard origin == blyg.origin, isFeed == blyg.isFeed, Self.sameBytes(self.document.contentHTML, document.contentHTML) else { return nil }
        var row = self
        row.blygTitle = blyg.title
        row.document = document
        row.sortDate = sortDate
        row.tint = blyg.publicTheme?.tint
        return row
    }

    /// Stricter than `==`, which takes the two ways to spell an accented letter as equal: in a picture's address they
    /// are two addresses.
    private static func sameBytes(_ a: String, _ b: String) -> Bool { a.utf8.elementsEqual(b.utf8) }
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

    /// Every saved post of this blyg, newest first, for its own page, or only the newest `limit` of them. Unlike the
    /// main feed this has no window, so it builds a row for every post: call it off the main actor. The posts are
    /// sorted before any row is made, so the first screenful costs little however many there are.
    /// `row`: as in `Library.timeline`, tests pass their own to count the rows built.
    func posts(first limit: Int = .max,
               row: (SavedBlyg, ItemDocument, Date) -> TimelineEntry = { TimelineEntry(blyg: $0, document: $1, sortDate: $2) }) -> [TimelineEntry] {
        // The same order as the rows' own ids give; the strings are only made for a tie.
        func id(_ document: ItemDocument) -> String { origin.absoluteString + "#" + document.id }
        return items.values.compactMap { item -> (document: ItemDocument, sortDate: Date)? in
            guard item.isShowable, let document = item.document else { return nil }
            return (document, item.sortDate(of: document))
        }
        .sorted { $0.sortDate != $1.sortDate ? $0.sortDate > $1.sortDate : id($0.document) < id($1.document) }
        .prefix(limit)
        .map { row(self, $0.document, $0.sortDate) }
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
    /// `shown`: the rows this feed was last built with, if any. While blygs arrive one by one the feed is built many
    /// times and almost no post changes, so a post whose HTML is the same isn't read again (`TimelineEntry.updated`).
    /// The rows showing are all that's needed for that: nothing else is kept between builds.
    /// `row` is `TimelineEntry.init(blyg:document:sortDate:styled:)`, styled, in the app; tests pass their own to count the rows built.
    func timeline(now: Date = .now, reusing shown: [TimelineEntry] = [],
                  row: (SavedBlyg, ItemDocument, Date) -> TimelineEntry = { TimelineEntry(blyg: $0, document: $1, sortDate: $2, styled: true) }) -> [TimelineEntry] {
        struct Candidate {
            var blyg: Int
            var document: ItemDocument
            var sortDate: Date
        }
        let cutoff = FeedWindow.cutoff(from: now)
        var candidates: [Candidate] = []
        for (index, blyg) in blygs.enumerated() {
            for item in blyg.items.values where item.versionSeenAt >= cutoff {
                guard item.isShowable, let document = item.document else { continue }
                let sortDate = item.sortDate(of: document)
                if sortDate >= cutoff { candidates.append(Candidate(blyg: index, document: document, sortDate: sortDate)) }
            }
        }
        // The same order as the rows' own ids give (origin, then item id); the strings are only made for a tie.
        func id(_ candidate: Candidate) -> String { blygs[candidate.blyg].origin.absoluteString + "#" + candidate.document.id }
        candidates.sort { $0.sortDate != $1.sortDate ? $0.sortDate > $1.sortDate : id($0) < id($1) }
        let known = Dictionary(shown.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return candidates.prefix(FeedWindow.maxPosts).map {
            let blyg = blygs[$0.blyg]
            return known[id($0)]?.updated(blyg: blyg, document: $0.document, sortDate: $0.sortDate) ?? row(blyg, $0.document, $0.sortDate)
        }
    }
}
