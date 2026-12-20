import Foundation
import Observation
import os

/// What the device reads from while a connected Studio is its source: the Studio's follow list and hoppers, the colors of
/// the blygs in it, and the private feed being read (`StudioFeed`). The Studio keeps the list; nothing here is written
/// back to the device's own.
@Observable
final class StudioReader {
    /// What a request to the Studio needs. It holds the token, so it's made for a request and never for a view to draw from.
    struct Source {
        var origin: URL
        var title: String
        var client: StudioClient
        var access: StudioAccess
    }

    /// Posts kept for offline reading, per feed opened.
    nonisolated static let savedPosts = 200
    /// Studio's answer to "look for new posts now" comes before it has looked, so the feed is read again this long after.
    @ObservationIgnored var looksAgainAfter: [Duration] = [.seconds(4), .seconds(12)]

    /// The connected Studio being read, as the library holds it: no Keychain, so views may ask on every redraw.
    @ObservationIgnored var studio: () -> SavedBlyg? = { nil }
    /// The same with its token, nil when the Keychain doesn't hand it over.
    @ObservationIgnored var source: () -> Source? = { nil }
    @ObservationIgnored var readTheme: @Sendable (URL, PublicTheme?) async -> PublicTheme? = { _, _ in nil }
    /// Called when the Studio has said what it follows, or the app has changed it.
    @ObservationIgnored var onListRead: () -> Void = {}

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
        guard let studio = studio() else { return close() }
        if feed?.studio != studio.origin { await show(.feed) }
    }

    /// Opens a feed: what's saved of it shows at once, then the newest.
    func show(_ lens: ReadingLens) async {
        guard let studio = studio() else { return close() }
        if feed?.studio != studio.origin { close() }
        let opened = StudioFeed(lens: lens, studio: studio.origin, reader: self)
        feed = opened
        await opened.open()
    }

    private func close() {
        feed = nil
        hoppers = []; subscriptions = []; listRead = nil; listIsCurrent = false
        themes = [:]
        lookingAgain?.cancel()
    }

    /// A feed beside the one in use: one blyg's own posts, for its page.
    func separateFeed(_ lens: ReadingLens) -> StudioFeed? {
        studio().map { StudioFeed(lens: lens, studio: $0.origin, reader: self) }
    }

    /// Pull to refresh: asks Studio to look for new posts now when the token may (it waits for its own schedule
    /// otherwise), then reads the feed again, and once more when Studio has had time to look.
    func refresh() async {
        guard let feed else { return await openIfNeeded() }
        if let source = source(), source.access.canPoll, (try? await source.client.pollAllSubscriptions()) != nil { lookAgainSoon() }
        await feed.read()
    }

    private func lookAgainSoon() {
        lookingAgain?.cancel()
        lookingAgain = Task { [weak self, looksAgainAfter] in
            for wait in looksAgainAfter {
                try? await Task.sleep(for: wait)
                guard !Task.isCancelled, let self, let feed else { return }
                await feed.read()
            }
        }
    }

    /// Returns once the later reads that a refresh or a new follow asked for are done.
    func lookedAgain() async { await lookingAgain?.value }

    // MARK: The Studio's lists

    /// What was saved of the Studio, taken where nothing newer has been read.
    func adopt(_ kept: ReadingCache.Kept, of origin: URL) {
        guard feed?.studio == origin else { return }
        if hoppers.isEmpty { hoppers = kept.hoppers }
        if !listIsCurrent, subscriptions.isEmpty { subscriptions = kept.subscriptions; listRead = kept.listRead }
        themes.merge(kept.themes) { read, _ in read }
    }

    /// Reads the hoppers and the follow list, each kept as it was if Studio doesn't answer.
    func readLists(_ source: Source) async {
        async let hoppersRead = try? source.client.listHoppers()
        async let subscriptionsRead = try? Self.subscriptions(of: source.client)
        let (hoppers, subscriptions) = await (hoppersRead, subscriptionsRead)
        guard studio()?.origin == source.origin else { return }
        if let hoppers, hoppers != self.hoppers {
            self.hoppers = hoppers
            cache.update(source.origin) { $0.hoppers = hoppers }
        }
        if let subscriptions { take(subscriptions, from: source.origin) }
    }

    /// Reads the follow list alone. Throws when Studio can't be asked, or refuses.
    func readSubscriptions() async throws {
        guard let source = source() else { throw Self.noToken }
        let found = try await Self.subscriptions(of: source.client)
        guard studio()?.origin == source.origin else { return }
        take(found, from: source.origin)
        await feed?.rebuild()
    }

    @concurrent nonisolated static func subscriptions(of client: StudioClient) async throws -> [StudioSubscription] {
        try await client.listSubscriptions()
    }

    private func take(_ found: [StudioSubscription], from origin: URL) {
        let now = Date.now
        listRead = now
        listIsCurrent = true
        if found != subscriptions { subscriptions = found }
        cache.update(origin) { $0.subscriptions = found; $0.listRead = now }
        onListRead()
    }

    /// A follow Studio has just made, taken without waiting for the next read. Studio fetches its posts after answering.
    func noteFollowed(_ subscription: StudioSubscription, fetchingPosts: Bool) {
        subscriptions.removeAll { $0.id == subscription.id }
        subscriptions.append(subscription)
        onListRead()
        if fetchingPosts { lookAgainSoon() }
    }

    func noteUnfollowed(id: String) async {
        guard let origin = studio()?.origin else { return }
        subscriptions.removeAll { $0.id == id }
        let left = subscriptions
        cache.update(origin) { kept in
            kept.subscriptions = left
            for lens in kept.lenses.keys { kept.lenses[lens]?.entries.removeAll { $0.imported?.subscriptionId == id } }
            kept.lenses[ReadingLens.subscription(id: id).storageKey] = nil
        }
        onListRead()
        await feed?.drop(subscription: id)
    }

    // MARK: The blygs' own colors

    func tint(of origin: URL) -> BlygTint? { themes[origin]?.tint }

    /// Reads each blyg's own color from its site, at most once a day and a few at a time. Nothing waits for it.
    func readThemes(of origins: Set<URL>) {
        guard let studio = studio()?.origin else { return }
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
            themesUnderWay.subtract(due)
            guard self.studio()?.origin == studio else { return }
            themes.merge(found) { _, new in new }
            cache.update(studio) { [found] in $0.themes.merge(found) { _, new in new } }
            await feed?.rebuild()
        }
    }

    @ObservationIgnored private var themeReads: Task<Void, Never>?
    /// Returns once the last color reads asked for are in the rows.
    func themesSettled() async { await themeReads?.value }

    // MARK: Words

    /// Where a subscription is read: a blyg's own address, a plain feed's feed address.
    static func address(of subscription: StudioSubscription) -> URL? {
        switch subscription.kind {
        case "blyg": subscription.origin.flatMap { BlygURL.candidateOrigin(from: $0) ?? URL(string: $0) }
        default: (subscription.feedUrl ?? subscription.origin).flatMap(FeedURL.normalized(from:))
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
    let studio: URL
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
    @ObservationIgnored private weak var reader: StudioReader?

    init(lens: ReadingLens, studio: URL, reader: StudioReader) {
        self.lens = lens; self.studio = studio; self.reader = reader
    }

    private var shown: [ReadingEntry] {
        guard !held.isEmpty else { return read }
        let keys = Set(read.map(\.key))
        return read + held.filter { !keys.contains($0.key) }
    }

    func open() async {
        guard let reader else { return }
        let kept = await reader.cache.kept(for: studio)
        reader.adopt(kept, of: studio)
        if let saved = kept.lenses[lens.storageKey] {
            held = saved.entries
            updated = saved.saved
            await rebuild()
        }
        await read()
    }

    /// Reads the feed from its top, and on until as many posts are in hand as are saved (or were showing).
    func read() async {
        sequence += 1
        let mine = sequence
        loading = true
        moreFailure = nil
        defer { if mine == sequence { loading = false } }
        guard let reader, let source = reader.source(), source.origin == studio else {
            failure = StudioReader.noToken.message
            return
        }
        async let lists: Void = reader.readLists(source)
        var answered = false
        do {
            let first = try await source.client.listReading(lens, etag: read.isEmpty ? nil : etag)
            await lists
            guard mine == sequence else { return }
            let target = max(StudioReader.savedPosts, shown.count)
            if let first { start(with: first) }
            answered = true
            updated = .now
            failure = nil
            await rebuild()
            try await fill(to: target, from: source, sequence: mine)
            guard mine == sequence else { return }
        } catch {
            await lists
            guard mine == sequence else { return }
            failure = StudioReader.describe(error)
        }
        guard answered else { return }
        save()
        reader.readThemes(of: Set(rows.filter { !$0.isFeed }.map(\.origin)))
    }

    private func fill(to target: Int, from source: StudioReader.Source, sequence mine: Int) async throws {
        var startedAgain = false
        while let next = cursor, read.count < target {
            let page: ReadingPage?
            do {
                page = try await source.client.listReading(lens, cursor: next)
            } catch let error as StudioError where error.status == 409 && !startedAgain {
                // The feed changed under the pages: Studio has dropped the sequence this cursor belongs to.
                startedAgain = true
                page = try await source.client.listReading(lens)
                guard mine == sequence, let page else { return }
                start(with: page)
                continue
            }
            guard mine == sequence, let page else { return }
            append(page, after: next)
            await rebuild()
        }
        if mine == sequence, !held.isEmpty {
            held = []
            await rebuild()
        }
    }

    private func start(with page: ReadingPage) {
        held = shown
        read = page.entries
        cursor = page.nextCursor
        etag = page.etag
    }

    private func append(_ page: ReadingPage, after cursor: String) {
        let keys = Set(read.map(\.key))
        read += page.entries.filter { !keys.contains($0.key) }
        self.cursor = page.nextCursor == cursor ? nil : page.nextCursor
    }

    /// The posts after the last one shown, when scrolling reaches the end.
    func loadMore() async {
        guard !loading, let next = cursor else { return }
        guard let source = reader?.source(), source.origin == studio else { return moreFailure = StudioReader.noToken.message }
        let mine = sequence
        loading = true
        moreFailure = nil
        do {
            let page = try await source.client.listReading(lens, cursor: next)
            guard mine == sequence else { return }
            if let page { append(page, after: next) }
            await rebuild()
        } catch let error as StudioError where error.status == 409 {
            if mine == sequence { await read() }
            return
        } catch {
            guard mine == sequence else { return }
            moreFailure = StudioReader.describe(error)
        }
        if mine == sequence { loading = false }
    }

    /// Takes out the posts of a subscription the Studio has just let go.
    func drop(subscription id: String) async {
        read.removeAll { $0.imported?.subscriptionId == id }
        held.removeAll { $0.imported?.subscriptionId == id }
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
    @ObservationIgnored private var built: [String: StudioRows.Built] = [:]

    /// Makes the rows again, off the main actor: each post's HTML is read through for its text and first picture.
    /// Returns once rows with everything known now are showing.
    func rebuild() async {
        stale = true
        if building == nil {
            building = Task {
                while stale, let reader, let studio = reader.studio(), studio.origin == self.studio {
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
    }

    /// A row with what it was made from, so reading the feed again makes only the rows that changed.
    struct Built: Sendable {
        var entry: ReadingEntry
        var names: Names
        var row: TimelineEntry?
    }

    /// `rows` is nil when they are the ones `showing`.
    @concurrent static func make(_ entries: [ReadingEntry], names: Names, tints: [URL: BlygTint], reusing: [String: Built],
                                 showing: [TimelineEntry]) async -> (rows: [TimelineEntry]?, built: [String: Built]) {
        var built: [String: Built] = [:]
        var rows: [TimelineEntry] = []
        for entry in entries where built[entry.key] == nil {
            let made = reusing[entry.key].flatMap { $0.entry == entry && $0.names == names ? $0 : nil }
                ?? Built(entry: entry, names: names, row: row(entry, names: names))
            built[entry.key] = made
            guard var row = made.row else { continue }
            row.tint = row.isFeed ? nil : tints[row.origin]
            rows.append(row)
        }
        return (rows == showing ? nil : rows, built)
    }

    static func row(_ entry: ReadingEntry, names: Names) -> TimelineEntry? {
        guard !entry.withdrawn, let date = FeedDate.parse(entry.displayAt) else { return nil }
        let from: Names.Blyg, id: String, item: TimelineEntry.StudioItem, version: Int
        if let imported = entry.imported {
            let known = names.blygs[imported.subscriptionId]
            let title = imported.subscriptionTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            // A post of a blyg the list doesn't name, as when it was let go a moment ago: its page still says where it's from.
            let page = imported.sourceUrl.flatMap { text in
                URL(string: text).flatMap { LinkedPosts.itemPage($0)?.0 } ?? BlygURL.candidateOrigin(from: text)
            }
            let address = known?.address ?? page ?? names.own.address
            from = Names.Blyg(address: address, title: title.isEmpty ? known?.title ?? address.host() ?? address.absoluteString : title)
            id = imported.remoteId
            item = .init(subscription: imported.subscriptionId, id: id)
            version = imported.version
        } else if let own = entry.own {
            from = names.own
            id = own.id
            item = .init(subscription: ReplyQuote.ownSubscription, id: id)
            version = 0 // Studio doesn't say which version its owner's own entry is: `LibraryModel.fullDocument` asks
        } else {
            return nil
        }
        let answered = entry.inResponseTo.flatMap { reply in
            reply.stub(source: reply.sub == ReplyQuote.ownSubscription ? names.own.title : reply.sub.flatMap { names.blygs[$0]?.title })
        }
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
