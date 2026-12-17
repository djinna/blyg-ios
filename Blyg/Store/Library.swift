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
    /// The thread of this blyg this post was confirmed to be published with (§13.7), kept so that a later edit of
    /// the thread doesn't release it: a refresh sets it the first time exactly one thread's burst covers the post.
    /// Nil when none was confirmed, and in a file saved before this existed.
    var burstOwner: String?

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

    /// The posts of `blyg` that the thread `document` shows whole, as a fold needs: this blyg's own, showable, quoted
    /// at their current version and in full (never a passage), and not the thread itself. Ids only.
    static func quoted(by document: ItemDocument, in blyg: SavedBlyg) -> [(id: String, part: ItemDocument)] {
        guard document.kind == ItemKind.thread.rawValue else { return [] }
        var seen: Set<String> = []
        var found: [(id: String, part: ItemDocument)] = []
        for quote in document.transclusions where quote.id != document.id && !quote.isPartial && seen.insert(quote.id).inserted {
            if let origin = quote.origin, BlygURL.resolve(origin, against: blyg.origin) != blyg.origin { continue }
            guard let item = blyg.items[quote.id], item.isShowable, let part = item.document, quote.version == part.version else { continue }
            found.append((quote.id, part))
        }
        return found
    }

    /// Of those, the ones first published inside the window up to the thread's version and not changed since (a
    /// later version of a part is an update in its own right). This is the heuristic for a thread version whose earlier
    /// quote lists this phone never saw, so it can only claim a post that no thread has been confirmed to own.
    static func publishedWith(_ document: ItemDocument, in blyg: SavedBlyg) -> [String] {
        guard let published = BlygDate.parse(document.updated) else { return [] }
        let earliest = published.addingTimeInterval(-window)
        return quoted(by: document, in: blyg).compactMap { id, part in
            guard blyg.items[id]?.burstOwner == nil,
                  let created = BlygDate.parse(part.created), created >= earliest, created <= published,
                  let updated = BlygDate.parse(part.updated), updated <= published else { return nil }
            return id
        }
    }

    /// The posts confirmed as the thread `document`'s own that it still shows whole, which an edit of the thread
    /// past the window keeps together.
    static func confirmed(by document: ItemDocument, in blyg: SavedBlyg) -> [String] {
        quoted(by: document, in: blyg).compactMap { id, _ in blyg.items[id]?.burstOwner == document.id ? id : nil }
    }
}

nonisolated extension SavedBlyg {
    /// Records which thread each post was published with, the first time exactly one thread's burst covers it. Run
    /// after a refresh, while the thread version that names the post is the one just seen, and so is inside the window.
    mutating func confirmBursts() {
        var claims: [String: [String]] = [:]
        for item in items.values where item.kind == ItemKind.thread.rawValue {
            guard item.isShowable, let document = item.document else { continue }
            for id in Burst.publishedWith(document, in: self) { claims[id, default: []].append(item.id) }
        }
        for (id, threads) in claims where threads.count == 1 { items[id]?.burstOwner = threads[0] }
    }
}

/// How much of what's saved the main feed shows: a recent window, so the feed has an end and building it
/// doesn't cost more every day. Older posts stay saved, and each blyg's own page lists all of its posts.
nonisolated enum FeedWindow {
    /// Posts from this many days back...
    static let days = 14
    /// ...and no more than this many rows, the newest: a thread and the posts folded into it are one row. Whichever is fewer.
    static let maxPosts = 200

    /// The oldest moment the feed reaches back to, measured from `now`.
    static func cutoff(from now: Date) -> Date { now.addingTimeInterval(-Double(days) * 86_400) }

    /// The line the feed ends with: that this is the end, and how far back it goes.
    /// `shown`: the rows in the feed; `oldest`: the date on the last of them.
    static func endLine(shown: Int, oldest: Date?) -> String {
        if shown == 0 { return "No posts in the last \(days) days." }
        if shown >= maxPosts, let oldest {
            return "You're up to date. These are the newest \(maxPosts) rows, back to \(oldest.formatted(.dateTime.month(.abbreviated).day()))."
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
        var found: [Candidate] = []
        for (index, blyg) in blygs.enumerated() {
            for item in blyg.items.values where item.versionSeenAt >= cutoff {
                guard item.isShowable, let document = item.document else { continue }
                let sortDate = item.sortDate(of: document)
                if sortDate >= cutoff { found.append(Candidate(blyg: index, document: document, sortDate: sortDate)) }
            }
        }
        // The same order as the rows' own ids give (origin, then item id); the strings are only made for a tie.
        func id(_ candidate: Candidate) -> String { blygs[candidate.blyg].origin.absoluteString + "#" + candidate.document.id }
        found.sort { $0.sortDate != $1.sortDate ? $0.sortDate > $1.sortDate : id($0) < id($1) }

        // Fold a thread's burst (§13.7) before the cut, so 36 parts don't use up the window. Only threads in the
        // window are read for what they name; the parts are looked up by id, wherever they sit in time.
        struct Key: Hashable { var blyg: Int; var id: String }
        // A thread folds its confirmed posts, and the unconfirmed ones its version was published with, except any a
        // second thread's burst covers just the same: which came first isn't known, so that post stays on its own.
        var fresh: [(thread: Key, parts: [Key])] = []
        var claims: [Key: Int] = [:]
        for candidate in found where candidate.document.kind == ItemKind.thread.rawValue {
            let parts = Burst.publishedWith(candidate.document, in: blygs[candidate.blyg]).map { Key(blyg: candidate.blyg, id: $0) }
            fresh.append((Key(blyg: candidate.blyg, id: candidate.document.id), parts))
            for part in parts { claims[part, default: 0] += 1 }
        }
        var bursts: [(thread: Key, parts: [Key])] = []
        for (candidate, claimed) in zip(found.filter { $0.document.kind == ItemKind.thread.rawValue }, fresh) {
            let parts = Burst.confirmed(by: candidate.document, in: blygs[candidate.blyg]).map { Key(blyg: candidate.blyg, id: $0) }
                + claimed.parts.filter { claims[$0] == 1 }
            if !parts.isEmpty { bursts.append((claimed.thread, parts)) }
        }
        guard !bursts.isEmpty else {
            return found.prefix(FeedWindow.maxPosts).map { row(blygs[$0.blyg], $0.document, $0.sortDate) }
        }
        // A post that heads a burst of its own is never folded under another, so each burst keeps a row to sit under
        // (and two threads naming each other can't hide both).
        let heads = Set(bursts.map(\.thread))
        for index in bursts.indices { bursts[index].parts.removeAll { heads.contains($0) } }
        var owners: [Key: [Int]] = [:]
        for (index, burst) in bursts.enumerated() { for part in burst.parts { owners[part, default: []].append(index) } }
        var counts: [Key: Int] = [:]
        for burst in bursts where !burst.parts.isEmpty { counts[burst.thread] = burst.parts.count }

        // A part is hidden while a thread that shows it is in the feed. A thread the 200-row cut drops shows nothing,
        // so it lets its parts go, and they take their places in the order: a release can push another thread out,
        // so this runs until every thread with parts hidden is inside the cut (it can only release more, never fewer).
        var released: Set<Int> = []
        var shown: [Candidate] = []
        while true {
            shown = found.filter { candidate in
                !(owners[Key(blyg: candidate.blyg, id: candidate.document.id)] ?? []).contains { !released.contains($0) }
            }
            shown.removeSubrange(min(FeedWindow.maxPosts, shown.count)...)
            let inside = Set(shown.map { Key(blyg: $0.blyg, id: $0.document.id) })
            let dropped = bursts.indices.filter { !released.contains($0) && !bursts[$0].parts.isEmpty && !inside.contains(bursts[$0].thread) }
            if dropped.isEmpty { break }
            released.formUnion(dropped)
        }
        return shown.map { candidate in
            var entry = row(blygs[candidate.blyg], candidate.document, candidate.sortDate)
            entry.burstCount = counts[Key(blyg: candidate.blyg, id: candidate.document.id)] ?? 0
            return entry
        }
    }
}
