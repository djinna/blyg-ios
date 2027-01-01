import Foundation
import Observation
import os

/// What the device reads from while a connected Studio is its source: the Studio's follow list and hoppers, the colors of
/// the blygs in it, and the private feed being read (`StudioFeed`). The Studio keeps the list; nothing here is written
/// back to the device's own.
@Observable
final class StudioReader {
    /// A Studio, the count of its connection's changes, and the session (`endSession`). Whatever was asked over a connection
    /// that has since ended, been replaced or been switched away from is dropped where its answer arrives, so it can't fill in
    /// or bring back another's.
    nonisolated struct Connection: Hashable, Sendable {
        var origin: URL
        var change: Int
        var session: Int
    }

    /// What a request to the Studio needs. It holds the token, so it's made for a request and never for a view to draw from.
    struct Source {
        var connection: Connection
        var origin: URL { connection.origin }
        var title: String
        var client: StudioClient
        var access: StudioAccess
    }

    /// Posts kept for offline reading, per feed opened.
    nonisolated static let savedPosts = 200
    /// Studio's answer to "look for new posts now" comes before it has looked, so the feed is read again this long after.
    @ObservationIgnored var looksAgainAfter: [Duration] = [.seconds(4), .seconds(12)]

    /// The clock and the pause that `StudioFeed.pauseWhileStudioLooks` goes by.
    @ObservationIgnored var now: () -> ContinuousClock.Instant = { .now }
    @ObservationIgnored var wait: (Duration) async -> Void = { try? await Task.sleep(for: $0) }

    /// The connected Studio being read, as the library holds it: no Keychain, so views may ask on every redraw.
    @ObservationIgnored var studio: () -> SavedBlyg? = { nil }
    @ObservationIgnored var connection: () -> Connection? = { nil }
    /// The same with its token, nil when the Keychain doesn't hand it over.
    @ObservationIgnored var source: () -> Source? = { nil }
    @ObservationIgnored var readTheme: @Sendable (URL, PublicTheme?) async -> PublicTheme? = { _, _ in nil }
    /// Called when the Studio has said what it follows, or the app has changed it.
    @ObservationIgnored var onListChanged: () -> Void = {}

    /// The feed in use: nil until a Studio is the source.
    private(set) var feed: StudioFeed?
    private(set) var hoppers: [StudioHopper] = []
    private(set) var subscriptions: [StudioSubscription] = []
    /// When the Studio last said what it follows. The saved list is dated by it.
    private(set) var listRead: Date?
    /// The Studio has answered with its list since it became the source. Until then `subscriptions` is the saved copy, or empty.
    private(set) var listIsCurrent = false
    @ObservationIgnored private var themes: [URL: PublicTheme] = [:]
    @ObservationIgnored private var themesUnderWay: Set<URL> = []
    @ObservationIgnored private var lookingAgain: Task<Void, Never>?
    /// Blygs' pages pulled since the later reads were last done. A later pull or follow restarts the wait, and must not drop them.
    @ObservationIgnored private let pagesToReadAgain = NSHashTable<StudioFeed>.weakObjects()
    /// The feed in use and any beside it (`separateFeed`), for as long as something shows them.
    @ObservationIgnored private let feeds = NSHashTable<StudioFeed>.weakObjects()
    /// The public blyg posts in hand from any of the Studio's feeds, so a link to one opens here whichever feed is showing.
    @ObservationIgnored private var posts: [TimelineEntry.StudioItem: ReadingEntry] = [:]
    @ObservationIgnored let cache: ReadingCache

    init(cache: ReadingCache = ReadingCache()) { self.cache = cache }

    var lens: ReadingLens { feed?.lens ?? .feed }

    /// Studio's own name for a feed.
    func title(of lens: ReadingLens) -> String {
        switch lens {
        case .hopper(let id): hoppers.first { $0.id == id }?.name ?? "Hopper"
        case .subscription(let id): subscriptions.first { $0.id == id }?.title ?? "Posts"
        default: lens.title ?? "Feed"
        }
    }

    /// Opens the Studio's feed unless it's open already, and closes the one of a Studio that is no longer the source.
    func openIfNeeded() async {
        guard let connection = connection() else { return close() }
        if feed?.connection != connection { await show(.feed) }
    }

    /// Opens a feed: what's saved of it shows at once, then the newest.
    func show(_ lens: ReadingLens) async {
        guard let connection = connection() else { return close() }
        if feed?.connection != connection { close() }
        let opened = StudioFeed(lens: lens, connection: connection, reader: self)
        feeds.add(opened)
        feed = opened
        await opened.open()
    }

    func isCurrent(_ source: Source) -> Bool { connection() == source.connection }

    /// Counts the sessions: the same Studio picked again after another starts a new one, though its connection never changed.
    private(set) var session = 0

    /// Lets go of all that was read, and of every answer still on its way. For `reconsiderSource` alone.
    func endSession() {
        session += 1
        close()
    }

    private func close() {
        feed = nil
        hoppers = []; subscriptions = []; listRead = nil; listIsCurrent = false
        themes = [:]; themesUnderWay = []; posts = [:]; changed = [:]; letGo = [:]
        lookingAgain?.cancel()
        pagesToReadAgain.removeAllObjects()
    }

    /// A feed beside the one in use: one blyg's own posts, for its page.
    func separateFeed(_ lens: ReadingLens) -> StudioFeed? {
        connection().map { connection in
            let opened = StudioFeed(lens: lens, connection: connection, reader: self)
            feeds.add(opened)
            return opened
        }
    }

    /// Pull to refresh, on the feed in use or on `page`, a blyg's own page: asks Studio to look for new posts now when the
    /// token may (it waits for its own schedule otherwise), then reads that feed again, and once more when Studio has had
    /// time to look.
    func refresh(_ page: StudioFeed? = nil) async {
        guard let pulled = page ?? feed else { return await openIfNeeded() }
        if let source = source(), source.connection == pulled.connection, source.access.canPoll,
           (try? await source.client.pollAllSubscriptions()) != nil { lookAgainSoon(page, in: source.connection) }
        await pulled.read()
    }

    /// Studio looks in everything it follows, so the feed in use is read again too, after a page's pull as after its own.
    /// `asked` is the session the pull or follow began in: its callers have awaited since, and one that has ended must leave
    /// the next session's wait and pages as they are.
    private func lookAgainSoon(_ page: StudioFeed?, in asked: Connection) {
        guard connection() == asked else { return }
        if let page { pagesToReadAgain.add(page) }
        lookingAgain?.cancel()
        lookingAgain = Task { [weak self, looksAgainAfter] in
            for wait in looksAgainAfter {
                try? await Task.sleep(for: wait)
                guard let self else { return }
                for shown in pagesToReadAgain.allObjects + [feed].compactMap(\.self) {
                    // Checked before each read, as one can end the session while another is under way.
                    guard !Task.isCancelled, connection() == asked, shown.connection == asked else { return }
                    await shown.read()
                }
            }
            if !Task.isCancelled { self?.pagesToReadAgain.removeAllObjects() }
        }
    }

    /// Returns once the later reads that a refresh or a new follow asked for are done.
    func lookedAgain() async { await lookingAgain?.value }

    // MARK: The Studio's lists

    /// Numbers each question to the Studio and each change to its follow list in the order they happened. An answer can arrive
    /// after a later change, and mustn't undo it.
    @ObservationIgnored private var count = 0
    func next() -> Int { count += 1; return count }
    /// The question that the list in use answers.
    @ObservationIgnored private var listAsked = 0
    /// The follows made and let go (nil) through this app, by subscription.
    @ObservationIgnored private var changed: [String: (at: Int, to: StudioSubscription?)] = [:]
    /// When each subscription no longer on the list left it, here or on another device.
    @ObservationIgnored private var letGo: [String: Int] = [:]

    /// What was saved of the Studio, taken where nothing newer has been read.
    func adopt(_ kept: ReadingCache.Kept, over connection: Connection) {
        guard self.connection() == connection else { return }
        if hoppers.isEmpty { hoppers = kept.hoppers }
        if !listIsCurrent, subscriptions.isEmpty { subscriptions = kept.subscriptions; listRead = kept.listRead }
        themes.merge(kept.themes) { read, _ in read }
        for lens in kept.lenses.values { hold(lens.entries.filter { posts[Self.item($0, in: connection.origin)] == nil }) }
    }

    /// Reads the hoppers and the follow list, each kept as it was if Studio doesn't answer.
    func readLists(_ source: Source) async {
        let asked = next()
        async let hoppersRead = try? source.client.listHoppers()
        async let subscriptionsRead = try? Self.subscriptions(of: source.client)
        let (hoppers, subscriptions) = await (hoppersRead, subscriptionsRead)
        guard isCurrent(source) else { return }
        if let hoppers, hoppers != self.hoppers {
            self.hoppers = hoppers
            cache.update(source.origin) { $0.hoppers = hoppers }
        }
        if let subscriptions { await take(subscriptions, asked: asked, from: source) }
    }

    /// Reads the follow list alone, over `pinned` when given. Throws when Studio can't be asked, or refuses.
    func readSubscriptions(_ pinned: Source? = nil) async throws {
        guard let source = pinned ?? source() else { throw Self.noToken }
        let asked = next()
        await take(try await Self.subscriptions(of: source.client), asked: asked, from: source)
    }

    @concurrent nonisolated static func subscriptions(of client: StudioClient) async throws -> [StudioSubscription] {
        try await client.listSubscriptions()
    }

    private func take(_ answer: [StudioSubscription], asked: Int, from source: Source) async {
        guard isCurrent(source), asked > listAsked else { return }
        listAsked = asked
        var list = answer
        for (id, change) in changed where change.at > asked {
            list.removeAll { $0.id == id }
            if let followed = change.to { list.append(followed) }
        }
        listRead = .now
        listIsCurrent = true
        await use(list, of: source.origin)
    }

    /// A follow Studio has just made, taken without waiting for the next read. Studio fetches its posts after answering.
    func noteFollowed(_ subscription: StudioSubscription, fetchingPosts: Bool, by source: Source) async {
        guard isCurrent(source) else { return }
        if let id = subscription.id { changed[id] = (next(), subscription) }
        await use(subscriptions.filter { $0.id != subscription.id } + [subscription], of: source.origin)
        if fetchingPosts { lookAgainSoon(nil, in: source.connection) }
    }

    func noteUnfollowed(id: String, by source: Source) async {
        guard isCurrent(source) else { return }
        changed[id] = (next(), nil)
        await use(subscriptions.filter { $0.id != id }, of: source.origin, without: [id])
    }

    /// The one way the list changes, so a blyg let go here or on another device is let go the same: its posts leave every feed
    /// open and every one saved. Studio decides what a later read holds.
    private func use(_ list: [StudioSubscription], of origin: URL, without: Set<String> = []) async {
        let ids = Set(list.compactMap(\.id))
        let gone = without.union(subscriptions.compactMap(\.id)).subtracting(ids)
        let now = next()
        for id in ids { letGo[id] = nil }
        for id in gone { letGo[id] = now }
        if !gone.isEmpty { posts = posts.filter { !gone.contains($0.key.subscription) } }
        let isNew = list != subscriptions
        if isNew { subscriptions = list }
        // With no list read or saved yet, this one holds only what was followed just now: nothing to save as Studio's.
        if let listRead {
            cache.update(origin) { kept in
                let gone = gone.union(kept.subscriptions.compactMap(\.id)).subtracting(ids)
                kept.subscriptions = list
                kept.listRead = listRead
                guard !gone.isEmpty else { return }
                for lens in kept.lenses.keys { kept.lenses[lens]?.entries.removeAll { gone.contains($0.imported?.subscriptionId ?? "") } }
                for id in gone { kept.lenses[ReadingLens.subscription(id: id).storageKey] = nil }
            }
        }
        onListChanged()
        guard isNew || !gone.isEmpty else { return }
        for feed in feeds.allObjects { await feed.listChanged(letGo: gone) }
    }

    /// The entries of a page asked for at `asked`, less those of a blyg let go since.
    func stillFollowed(_ entries: [ReadingEntry], asked: Int) -> [ReadingEntry] {
        entries.filter { entry in entry.imported.flatMap { letGo[$0.subscriptionId] }.map { $0 < asked } ?? true }
    }

    // MARK: Posts in hand

    private static func item(_ entry: ReadingEntry, in studio: URL) -> TimelineEntry.StudioItem {
        .init(studio: studio, subscription: entry.imported?.subscriptionId ?? ReplyQuote.ownSubscription,
              id: entry.imported?.remoteId ?? entry.own?.id ?? "")
    }

    func hold(_ entries: [ReadingEntry]) {
        guard let studio = connection()?.origin else { return }
        for entry in entries where !entry.l0 && entry.isPublic { posts[Self.item(entry, in: studio)] = entry }
    }

    /// The post `id` of the blyg at `origin`, when one of the Studio's feeds has brought it.
    func post(_ id: String, of origin: URL) -> TimelineEntry? {
        guard let studio = studio() else { return nil }
        let names = StudioRows.Names(studio: studio, subscriptions: subscriptions)
        return posts.lazy.filter { $0.key.id == id }.compactMap { StudioRows.row($0.value, names: names) }.first { $0.origin == origin }
    }

    // MARK: The blygs' own colors

    func tint(of origin: URL) -> BlygTint? { themes[origin]?.tint }

    /// Reads each blyg's own color from its site, at most once a day and a few at a time. Nothing waits for it.
    func readThemes(of origins: Set<URL>) {
        guard let connection = connection() else { return }
        let due = origins.subtracting(themesUnderWay).filter { themes[$0]?.isDue(now: .now) ?? true }
        guard !due.isEmpty else { return }
        themesUnderWay.formUnion(due)
        themeReads = Task { [known = themes, readTheme] in
            var found: [URL: PublicTheme] = [:]
            await withTaskGroup(of: (URL, PublicTheme?).self) { group in
                var waiting = due.sorted { $0.absoluteString < $1.absoluteString }[...]
                func next() {
                    guard let origin = waiting.popFirst() else { return }
                    group.addTask { (origin, await readTheme(origin, known[origin])) }
                }
                for _ in 0..<4 { next() }
                for await (origin, theme) in group { found[origin] = theme; next() }
            }
            guard self.connection() == connection else { return }
            themesUnderWay.subtract(due)
            themes.merge(found) { _, new in new }
            cache.update(connection.origin) { [found] in $0.themes.merge(found) { _, new in new } }
            await feed?.rebuild()
        }
    }

    @ObservationIgnored private var themeReads: Task<Void, Never>?
    /// Returns once the last color reads asked for are in the rows.
    func themesSettled() async { await themeReads?.value }

    // MARK: Words

    /// Where a subscription is read: a blyg's own address, a plain feed's feed address.
    static func address(of subscription: StudioSubscription) -> URL? {
        address(kind: subscription.kind, origin: subscription.origin, feed: subscription.feedUrl)
    }

    static func address(of found: SubscriptionPreview) -> URL? { address(kind: found.kind, origin: found.origin, feed: found.feedUrl) }

    private static func address(kind: String, origin: String?, feed: String?) -> URL? {
        switch kind {
        case "blyg": origin.flatMap { BlygURL.candidateOrigin(from: $0) ?? URL(string: $0) }
        default: (feed ?? origin).flatMap(FeedURL.normalized(from:))
        }
    }

    static func name(of subscription: StudioSubscription) -> String {
        let title = subscription.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return title.isEmpty ? (address(of: subscription)?.host() ?? "Untitled") : title
    }

    /// The Keychain holds no token for a Studio that is connected, as on a phone that hasn't been unlocked since it started.
    static let noToken = StudioError(status: 0, code: "no-token", message: "This phone's Keychain didn't give Blyglet your Studio's token. Unlock the phone and try again, or connect again.")

    static func describe(_ error: Error) -> String {
        guard let error = error as? StudioError else { return "Couldn't reach your Studio. \(error.localizedDescription)" }
        if error.code == SignInKeeper.ended { return error.message }
        switch error.status {
        case 401: return "Your Studio didn't accept this token. It may have ended: connect again with a new one."
        case 403: return "This token can't read your Studio's feeds."
        default: return error.message
        }
    }
}

/// One of Studio's private feeds as the app shows it: read from the top a page at a time, the first 200 posts without
/// being asked so that they can be saved, and the rest as scrolling reaches them.
@Observable
final class StudioFeed {
    let lens: ReadingLens
    let connection: StudioReader.Connection
    var studio: URL { connection.origin }
    private(set) var rows: [TimelineEntry] = []
    private(set) var loading = true
    /// Why the last read from the top failed. The rows already here stay.
    private(set) var failure: String?
    /// Why the posts after the last row couldn't be read.
    private(set) var moreFailure: String?
    private(set) var updated: Date?
    /// Where the next page starts, nil once the last has been read.
    private(set) var cursor: String?
    var hasMore: Bool { cursor != nil }

    /// The entries read from the top since the feed was last read again, in Studio's order.
    @ObservationIgnored private var read: [ReadingEntry] = []
    /// What was showing when that read began, or was saved: it stays below `read` until the read has caught up with it.
    @ObservationIgnored private var held: [ReadingEntry] = []
    /// The first page's validator.
    @ObservationIgnored private var etag: String?
    /// Counts the reads from the top, so a page on its way for an earlier one isn't added to a later one.
    @ObservationIgnored private var sequence = 0
    /// When scrolling began to find the cursor expired time after time, and when the feed was last read again for it.
    @ObservationIgnored private var expiring: (since: ContinuousClock.Instant, last: ContinuousClock.Instant)?
    @ObservationIgnored private weak var reader: StudioReader?

    init(lens: ReadingLens, connection: StudioReader.Connection, reader: StudioReader) {
        self.lens = lens; self.connection = connection; self.reader = reader
    }

    private var shown: [ReadingEntry] {
        guard !held.isEmpty else { return read }
        let keys = Set(read.map(\.key))
        return read + held.filter { !keys.contains($0.key) }
    }

    func open() async {
        guard let reader else { return }
        let kept = await reader.cache.kept(for: studio)
        reader.adopt(kept, over: connection)
        if let saved = kept.lenses[lens.storageKey] {
            held = saved.entries
            updated = saved.saved
            await rebuild()
        }
        await read()
    }

    /// Reads the feed from its top, as far as is saved for reading offline. What was showing beyond that stays below it, to be
    /// read again as scrolling reaches it.
    func read() async {
        guard let reader, reader.connection() == connection else { return }
        guard let source = reader.source() else {
            sequence += 1
            loading = false
            moreFailure = nil
            failure = StudioReader.noToken.message
            return
        }
        async let lists: Void = reader.readLists(source)
        let answered = await readPages(from: source, reader)
        await lists
        guard answered, reader.isCurrent(source) else { return }
        reader.readThemes(of: Set(rows.filter { !$0.isFeed }.map(\.origin)))
    }

    /// Whether the first page was answered, and still wanted.
    private func readPages(from source: StudioReader.Source, _ reader: StudioReader) async -> Bool {
        sequence += 1
        let mine = sequence
        loading = true
        moreFailure = nil
        defer { if mine == sequence { loading = false } }
        var answered = false
        do {
            let asked = reader.next()
            let first = try await source.client.listReading(lens, etag: read.isEmpty ? nil : etag)
            guard mine == sequence, reader.isCurrent(source) else { return false }
            if let first { start(with: first, asked: asked) }
            answered = true
            updated = .now
            failure = nil
            await rebuild()
            try await fill(from: source, reader, sequence: mine)
        } catch let error as StudioError where error.code == "cursor-expired" && !shown.isEmpty && hasMore {
            // Changed again while it was read, or twice while Studio put the first page together: it's looking for new posts,
            // and each blyg it finishes counts as a change. Nothing is wrong. What was read shows above what was showing, and
            // scrolling to the end reads on. With no cursor to read on from, as when a saved feed's first page never came, the
            // posts would stay old and nothing would say so: that's a failure like any other.
            guard mine == sequence, reader.isCurrent(source) else { return false }
            failure = nil
            await rebuild()
        } catch {
            guard mine == sequence, reader.isCurrent(source) else { return false }
            failure = StudioReader.describe(error)
        }
        guard answered, mine == sequence, reader.isCurrent(source) else { return false }
        save()
        return true
    }

    private func fill(from source: StudioReader.Source, _ reader: StudioReader, sequence mine: Int) async throws {
        var startedAgain = false
        while let next = cursor, read.count < StudioReader.savedPosts {
            var asked = reader.next()
            let page: ReadingPage?
            do {
                page = try await source.client.listReading(lens, cursor: next)
            } catch let error as StudioError where error.status == 409 && !startedAgain {
                // The feed changed under the pages: Studio has dropped the sequence this cursor belongs to.
                startedAgain = true
                asked = reader.next()
                page = try await source.client.listReading(lens)
                guard mine == sequence, reader.isCurrent(source), let page else { return }
                start(with: page, asked: asked)
                continue
            }
            guard mine == sequence, reader.isCurrent(source), let page else { return }
            append(page, after: next, asked: asked)
            await rebuild()
        }
        guard mine == sequence, !held.isEmpty else { return }
        // Nothing read again was showing before: what was is further down than anyone could tell from here.
        if !dropReadAgain() { held = [] }
        await rebuild()
    }

    private func start(with page: ReadingPage, asked: Int) {
        held = shown
        read = []
        cursor = page.nextCursor
        take(page, asked: asked)
        // Its validator answers for the whole page: with a post left out of it, the page has to come again.
        etag = read.count == page.entries.count ? page.etag : nil
    }

    private func append(_ page: ReadingPage, after cursor: String, asked: Int) {
        self.cursor = page.nextCursor == cursor ? nil : page.nextCursor
        take(page, asked: asked)
    }

    private func take(_ page: ReadingPage, asked: Int) {
        let keys = Set(read.map(\.key))
        let new = (reader?.stillFollowed(page.entries, asked: asked) ?? page.entries).filter { !keys.contains($0.key) }
        read += new
        reader?.hold(new)
    }

    /// Lets go of what was showing as far down as the feed has been read again: a post that has left the feed goes once its
    /// place has been read. False when nothing read again is among it.
    private func dropReadAgain() -> Bool {
        guard cursor != nil else { held = []; return true }
        let places = Dictionary(held.enumerated().map { ($1.key, $0) }, uniquingKeysWith: { first, _ in first })
        guard let reached = read.reversed().lazy.compactMap({ places[$0.key] }).first else { return false }
        held.removeFirst(reached + 1)
        return true
    }

    /// The posts after the last one read, when scrolling reaches the end.
    func loadMore() async {
        guard !loading, let next = cursor else { return }
        guard let reader, reader.connection() == connection else { return }
        guard let source = reader.source() else { return moreFailure = StudioReader.noToken.message }
        let mine = sequence
        loading = true
        moreFailure = nil
        defer { if mine == sequence { loading = false } }
        do {
            let asked = reader.next()
            let page = try await source.client.listReading(lens, cursor: next)
            guard mine == sequence, reader.isCurrent(source) else { return }
            if let page {
                append(page, after: next, asked: asked)
                _ = dropReadAgain()
            }
            await rebuild()
        } catch let error as StudioError where error.status == 409 {
            await pauseWhileStudioLooks()
            guard mine == sequence, reader.isCurrent(source) else { return }
            await read()
            expiring?.last = reader.now()
        } catch {
            guard mine == sequence, reader.isCurrent(source) else { return }
            moreFailure = StudioReader.describe(error)
        }
    }

    /// While Studio looks for new posts, each blyg it finishes expires the cursor, and with many blygs every read is cut off
    /// until it's done. The feed is read again at once for the first three seconds of that. From then on each time waits a
    /// tenth of how long it has gone on, a second at most: less asked of Studio, which answers 600 requests a minute, for
    /// little added to the wait.
    private func pauseWhileStudioLooks() async {
        guard let reader else { return }
        let now = reader.now()
        guard let run = expiring, now - run.last < .seconds(5) else { return expiring = (now, now) }
        let soFar = now - run.since
        if soFar > .seconds(3) { await reader.wait(min(soFar / 10, .seconds(1))) }
    }

    /// Takes the Studio's new list: its names, and without the posts of what it has let go.
    func listChanged(letGo gone: Set<String>) async {
        if !gone.isEmpty {
            read.removeAll { gone.contains($0.imported?.subscriptionId ?? "") }
            held.removeAll { gone.contains($0.imported?.subscriptionId ?? "") }
            etag = nil // followed again, the page could be the one it stands for, which now lacks these posts here
        }
        await rebuild()
    }

    private func save() {
        let kept = Array(shown.filter(\.isPublic).prefix(StudioReader.savedPosts))
        guard let updated else { return }
        let key = lens.storageKey
        reader?.cache.update(studio) { $0.lenses[key] = .init(entries: kept, saved: updated) }
    }

    // MARK: Rows

    @ObservationIgnored private var building: Task<Void, Never>?
    @ObservationIgnored private var stale = false
    @ObservationIgnored private var built = StudioRows.Built()

    /// Makes the rows again, off the main actor: each post's HTML is read through for its text and first picture.
    /// Returns once rows with everything known now are showing.
    func rebuild() async {
        stale = true
        if building == nil {
            building = Task {
                while stale, let reader, let studio = reader.studio(), reader.connection() == connection {
                    stale = false
                    let names = StudioRows.Names(studio: studio, subscriptions: reader.subscriptions)
                    let shown = shown
                    let tints = Dictionary(uniqueKeysWithValues: Set(names.blygs.values.map(\.address) + [studio.origin]).compactMap { origin in
                        reader.tint(of: origin).map { (origin, $0) }
                    })
                    let result = await StudioRows.make(shown, names: names, tints: tints, reusing: built, showing: rows)
                    built = result.built
                    if let new = result.rows { rows = new }
                }
                building = nil
            }
        }
        await building?.value
    }
}

/// Makes a feed's rows from Studio's entries.
nonisolated enum StudioRows {
    /// Who the entries are from.
    struct Names: Sendable, Equatable {
        struct Blyg: Sendable, Equatable {
            var address: URL
            var title: String
        }
        var own: Blyg
        /// By subscription id.
        var blygs: [String: Blyg]

        init(own: Blyg, blygs: [String: Blyg]) { self.own = own; self.blygs = blygs }

        @MainActor init(studio: SavedBlyg, subscriptions: [StudioSubscription]) {
            own = Blyg(address: studio.origin, title: studio.title)
            blygs = [:]
            for subscription in subscriptions {
                guard let id = subscription.id, let address = StudioReader.address(of: subscription) else { continue }
                blygs[id] = Blyg(address: address, title: StudioReader.name(of: subscription))
            }
        }

        /// All that one entry's row is made from: a row needs making again only when these change. `row` sees nothing else of
        /// the list, so a name it comes to need has to be added here, and is then compared too.
        struct Used: Equatable {
            var own: Blyg
            var from: Blyg?
            /// The name of the blyg it answers.
            var answered: String?
        }

        func used(by entry: ReadingEntry) -> Used {
            Used(own: own, from: entry.imported.flatMap { blygs[$0.subscriptionId] },
                 answered: entry.inResponseTo?.sub.flatMap { $0 == ReplyQuote.ownSubscription ? own.title : blygs[$0]?.title })
        }
    }

    /// The rows with what they were made from, so reading the feed again, or following one more blyg, makes only those whose
    /// entry or names changed.
    struct Built: Sendable {
        var names: Names?
        var rows: [String: (entry: ReadingEntry, row: TimelineEntry?)] = [:]
    }

    /// `rows` is nil when they are the ones `showing`.
    @concurrent static func make(_ entries: [ReadingEntry], names: Names, tints: [URL: BlygTint], reusing: Built,
                                 showing: [TimelineEntry]) async -> (rows: [TimelineEntry]?, built: Built) {
        let made = reusing.names == names ? reusing.rows
            : reusing.rows.filter { reusing.names?.used(by: $0.value.entry) == names.used(by: $0.value.entry) }
        var built = Built(names: names)
        var rows: [TimelineEntry] = []
        for entry in entries where built.rows[entry.key] == nil {
            let known = made[entry.key].flatMap { $0.entry == entry ? $0 : nil } ?? (entry: entry, row: row(entry, names: names))
            built.rows[entry.key] = known
            guard var row = known.row else { continue }
            row.tint = row.isFeed ? nil : tints[row.origin]
            rows.append(row)
        }
        return (rows == showing ? nil : rows, built)
    }

    static func row(_ entry: ReadingEntry, names: Names) -> TimelineEntry? {
        let names = names.used(by: entry)
        guard !entry.withdrawn, let date = FeedDate.parse(entry.displayAt) else { return nil }
        let from: Names.Blyg, id: String, item: TimelineEntry.StudioItem, version: Int
        if let imported = entry.imported {
            let known = names.from
            let title = imported.subscriptionTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            // A post of a blyg the list doesn't name, as when it was let go a moment ago: its page still says where it's from.
            let page = imported.sourceUrl.flatMap { text in
                URL(string: text).flatMap { LinkedPosts.itemPage($0)?.0 } ?? BlygURL.candidateOrigin(from: text)
            }
            let address = known?.address ?? page ?? names.own.address
            from = Names.Blyg(address: address, title: title.isEmpty ? known?.title ?? address.host() ?? address.absoluteString : title)
            id = imported.remoteId
            item = .init(studio: names.own.address, subscription: imported.subscriptionId, id: id)
            version = imported.version
        } else if let own = entry.own {
            from = names.own
            id = own.id
            item = .init(studio: names.own.address, subscription: ReplyQuote.ownSubscription, id: id)
            version = 0 // Studio doesn't say which version its owner's own entry is: `LibraryModel.fullDocument` asks
        } else {
            return nil
        }
        let answered = entry.inResponseTo.flatMap { $0.stub(source: names.answered) }
        let document = ItemDocument(id: id, kind: entry.kind, version: version, created: entry.displayAt, updated: entry.displayAt,
                                    origin: from.address.absoluteString, page: entry.imported?.sourceUrl, contentHTML: entry.contentHtml,
                                    stubOf: answered)
        var row = TimelineEntry(origin: from.address, title: from.title, isFeed: entry.l0, tint: nil, document: document, sortDate: date, styled: true)
        row.partLabels = entry.parts.map(\.label)
        row.studioItem = item
        row.notPublic = entry.own?.draft == true ? .draft : entry.isPrivate ? .private : nil
        return row
    }
}

/// What's kept of each Studio for reading without a network, in a file of its own beside the library. Changes are written in
/// the order they were asked for, off the main actor.
final class ReadingCache {
    nonisolated struct Kept: Codable, Sendable {
        var subscriptions: [StudioSubscription] = []
        var listRead: Date?
        var hoppers: [StudioHopper] = []
        /// The first posts of each feed opened, by `ReadingLens.storageKey`.
        var lenses: [String: Lens] = [:]
        var themes: [URL: PublicTheme] = [:]
    }

    nonisolated struct Lens: Codable, Sendable {
        var entries: [ReadingEntry]
        var saved: Date
    }

    private let file: KeptFile
    private var last: Task<Void, Never>?

    /// `directory` nil keeps nothing on disk (tests, and screenshots).
    init(directory: URL? = nil) { file = KeptFile(url: directory?.appending(path: "studio-reading.json")) }

    func kept(for studio: URL) async -> Kept {
        await last?.value
        return await file.studios[studio.absoluteString] ?? Kept()
    }

    func update(_ studio: URL, _ change: @escaping @Sendable (inout Kept) -> Void) {
        enqueue { studios in change(&studios[studio.absoluteString, default: Kept()]) }
    }

    /// Forgets what was kept from one Studio, when it's disconnected.
    func forget(studio: URL) { enqueue { $0[studio.absoluteString] = nil } }

    /// Returns once every change asked for so far is on disk.
    func written() async { await last?.value }

    private func enqueue(_ change: @escaping @Sendable (inout [String: Kept]) -> Void) {
        last = Task { [last, file] in
            await last?.value
            await file.change(change)
        }
    }
}

private actor KeptFile {
    private let url: URL?
    private var loaded: [String: ReadingCache.Kept]?

    init(url: URL?) { self.url = url }

    var studios: [String: ReadingCache.Kept] {
        if let loaded { return loaded }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let read = url.flatMap { try? Data(contentsOf: $0) }.flatMap { try? decoder.decode([String: ReadingCache.Kept].self, from: $0) } ?? [:]
        loaded = read
        return read
    }

    func change(_ change: @Sendable (inout [String: ReadingCache.Kept]) -> Void) {
        var changed = studios
        change(&changed)
        loaded = changed
        guard let url else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try encoder.encode(changed).write(to: url, options: .atomic)
        } catch {
            Log.store.error("couldn't save the Studio's feeds: \(error.localizedDescription, privacy: .public)")
        }
    }
}
