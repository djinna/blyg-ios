import Foundation
import os
import Observation

/// The app's state: the saved library, kept in sync with disk. Opens at once from what's saved;
/// the network only ever adds to it.
///
/// This class is on the main actor (the project's default), so only quick work belongs in it. Fetching and
/// decoding (`Syncer`, `Resolver`), building the timeline and writing the file all run off it: see
/// "Timeline and saving" below.
@Observable
final class LibraryModel {
    private(set) var library: Library
    /// The main feed: the recent posts of every blyg (`FeedWindow`), newest first. Each blyg's own page gets all
    /// of that blyg's posts from `posts(of:)`. Observed like the other properties, but kept in storage of its
    /// own (`rows`, set with `show`): the setter Observation would write compares the old and new rows before
    /// telling views, a pass over every row on the main actor, and by then it's already known that they differ.
    var timeline: [TimelineEntry] {
        access(keyPath: \.timeline)
        return rows
    }
    @ObservationIgnored private var rows: [TimelineEntry] = []

    private func show(_ new: [TimelineEntry]) {
        withMutation(keyPath: \.timeline) { rows = new }
    }
    private(set) var refreshing: Set<URL> = []
    /// Refreshes of several blygs at once that haven't finished: their timeline is still to come.
    private var refreshingTogether = 0
    /// Set when the saved file couldn't be read at launch, so the app can say so instead of silently starting empty.
    private(set) var loadProblem: LibraryStore.LoadOutcome?

    private let store: (any LibraryPersisting)?
    let fetcher: any Fetching
    private let tokens: any TokenStore
    var tokenStore: any TokenStore { tokens }
    /// What the Share extension and the app tell each other about following (`FollowRequest`).
    let follows: any FollowStore
    /// Writing the followed addresses there failed: tried again with the next save.
    @ObservationIgnored private var followsUnpublished = false
    /// What was last written there: the same list isn't written again, as a Studio's list is read with every refresh.
    @ObservationIgnored private var publishedFollows: Set<URL>?
    /// Share sheet requests tried since the app opened: each gets one try per launch.
    @ObservationIgnored private var triedRequests: Set<String> = []
    let transport: any HTTPTransport
    /// The connected Studio's feeds, read in place of the device's own follows while one is the source (`studio`).
    let reader: StudioReader
    /// Set when the person put off adding this device's follows to Studio: asked again at the next launch.
    var offerPutOff = false
    /// The Studio the app was reading from when it last looked (`reconsiderSource`).
    @ObservationIgnored var readingStudio: URL?
    /// The read that the last change of source started.
    @ObservationIgnored var sourceChange: Task<Void, Never>?
    /// Share sheet requests that wait for a token that can follow, by the name the sheet showed.
    var waitingForManage: [String] = []
    /// The person's own blygs added to be connected, whose token is still to come.
    var addedToConnect: Set<URL> = []
    /// Connected Studios being asked, for the first time, what their token can do (`sourceSettled`).
    @ObservationIgnored var settlingSource: Task<Void, Never>?
    /// The time between two of the follows the app asks a Studio for in a row: a blogroll, or this device's own list.
    @ObservationIgnored let studioFollowPace: Duration
    private let buildTimeline: @Sendable (Library, _ shown: [TimelineEntry]) -> [TimelineEntry]
    /// While several blygs are being refreshed at once, the least time between one timeline rebuild finishing
    /// and the next starting: posts appear as blygs arrive, without a rebuild for every blyg.
    private let timelinePace: Duration
    /// Makes the rows of a blyg's own page (`posts(of:first:)`). Tests set their own, to hold a build.
    @ObservationIgnored var buildPosts: @Sendable (SavedBlyg, _ limit: Int) -> [TimelineEntry] = { $0.posts(first: $1) }
    /// The blygs with a token in the Keychain. Remembered here because asking the Keychain is a blocking call
    /// to another process, and views ask on every redraw: once per blyg during a refresh. Only this model
    /// saves or removes tokens (the Share extension just reads them), so it can't go stale while the app runs.
    var tokenHolders: Set<URL> = []
    /// Called after a token is saved or removed, so the Apple Watch app hears which blygs it can post to.
    @ObservationIgnored var onConnectionsChanged: (@MainActor () -> Void)?
    /// Blogrolls being followed (`followBlogroll`), and the blygs unfollowed meanwhile, which they skip.
    @ObservationIgnored var blogrollsUnderWay = 0
    @ObservationIgnored var unfollowedDuringBlogroll: Set<URL> = []
    /// Each posting blyg's Studio address book, kept while the app runs and never saved.
    @ObservationIgnored private var contactBooks: [URL: ContactBook] = [:]
    /// Whether each posting blyg's token can post, as its Studio said, kept while the app runs and never saved.
    @ObservationIgnored var tokenAccess: [URL: PostingAccess] = [:]
    /// Counts each blyg's changes of connection, for reads started before one.
    @ObservationIgnored var connectionChanges: [URL: Int] = [:]
    /// blygger.com's directory, as last fetched, for `directory()`; and the fetch under way, which callers share.
    @ObservationIgnored private var directoryCopy: (fetched: Date, listings: [Directory.Listing])?
    @ObservationIgnored private var directoryFetch: Task<[Directory.Listing], Error>?

    /// `buildTimeline` is `Library.timeline(reusing:)` in the app, given the rows now showing; tests pass their own
    /// to count and hold rebuilds, and their own `timelinePace` so they needn't depend on half a second passing or not.
    init(store: (any LibraryPersisting)?, fetcher: any Fetching, tokens: any TokenStore = MemoryTokenStore(),
         follows: any FollowStore = MemoryFollowStore(), transport: any HTTPTransport = URLSessionTransport(),
         buildTimeline: @escaping @Sendable (Library, _ shown: [TimelineEntry]) -> [TimelineEntry] = { $0.timeline(reusing: $1) },
         timelinePace: Duration = .milliseconds(500), readingCache: ReadingCache = ReadingCache(),
         studioFollowPace: Duration = .seconds(1)) {
        self.reader = StudioReader(cache: readingCache)
        self.store = store
        self.fetcher = fetcher
        self.tokens = tokens
        self.follows = follows
        self.transport = transport
        self.buildTimeline = buildTimeline
        self.timelinePace = timelinePace
        self.studioFollowPace = studioFollowPace
        if let store {
            let (library, outcome) = store.load()
            self.library = library
            if outcome == .recoveredFromBackup || outcome == .unreadable { loadProblem = outcome }
        } else {
            self.library = Library()
        }
        // A posting API saved before connect checked it is checked now, so the token can't follow it to another host.
        // A blyg that isn't https loses its posting API: it can be read, never posted to.
        for index in library.blygs.indices {
            guard let saved = library.blygs[index].postingAPI else { continue }
            library.blygs[index].postingAPI = StudioClient.trustedAPI(saved, forOrigin: library.blygs[index].origin)
        }
        tokenHolders = Set(library.blygs.filter { $0.postingAPI != nil }.map(\.origin).filter { tokens.token(for: $0) != nil })
        // The one build on the main actor: the app opens with its saved posts already in place.
        rows = buildTimeline(library, [])
        lastRebuild = .now // the first blygs to answer wait out the pace like any others, and share a rebuild
        reader.studio = { [weak self] in self?.studio }
        reader.connection = { [weak self] in self?.studioConnection }
        reader.source = { [weak self] in self?.studioSource }
        reader.readTheme = { origin, known in await Syncer(fetcher: fetcher).readTheme(ofStudioAt: origin, known: known, now: .now) }
        reader.onListChanged = { [weak self] in self?.publishFollows(); self?.settleEmptyOffer() }
        readingStudio = studio?.origin
        publishFollows()
    }

    var isRefreshingAny: Bool { !refreshing.isEmpty || refreshingTogether > 0 }

    /// Which connected Studio this device reads from when two can be (Settings), kept with the library.
    func setReadingFrom(_ origin: URL?) {
        library.readingFrom = origin
        save()
        reconsiderSource()
    }

    /// Takes the access a Studio just reported for a connection.
    func setStudioAccess(_ access: StudioAccess?, for origin: URL) {
        guard let index = library.blygs.firstIndex(where: { $0.origin == origin }), library.blygs[index].studioAccess != access else { return }
        library.blygs[index].studioAccess = access
        save()
    }

    /// Takes the title a blyg gives itself now.
    func setTitle(_ title: String?, for origin: URL) {
        guard let index = library.blygs.firstIndex(where: { $0.origin == origin }), library.blygs[index].manifest.title != title else { return }
        library.blygs[index].manifest.title = title
        save()
    }

    /// The Studio isn't offered this device's follows again while it stays connected.
    func settleOffer() {
        guard let index = library.blygs.firstIndex(where: { $0.origin == studio?.origin }), library.blygs[index].followsOffered != true else { return }
        library.blygs[index].followsOffered = true
        save()
    }

    func blyg(_ origin: URL) -> SavedBlyg? { library.blygs.first { $0.origin == origin } }

    /// Resolves a URL to a blyg (or a plain feed), adds it, then fetches its items. Returns the identity origin.
    @discardableResult
    func add(_ input: String) async throws -> URL { try await add(input, in: nil) }

    /// The same, unless `wanted` has stopped being so by the time the address is looked up.
    func add(_ input: String, if wanted: () -> Bool) async throws -> URL { try await add(input, in: nil, if: wanted) }

    /// blygger.com's directory of blygs (`Directory`): fetched when a search first needs it, never at launch, and
    /// kept in memory for `Directory.freshFor`. A failure isn't kept, so the next search asks again.
    func directory() async throws -> [Directory.Listing] {
        if let copy = directoryCopy, Date.now.timeIntervalSince(copy.fetched) < Directory.freshFor { return copy.listings }
        if let directoryFetch { return try await directoryFetch.value }
        let fetcher = self.fetcher
        let task = Task { try await Directory.fetch(with: fetcher) }
        directoryFetch = task
        defer { directoryFetch = nil }
        let listings = try await task.value
        directoryCopy = (.now, listings)
        return listings
    }

    /// The blygs followed already, as directory listings, so a search also finds one that isn't listed there.
    var followedListings: [Directory.Listing] {
        if readsFromStudio {
            return reader.subscriptions.compactMap { sub in
                guard sub.kind == "blyg", let address = StudioReader.address(of: sub) else { return nil }
                return Directory.Listing(origin: address, title: sub.title ?? BlygURL.short(address.absoluteString), author: nil, lastPost: nil)
            }
        }
        return library.blygs.map { blyg in
            let title = blyg.manifest.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return Directory.Listing(origin: blyg.origin, title: title.isEmpty ? BlygURL.short(blyg.origin.absoluteString) : title,
                                     author: blyg.manifest.author?.name, lastPost: nil)
        }
    }

    /// After adding `input` failed with `error`: a blyg one domain up to offer instead, if nothing answered at the
    /// address (`Resolver.nearby`). Only Add a blyg asks; a blogroll never follows a guess.
    func nearby(_ input: String, after error: Error) async -> Resolver.Resolved? {
        await Resolver(fetcher: fetcher).nearby(after: error, for: input)
    }

    /// Who asked for a follow: the person, or a blogroll followed on their behalf (`followBlogroll`).
    private enum Asker { case person, blogroll }

    /// A share sheet request's address no longer leads to the blyg the sheet named.
    private struct NotTheBlygAskedFor: Error {}

    /// The blygs unfollowed by hand while a blogroll was being worked through: a follow it asks for doesn't bring
    /// them back. The person can always follow one again.
    private func unfollowedMeanwhile(for asker: Asker) -> Set<URL> {
        switch asker {
        case .person: []
        case .blogroll: unfollowedDuringBlogroll
        }
    }

    /// `asker`: who asked for this follow.
    @discardableResult
    private func add(_ input: String, in batch: Batch?, by asker: Asker = .person, for request: FollowRequest? = nil,
                     if wanted: () -> Bool = { true }) async throws -> URL {
        // A share sheet request's lookups are shared (`lookUp`); the person's own are never (`lookUpAlone`).
        // A first try at a request is the person's tap, which is looked up anew.
        let resolved: Resolver.Resolved = if request != nil, let address = URL(string: input) {
            try await lookUp(address, anew: request?.tries == 0)
        } else {
            try await lookUpAlone(input)
        }
        guard wanted() else { throw CancellationError() }
        if let request {
            // Follow approved the blyg the sheet showed, not whatever its address leads to by now. A plain feed
            // already saved at that address stays as it is, so the blyg can't be added beside it.
            guard resolved.feed == nil, resolved.origin == request.address, blyg(request.address)?.isFeed != true
            else { throw NotTheBlygAskedFor() }
            // Unfollowed, added by hand and saved, or asked for afresh while it was looked up: this request is gone.
            guard follows.requests().contains(where: { $0.id == request.id }) else { return resolved.origin }
        }
        // Unfollowed by hand while a blogroll was still asking after it: it stays unfollowed. Checked once the address
        // has resolved, since that's the blyg the answer would follow, and an unfollow may have come during the lookup.
        if unfollowedMeanwhile(for: asker).contains(resolved.origin) { return resolved.origin }
        let isNew = blyg(resolved.origin) == nil
        if isNew {
            var added = SavedBlyg(origin: resolved.origin, manifest: resolved.manifest, addedAt: .now)
            if let found = resolved.feed {
                // A plain feed was fetched whole to resolve it: its entries are in hand, with no second fetch.
                added.feed = FeedSource(site: found.parsed.site, etag: found.etag, lastModified: found.lastModified)
                FeedEntries.apply(found.parsed, to: &added, now: .now)
                added.lastRefresh = .now
            }
            library.blygs.append(added)
            publishFollows()
            save(in: batch)
        }
        // Under the address it turned out to have and the one that was asked for: it may redirect.
        // A feed's address is spelled as a feed's (`FeedURL`), not as a blyg's.
        let asked = resolved.feed != nil ? FeedURL.normalized(from: input) : BlygURL.candidateOrigin(from: input)
        for address in Set([resolved.origin, asked].compactMap { $0 }) { unreachableThisLaunch[address] = nil }
        if isNew, resolved.feed != nil {
            // Its entries are saved already: they only need showing.
            if let batch {
                awaitingTimeline.insert(batch.id)
                rebuildTimelineSoon()
            } else {
                await rebuildTimeline()
            }
        } else {
            await refreshWithTheme(resolved.origin, in: batch)
        }
        return resolved.origin
    }

    func remove(_ origin: URL) {
        if isConnected(origin) { reader.cache.forget(studio: origin) }
        defer { if readingStudio == origin { reconsiderSource() } }
        if let grant = tokens.credential(for: origin)?.grant { endSignIn(grant) }
        tokens.remove(for: origin)
        forgetConnection(origin)
        tokenHolders.remove(origin)
        onConnectionsChanged?()
        library.blygs.removeAll { $0.origin == origin }
        publishFollows()
        if blogrollsUnderWay > 0 { unfollowedDuringBlogroll.insert(origin) }
        // A share sheet request still waiting for this blyg would bring it back.
        follows.removeRequest(origin)
        // The same rows a rebuild would leave, without rescanning every post on the main actor: taken out in
        // place, and a blyg with no posts showing changes nothing, so views aren't told and no row is copied.
        let shown = rows.count
        if rows.contains(where: { $0.origin == origin }) {
            withMutation(keyPath: \.timeline) { rows.removeAll { $0.origin == origin } }
        }
        // A rebuild under way took its copy of the library with this blyg in it: it leaves these rows out too,
        // and goes round once more on a copy without the blyg (see below: its rows may have crowded others out).
        if timelineTask != nil {
            unfollowedDuringRebuild.insert(origin)
            timelineStale = true
        }
        save()
        // The one case the rows left aren't what a rebuild would leave: the feed was full, so other blygs' posts
        // were waiting below its last row, and now there's room for them. A rebuild, off the main actor, brings them in.
        if shown >= FeedWindow.maxPosts, rows.count < shown { Task { await rebuildTimeline() } }
    }

    /// Follows what was asked for from the share sheet (`FollowRequest`), oldest first, as Add a blyg does. Called
    /// at launch and on coming to the foreground. A request that fails waits for the next launch, and is given up
    /// after `maxFollowTries`; one whose blyg is in the saved library is cleared (`acknowledge`).
    func followRequested() async {
        let waiting = follows.requests().filter { triedRequests.insert($0.id).inserted }
        if !waiting.isEmpty { await sourceSettled() }
        for request in waiting { await follow(request) }
        await saveFinished()
    }

    private func follow(_ request: FollowRequest) async {
        let connection = studioConnection, session = reader.session
        /// Whether its answer still counts. With no Studio before and after, only the session tells that one was read in between.
        func isSame() -> Bool { studioConnection == connection && reader.session == session }
        if readsFromStudio { await followInStudio(request, while: isSame) } else { await followHere(request, while: isSame) }
        // An answer that no longer counts has settled nothing, so the request can be asked again this launch.
        if !isSame() { triedRequests.remove(request.id) }
    }

    private func followHere(_ request: FollowRequest, while isSame: () -> Bool) async {
        let address = request.address
        // Gone if it was unfollowed, or added by hand, while the ones before it were followed.
        guard follows.requests().contains(where: { $0.id == request.id }) else { return }
        if blyg(address)?.isFeed == false { return save() } // followed already: the write clears the request
        // A retry is one of the app's own lookups, and an address gets one of those per launch.
        if request.tries > 0, unreachableThisLaunch[address] != nil { return countFailure(of: request) }
        do {
            try await add(address.absoluteString, in: nil, for: request, if: isSame)
            save() // also when nothing changed: the write is what clears the request
        } catch {
            guard isSame() else { return }
            if case Resolver.Failure.notFound = error { unreachableThisLaunch[address] = 1 }
            countFailure(of: request)
        }
    }

    /// Share sheet addresses that couldn't be reached since the app opened: each gets one retry per launch.
    @ObservationIgnored private var unreachableThisLaunch: [URL: Int] = [:]
    /// The app's own lookups for share sheet requests under way, by address.
    @ObservationIgnored private var lookups: [URL: Task<Resolver.Resolved, Error>] = [:]
    /// Answers that weren't a blyg at the address asked, this launch: whoever else wants that address gets the same.
    @ObservationIgnored private var otherAnswers: [URL: Resolver.Resolved] = [:]

    private func lookUp(_ address: URL, anew: Bool) async throws -> Resolver.Resolved {
        if let underWay = lookups[address] {
            return try await underWay.value
        }
        if !anew, let known = otherAnswers[address] { return known }
        otherAnswers[address] = nil // asked again: the new answer is the one to go by
        let fetcher = fetcher
        let task = Task { try await Resolver(fetcher: fetcher).resolve(address.absoluteString) }
        lookups[address] = task
        defer { lookups[address] = nil }
        let found = try await task.value
        // Kept only while a request waits on the address.
        let isThatBlyg = found.feed == nil && found.origin == address
        if !isThatBlyg, follows.requests().contains(where: { $0.address == address }) { otherAnswers[address] = found }
        return found
    }

    /// A lookup of the person's own, or a blogroll's: never a shared one, and newer than any answer held.
    private func lookUpAlone(_ input: String) async throws -> Resolver.Resolved {
        let found = try await Resolver(fetcher: fetcher).resolve(input)
        if let asked = BlygURL.candidateOrigin(from: input) { otherAnswers[asked] = nil }
        return found
    }

    /// How many tries a share sheet request gets, the first one included, before it's given up on.
    static let maxFollowTries = 3

    func countFailure(of request: FollowRequest) {
        var tried = request
        tried.tries += 1
        if tried.tries >= Self.maxFollowTries {
            follows.remove(request)
        } else {
            try? follows.update(tried)
        }
    }

    /// Clears the requests whose blyg is in `written`, the library now on disk, by whatever route it got there. While a
    /// Studio is the source its list is the one that counts, and `followInStudio` clears them.
    private func acknowledge(_ written: Library) {
        guard !readsFromStudio else { return }
        for request in follows.requests()
        where written.blygs.contains(where: { $0.origin == request.address && !$0.isFeed }) && blyg(request.address) != nil {
            follows.remove(request)
        }
    }

    /// Tells the share sheet which blygs are followed, so it says so instead of offering. Called when that changes.
    func publishFollows() {
        var followed = Set(library.blygs.filter { !$0.isFeed }.map(\.origin))
        if readsFromStudio {
            guard reader.listRead != nil else { return } // not known yet: what was last published stands
            followed = Set(postingBlygs.map(\.origin) + reader.subscriptions.filter { $0.kind == "blyg" }.compactMap(StudioReader.address(of:)))
        }
        guard followed != publishedFollows || followsUnpublished else { return }
        do {
            try follows.saveFollowed(followed)
            publishedFollows = followed
            followsUnpublished = false
        } catch {
            followsUnpublished = true
            Log.store.error("couldn't share the followed list: \(String(describing: error), privacy: .public)")
        }
    }

    /// Pull to refresh: a connected Studio is asked to look for new posts (when the token may) and its feed read again;
    /// with none, every blyg this device follows is fetched.
    func refreshAll() async {
        // A task of its own: SwiftUI cancels a pull to refresh when its list is redrawn, as each answer redraws this one.
        if readsFromStudio { return await Task { await reader.refresh() }.value }
        await refreshTogether(library.blygs.map(\.origin))
    }

    /// The refresh as the app opens: this device's own blygs, or a connected Studio's feed.
    func refreshAtLaunch() async {
        openStudioFeed()
        if postingBlygs.contains(where: { $0.studioAccess == nil }) {
            await sourceSettled()
        } else {
            Task { await refreshStudioAccess() }
        }
        if readsFromStudio { Task { await refreshConnectedNames() } } else { await refreshAll() }
    }

    /// Coming back to the app: catch up without hammering anyone. Your own blygs are refreshed after 30 seconds,
    /// so a post made from the share sheet (which can't tell the app) shows up; the others after 10 minutes. A Studio's
    /// feed holds your own posts too, and one request tells whether it has changed: after 30 seconds.
    func refreshStale(now: Date = .now) async {
        if readsFromStudio {
            guard let feed = reader.feed, !feed.loading else { return }
            if let updated = feed.updated, now.timeIntervalSince(updated) < 30 { return }
            return await feed.read()
        }
        let own = Set(postingBlygs.map(\.origin))
        let stale = library.blygs.filter { blyg in
            guard let last = blyg.lastRefresh else { return true }
            return now.timeIntervalSince(last) > (own.contains(blyg.origin) ? 30 : 600)
        }
        await refreshTogether(stale.map(\.origin))
    }

    /// Refreshes several blygs at once. Each one's result goes into the library as it arrives. Rebuilding the
    /// timeline and saving the file both cost time in proportion to the whole library, so doing them per blyg
    /// made a refresh of many blygs cost many times over. Instead the timeline is rebuilt at a pace while blygs
    /// arrive (`rebuildTimelineSoon`) and once more when all have answered, and the file is saved once, at the end.
    private func refreshTogether(_ origins: [URL]) async {
        guard !origins.isEmpty else { return }
        refreshingTogether += 1
        let batch = Batch()
        await withTaskGroup(of: Void.self) { group in
            for origin in origins {
                group.addTask { await self.refreshWithTheme(origin, in: batch) }
            }
        }
        // Only what this refresh's own blygs left for it and nothing has saved or rebuilt since: a second
        // refresh running alongside doesn't finish this one's work early, or do it twice. The rebuild here
        // doesn't wait for the pace: these are the last posts of the refresh.
        if awaitingSave.contains(batch.id) { startSaving() }
        if awaitingTimeline.contains(batch.id) {
            await rebuildTimeline()
        } else {
            await timelineTask?.value // a rebuild already under way may be the one bringing this refresh's posts
            // A blyg that couldn't be reached brought no posts, but time has passed since the feed was built and
            // posts may have left its window. Unless a rebuild since this refresh began has seen to that already.
            if batch.failed, let last = lastRebuild, last < batch.began { await rebuildTimeline() }
        }
        refreshingTogether -= 1
        // Their posts are published and their save is requested: now the colors, which nothing here waits for, not even
        // for the write to finish.
        for follow in batch.followsToRead { startThemeRead(follow) }
    }

    /// One refresh of several blygs. Its blygs leave the save for its end, and the timeline for the next paced
    /// rebuild or its end, whichever comes first (see `awaitingSave` and `awaitingTimeline`).
    private final class Batch {
        let began = ContinuousClock.now
        /// One of its blygs couldn't be refreshed.
        var failed = false
        /// Blygs whose posts it refreshed, to have their daily color read once it has published them and asked for their save.
        var followsToRead: [Follow] = []
        var id: ObjectIdentifier { ObjectIdentifier(self) }
    }

    func refresh(_ origin: URL) async { await refreshWithTheme(origin, in: nil) }

    /// One subscription: a blyg unfollowed and followed again is a new one, whose color is its own to read.
    private struct Follow: Hashable {
        let origin: URL
        let addedAt: Date
    }

    /// The posts, then the blyg's daily color, which nobody waits for. Only a refresh that went through asks for one,
    /// and in a batch only once the batch has published its posts and asked for their save.
    private func refreshWithTheme(_ origin: URL, in batch: Batch?) async {
        guard let follow = await refresh(origin, in: batch) else { return }
        if let batch { batch.followsToRead.append(follow) } else { startThemeRead(follow) }
    }

    /// Reads under way, one per follow: overlapping refreshes (launch, foreground, pull) must not ask twice for the same day.
    private var themeReads: [Follow: Task<Void, Never>] = [:]
    private var refreshingFollows: Set<Follow> = []

    /// Only a due Studio can read its stylesheet: anything else takes no slot, so it can't stand in the way of a refresh
    /// that makes the blyg a Studio (or its cached color due) a moment later.
    private func startThemeRead(_ follow: Follow) {
        guard themeReads[follow] == nil, let blyg = blyg(follow.origin), blyg.addedAt == follow.addedAt,
              PublicTheme.isStudio(blyg.manifest), blyg.publicTheme?.isDue(now: .now) ?? true else { return }
        themeReads[follow] = Task {
            await self.refreshTheme(follow)
            self.themeReads[follow] = nil
        }
    }

    /// Returns once the color reads under way have been applied and shown.
    func themesSettled() async {
        for read in Array(themeReads.values) { await read.value }
        await pacedRebuild?.value
        await timelineTask?.value
    }

    /// `batch`: this is one of several blygs in `refreshTogether`, which rebuilds the timeline and saves at its end.
    /// The follow whose posts were refreshed and kept; nil when nothing was.
    private func refresh(_ origin: URL, in batch: Batch?) async -> Follow? {
        // While a Studio is the source it fetches what's followed, and this device asks no blyg for its posts.
        guard !readsFromStudio, let current = blyg(origin) else { return nil }
        let follow = Follow(origin: origin, addedAt: current.addedAt)
        // One refresh at a time per subscription: a replacement of the same address isn't held up by the old one's.
        guard !refreshingFollows.contains(follow) else { return nil }
        refreshingFollows.insert(follow)
        refreshing.insert(origin)
        defer {
            refreshingFollows.remove(follow)
            if !refreshingFollows.contains(where: { $0.origin == origin }) { refreshing.remove(origin) }
        }
        let updated: SavedBlyg
        // Only a blyg with nothing saved shows its posts as they come in: any other has something to read meanwhile, and
        // rows that move under the reader once, when its refresh ends.
        let waiting = batch ?? Batch() // what those posts wait under, for a blyg refreshed alone too
        let arrived: (@Sendable (SavedItem) async -> Void)? = !current.items.isEmpty ? nil : { @Sendable post in
            await self.take(post, of: follow, in: waiting)
        }
        do {
            updated = current.isFeed ? try await FeedSyncer(fetcher: fetcher).refresh(current)
                                     : try await Syncer(fetcher: fetcher).refresh(current, arrived: arrived)
        } catch {
            // A failed refresh records why and changes nothing else (§13.2).
            batch?.failed = true
            guard let index = library.blygs.firstIndex(where: { $0.origin == origin && $0.addedAt == follow.addedAt }) else { return nil }
            library.blygs[index].lastError = Self.describe(error)
            save(in: batch)
            // Alone (pull to refresh on a blyg's own page): time has passed since the feed was built all the same,
            // and posts may have left its window. Among several, `refreshTogether` sees to it at their end.
            if batch == nil { Task { await rebuildTimeline() } }
            return nil
        }
        arrivals[follow] = nil // `updated` has them all
        // Removed meanwhile, or removed and followed again: that is another subscription, and these posts aren't its own.
        guard let index = library.blygs.firstIndex(where: { $0.origin == origin && $0.addedAt == follow.addedAt }) else { return nil }
        // The sync worked on a copy taken before the network: keep settings changed while it ran.
        var merged = updated
        merged.postingAPI = library.blygs[index].postingAPI
        merged.studioAccess = library.blygs[index].studioAccess
        // A color read since the sync began is the newer; a blyg that no longer says it is a Studio has none.
        merged.publicTheme = PublicTheme.isStudio(merged.manifest) ? library.blygs[index].publicTheme : nil
        library.blygs[index] = merged
        shareName(of: origin)
        save(in: batch)
        if let batch {
            awaitingTimeline.insert(batch.id)
            rebuildTimelineSoon()
        } else {
            await rebuildTimeline()
        }
        return follow
    }

    /// Posts of first refreshes still under way, until the next rebuild or save takes them into the library.
    @ObservationIgnored private var arrivals: [Follow: [SavedItem]] = [:]

    /// One post of a first refresh still under way: it shows at the next paced rebuild, so nothing that has arrived waits
    /// for a post that is slow to come, or never does. Saved with the refresh, or sooner if the app leaves the screen.
    private func take(_ item: SavedItem, of follow: Follow, in batch: Batch) {
        arrivals[follow, default: []].append(item)
        awaitingTimeline.insert(batch.id)
        if store != nil { awaitingSave.insert(batch.id) }
        rebuildTimelineSoon()
    }

    /// Puts the posts that have arrived in the library, together: one by one, each would have every view that reads it
    /// draw again. Those of a blyg unfollowed meanwhile, or followed again, belong to a subscription that's gone, and go
    /// with it.
    private func takeArrivals() {
        guard !arrivals.isEmpty else { return }
        let taken = arrivals
        arrivals = [:]
        for index in library.blygs.indices {
            let follow = Follow(origin: library.blygs[index].origin, addedAt: library.blygs[index].addedAt)
            for item in taken[follow] ?? [] { library.blygs[index].items[item.id] = item }
        }
    }

    /// The blyg's own color, read on a task of its own after its posts are published and their save requested: a slow `style.css` holds
    /// nobody, and a color that arrives is saved and shown through the usual save and the paced rebuild.
    private func refreshTheme(_ follow: Follow) async {
        let origin = follow.origin
        guard let blyg = blyg(origin), blyg.addedAt == follow.addedAt else { return }
        let theme = await Syncer(fetcher: fetcher).readTheme(origin: origin, manifest: blyg.manifest, known: blyg.publicTheme, now: .now)
        // Unfollowed and followed again while the read was out: the new subscription may not even run Studio, and
        // mustn't inherit the old one's color.
        guard let index = library.blygs.firstIndex(where: { $0.origin == origin && $0.addedAt == blyg.addedAt }),
              theme == nil || PublicTheme.isStudio(library.blygs[index].manifest),
              library.blygs[index].publicTheme != theme else { return }
        let tintChanged = library.blygs[index].publicTheme?.tint != theme?.tint
        library.blygs[index].publicTheme = theme
        save()
        if tintChanged {
            awaitingTimeline.insert(ObjectIdentifier(self))
            rebuildTimelineSoon()
        }
    }

    // MARK: Timeline and saving, off the main actor

    /// Runs work that blocks or takes long off the main actor, on Swift's shared pool.
    @concurrent nonisolated private static func offMain<T: Sendable>(_ work: @Sendable () throws -> T) async rethrows -> T {
        try work()
    }

    @ObservationIgnored private var timelineTask: Task<Void, Never>?
    /// The library has changed since the rebuild under way took its copy.
    @ObservationIgnored private var timelineStale = false
    /// The refreshes of several blygs that have changed the library and not yet had it rebuilt into the
    /// timeline: the next paced rebuild covers them, or else each asks for a rebuild at its end.
    @ObservationIgnored private var awaitingTimeline: Set<ObjectIdentifier> = []
    /// The paced rebuild waiting its turn, if any.
    @ObservationIgnored private var pacedRebuild: Task<Void, Never>?
    /// When the last rebuild finished.
    @ObservationIgnored private var lastRebuild: ContinuousClock.Instant?
    /// Blygs unfollowed since the rebuild under way took its copy of the library, which still has them.
    @ObservationIgnored private var unfollowedDuringRebuild: Set<URL> = []

    /// Rebuilds the timeline from the library, off the main actor, and returns once it's in place.
    /// One rebuild runs at a time. A change that arrives meanwhile gets one more pass, so the newest library
    /// always has the last word and an older, slower rebuild can't land on top of a newer one.
    private func rebuildTimeline() async {
        // This rebuild takes along whatever a paced one was waiting to show.
        pacedRebuild?.cancel()
        pacedRebuild = nil
        timelineStale = true
        if timelineTask == nil {
            timelineTask = Task {
                while timelineStale {
                    timelineStale = false
                    unfollowedDuringRebuild = []
                    awaitingTimeline = [] // this copy of the library has everything they were waiting to show
                    takeArrivals()
                    if inBackground, !awaitingSave.isEmpty { startSaving() } // the end of their refresh may never come
                    let snapshot = library
                    let shown = rows
                    let build = buildTimeline
                    // Nil when nothing changed, as on most refreshes: compared, and the new rows let go, off the main actor.
                    let built = await Self.offMain { () -> [TimelineEntry]? in
                        let built = build(snapshot, shown)
                        return built == shown ? nil : built
                    }
                    // A blyg unfollowed while this was being built is already out of the timeline: keep it out,
                    // even if it has been followed again since (its old posts went with it). That one pass over
                    // the rows is on the main actor; it takes an unfollow in the middle of a rebuild to need it.
                    let gone = unfollowedDuringRebuild
                    if let built {
                        show(gone.isEmpty ? built : built.filter { !gone.contains($0.origin) })
                    }
                    lastRebuild = .now
                }
                timelineTask = nil
            }
        }
        await timelineTask?.value
    }

    /// One of several blygs being refreshed at once has arrived: its posts should show soon, though not by
    /// rebuilding for every blyg. One rebuild is set to start once the rebuild under way (if any) has finished
    /// and `timelinePace` has passed since; blygs that arrive before then go into that same rebuild. Doesn't wait.
    private func rebuildTimelineSoon() {
        guard pacedRebuild == nil else { return }
        pacedRebuild = Task {
            while true {
                if let underWay = timelineTask { await underWay.value }
                // Cancelled: another rebuild was asked for meanwhile. It covers this one, and has cleared `pacedRebuild`.
                guard !Task.isCancelled else { return }
                guard let last = lastRebuild else { break }
                let wait = last + timelinePace - ContinuousClock.now
                guard wait > .zero else { break }
                try? await Task.sleep(for: wait)
                guard !Task.isCancelled else { return }
            }
            pacedRebuild = nil
            if !awaitingTimeline.isEmpty { await rebuildTimeline() }
        }
    }

    @ObservationIgnored private var saveTask: Task<Void, Never>?
    /// The library has changed since the write under way took its copy.
    @ObservationIgnored private var unsaved = false
    /// The refreshes of several blygs that have changed the library and not yet had it saved: each will ask
    /// for a save at its end, unless a save asked for meanwhile has covered it.
    @ObservationIgnored private var awaitingSave: Set<ObjectIdentifier> = []
    /// The last write failed, so the file is behind the library. Tried again with the next save, or on leaving the app.
    @ObservationIgnored private var saveFailed = false
    @ObservationIgnored private var inBackground = false

    /// Saves the library soon, off the main actor. `batch`: the caller is one of several blygs being
    /// refreshed at once, and one save at their end covers them all. Not in the background, though: there iOS
    /// may stop the app before that end comes, so each blyg is saved as it arrives, as it always was.
    func save() { save(in: nil) }

    private func save(in batch: Batch?) {
        if followsUnpublished { publishFollows() }
        guard store != nil else { return acknowledge(library) }
        if let batch, !inBackground {
            awaitingSave.insert(batch.id)
        } else {
            startSaving()
        }
    }

    /// One write runs at a time, each of the whole library as it is when the write starts. A change that arrives
    /// during a write gets one more pass, so writes can't overtake each other and the last one holds the newest library.
    private func startSaving() {
        guard let store else { return }
        unsaved = true
        guard saveTask == nil else { return }
        // Asked for here, not in the task: on the way to the background, the app may be suspended before the task
        // gets its turn. From now until the write ends, iOS lets the app finish before suspending it.
        let time = BackgroundTime("Saving the library")
        saveTask = Task {
            var retried = false
            while unsaved {
                unsaved = false
                let covered = awaitingSave // this copy of the library has everything they were waiting to save
                awaitingSave = []
                takeArrivals()
                let snapshot = library
                do {
                    try await Self.offMain { try store.save(snapshot) }
                    acknowledge(snapshot)
                    saveFailed = false
                    retried = false
                } catch {
                    saveFailed = true
                    // Not covered after all. A refresh still running asks for its save at its end, as it would
                    // have, and that save is the retry.
                    awaitingSave.formUnion(covered)
                    Log.store.error("save failed: \(error.localizedDescription, privacy: .public)")
                    // In the background no later save may come to carry the retry: try once more now
                    // (once per failure in a row, so a full disk doesn't spin).
                    if inBackground, !retried {
                        retried = true
                        unsaved = true
                    }
                }
            }
            saveTask = nil
            time.end()
        }
    }

    /// Returns once the saves asked for so far have been written, or have failed (see `saveFailed`). Saves held
    /// back for the end of a refresh of several blygs aren't asked for until that end, or until `enteredBackground()`.
    func saveFinished() async {
        await saveTask?.value
    }

    /// The app has left the screen. iOS may suspend it within seconds and never resume it, so nothing waits any
    /// longer: what a refresh was holding back for its end is saved now, and so is each blyg that arrives from here on.
    func enteredBackground() {
        inBackground = true
        if !awaitingSave.isEmpty || saveFailed { startSaving() }
    }

    func becameActive() {
        inBackground = false
    }

    // MARK: Quote cards

    /// Linked posts fetched this session, by origin#id, for cards and "Replying to". Only successes are kept, so a
    /// failure is retried next time.
    @ObservationIgnored private var linkedCache: [String: LinkedPost] = [:]

    /// The cards that can be drawn now, from what's saved and fetched before: no network.
    func savedLinkedPosts(for document: ItemDocument, origin: URL) -> [LinkedPost] {
        LinkedPosts.candidates(in: document, origin: origin).compactMap { savedLinkedPost($0) ?? nil }
    }

    /// Every card, fetching from blygs this phone doesn't hold (two small JSON files each, see `LinkedPostLoader`).
    func linkedPosts(for document: ItemDocument, origin: URL) async -> [LinkedPost] {
        let candidates = LinkedPosts.candidates(in: document, origin: origin)
        var results: [LinkedPost?] = candidates.map { savedLinkedPost($0) ?? nil }
        let missing = candidates.indices.filter { savedLinkedPost(candidates[$0]) == nil }
        guard !missing.isEmpty else { return results.compactMap { $0 } }
        let loader = LinkedPostLoader(fetcher: fetcher)
        let fetched = await withTaskGroup(of: (Int, LinkedPost?).self) { group in
            for index in missing {
                let candidate = candidates[index]
                group.addTask { (index, await loader.load(candidate)) }
            }
            var out: [(Int, LinkedPost?)] = []
            for await result in group { out.append(result) }
            return out
        }
        for (index, post) in fetched {
            results[index] = post
            if let post { linkedCache[Self.cacheKey(candidates[index])] = post }
        }
        return results.compactMap { $0 }
    }

    /// Where "Replying to" goes, as far as this phone can tell without the network: the answered post's own page,
    /// from the saved post, an earlier fetch or the citation. Nil when only the post's data can say.
    func knownReplyPage(for document: ItemDocument) -> URL? {
        guard let stub = document.stubOf else { return nil }
        guard let target = stub.item else { return stub.link }
        if let held = heldPost(target) { return BlygURL.page(for: held.document, origin: target.origin) }
        return linkedCache[Self.cacheKey(target)]?.link ?? stub.citedPage
    }

    /// The same, fetching the answered post's `blyg.json` and data when that's what it takes. When they can't be
    /// read, the blyg's front page.
    func replyPage(for document: ItemDocument) async -> URL? {
        if let known = knownReplyPage(for: document) { return known }
        guard let stub = document.stubOf else { return nil }
        guard let target = stub.item, let post = await LinkedPostLoader(fetcher: fetcher).load(target) else { return stub.link }
        linkedCache[Self.cacheKey(target)] = post
        return post.link
    }

    // MARK: Quote sources

    /// Where a quote's "From" line goes, as far as this phone can tell without the network: the quoted post's own
    /// page, from the saved post, an earlier fetch or the quoting post's citation. Nil when only the quoted post's
    /// data can say. `origin` is the quoting post's.
    func knownQuotePage(_ quote: LinkedPosts.Candidate, in document: ItemDocument, origin: URL) -> URL? {
        if let held = heldPost(quote) { return BlygURL.page(for: held.document, origin: quote.origin) }
        return linkedCache[Self.cacheKey(quote)]?.link ?? document.citedPage(ofQuote: quote, origin: origin)
    }

    /// The page of each post `document` quotes, reading the `blyg.json` and data of those `knownQuotePage` can't
    /// place (two small JSON files each, as for a quote card). A post that can't be read is left out.
    func quotePages(for document: ItemDocument, origin: URL) async -> [LinkedPosts.Candidate: URL] {
        var pages: [LinkedPosts.Candidate: URL] = [:]
        var missing: [LinkedPosts.Candidate] = []
        for quote in QuoteSources.quoted(in: document.contentHTML, ownOrigin: origin) {
            if let known = knownQuotePage(quote, in: document, origin: origin) { pages[quote] = known } else { missing.append(quote) }
        }
        guard !missing.isEmpty else { return pages }
        let loader = LinkedPostLoader(fetcher: fetcher)
        let fetched = await withTaskGroup(of: (LinkedPosts.Candidate, LinkedPost?).self) { group in
            for quote in missing { group.addTask { (quote, await loader.load(quote)) } }
            var out: [(LinkedPosts.Candidate, LinkedPost?)] = []
            for await result in group { out.append(result) }
            return out
        }
        for case let (quote, post?) in fetched {
            linkedCache[Self.cacheKey(quote)] = post
            pages[quote] = post.link
        }
        return pages
    }

    /// The line under a quote: the quoted blyg's title when it's followed, else its host, linking the quoted post's
    /// page from `pages` or `knownQuotePage`, else the blyg's front page. A post's address is never guessed from its
    /// id: a thread's differs from a fragment's, and only the post says which it is.
    func quoteSource(_ quote: LinkedPosts.Candidate, in document: ItemDocument, origin: URL,
                     pages: [LinkedPosts.Candidate: URL] = [:]) -> QuoteSources.Source {
        let title = followedTitle(of: quote.origin) ?? quote.origin.host() ?? quote.origin.absoluteString
        return .init(title: title, page: pages[quote] ?? knownQuotePage(quote, in: document, origin: origin) ?? quote.origin)
    }

    private func followedTitle(of origin: URL) -> String? {
        if let blyg = blyg(origin) { return blyg.title }
        guard readsFromStudio else { return nil }
        return reader.subscriptions.first { StudioReader.address(of: $0) == origin }.map(StudioReader.name(of:))
    }

    /// A post this phone holds now: from any of the Studio's feeds, else in the library. While a Studio is the source the
    /// library isn't kept up to date, so it isn't asked.
    private func heldPost(_ candidate: LinkedPosts.Candidate) -> (document: ItemDocument, blygTitle: String)? {
        if readsFromStudio {
            return reader.post(candidate.id, of: candidate.origin).map { ($0.document, $0.blygTitle) }
        }
        guard let blyg = blyg(candidate.origin), let document = blyg.items[candidate.id]?.document else { return nil }
        return (document, blyg.title)
    }

    /// `.some(card)` or `.some(nil)` (known not to be a card) when the answer is already here; nil when it needs a fetch.
    private func savedLinkedPost(_ candidate: LinkedPosts.Candidate) -> LinkedPost?? {
        if let cached = linkedCache[Self.cacheKey(candidate)] { return .some(cached) }
        if !readsFromStudio, let blyg = blyg(candidate.origin), let item = blyg.items[candidate.id], !item.isShowable {
            guard item.kind == ItemKind.withdrawn.rawValue else { return nil }
            // A withdrawn post's page is named only in its document, which isn't kept (§13.4): a link names it, or a fetch.
            guard let href = candidate.href else { return nil }
            return .some(LinkedPost.from(nil, id: candidate.id, origin: candidate.origin, blygTitle: blyg.title, fallbackLink: href))
        }
        guard let (document, title) = heldPost(candidate) else { return nil }
        if let href = candidate.href {
            guard let page = BlygURL.page(for: document, origin: candidate.origin), LinkedPosts.samePage(page, href) else { return .some(nil) }
        }
        return .some(LinkedPost.from(document, id: candidate.id, origin: candidate.origin, blygTitle: title,
                                     fallbackLink: candidate.href ?? candidate.origin))
    }

    private static func cacheKey(_ candidate: LinkedPosts.Candidate) -> String {
        candidate.origin.absoluteString + "#" + candidate.id
    }

    /// The saved post a link points to, so links to posts on blygs you follow open in the app. Looked up in the
    /// library, not the timeline: a post too old for the main feed is still saved, and still opens here.
    func entry(forPage url: URL) -> TimelineEntry? {
        guard let (origin, id) = LinkedPosts.itemPage(url) else { return nil }
        if readsFromStudio {
            guard let held = reader.post(id, of: origin),
                  BlygURL.page(for: held.document, origin: origin).map({ LinkedPosts.samePage($0, url) }) == true else { return nil }
            return held
        }
        guard let blyg = blyg(origin), let item = blyg.items[id],
              item.isShowable, let document = item.document,
              BlygURL.page(for: document, origin: origin).map({ LinkedPosts.samePage($0, url) }) == true else { return nil }
        return TimelineEntry(blyg: blyg, document: document, sortDate: item.sortDate(of: document))
    }

    /// Every saved post of one blyg, newest first, for that blyg's own page: the main feed shows only a recent
    /// window (`FeedWindow`), and this is where the rest can be read. Built off the main actor, when asked for.
    /// `limit`: only the newest so many, which take a moment however many are saved.
    func posts(of origin: URL, first limit: Int = .max) async -> [TimelineEntry] {
        guard let blyg = blyg(origin) else { return [] }
        let build = buildPosts
        return await Self.offMain { build(blyg, limit) }
    }

    // MARK: Posting

    /// Blygs this phone can post to: connected, with a token still in the Keychain.
    var postingBlygs: [SavedBlyg] {
        library.blygs.filter { $0.postingAPI != nil && tokenHolders.contains($0.origin) }
    }

    func isConnected(_ origin: URL) -> Bool { postingBlygs.contains { $0.origin == origin } }

    enum ConnectFailure: Error, Equatable {
        case empty
        case rejected
        case needsHTTPS
        case feed
        case noOwnerAPI(URL)
        case other(String)
    }

    /// Connects with a token pasted from Studio.
    func connect(_ origin: URL, token rawToken: String) async throws(ConnectFailure) {
        let token = rawToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { throw .empty }
        try await connect(origin, with: .pasted(token))
    }

    /// Signs in to the blyg's Studio and connects with that. `openPage` shows Studio's page and brings back where it ended, or
    /// nil when the person closed it: then nothing changes, and the answer is false.
    func signIn(_ origin: URL, openPage: (URL) async throws -> URL?) async throws(ConnectFailure) -> Bool {
        guard blyg(origin)?.isFeed != true else { throw .feed }
        guard StudioClient.isHTTPS(origin) else { throw .needsHTTPS }
        let signIn = StudioSignIn(origin: origin, transport: transport)
        let grant: SignInGrant
        do {
            let attempt = try await signIn.begin()
            guard let answer = try await openPage(attempt.page) else { return false }
            grant = try await signIn.finish(attempt, with: answer)
        } catch let error as StudioError {
            throw .other(error.message.isEmpty ? StudioSignIn.unclear.message : error.message)
        } catch {
            throw .other(error.localizedDescription)
        }
        do {
            try await connect(origin, with: .signedIn(grant))
            return true
        } catch {
            endSignIn(grant) // it was granted, and nothing here will use it
            throw error
        }
    }

    /// Nothing waits for the Studio to hear of it: disconnecting works offline too.
    private func endSignIn(_ grant: SignInGrant) {
        let transport = transport
        Task { await StudioSignIn.end(grant, transport: transport) }
    }

    /// Checks the token against the blyg's owner API, then saves what it came from to the Keychain.
    private func connect(_ origin: URL, with credential: StudioCredential) async throws(ConnectFailure) {
        guard blyg(origin)?.isFeed != true else { throw .feed } // a plain feed has no Studio to post to
        guard StudioClient.isHTTPS(origin) else { throw .needsHTTPS } // before any request: the token is never sent
        let api = StudioClient.apiBase(forOrigin: origin)
        let capabilities: StudioCapabilities
        do {
            capabilities = try await StudioClient(api: api, token: credential.accessToken, transport: transport).getCapabilities()
        } catch let error as StudioError {
            if error.status == 401 || error.status == 403 { throw .rejected }
            if error.status == 404 { throw .noOwnerAPI(api) }
            throw .other(error.message)
        } catch {
            throw .other(error.localizedDescription)
        }
        let advertised = StudioClient.trustedAPI(URL(string: capabilities.endpoints.api), forOrigin: origin) ?? api
        guard let index = library.blygs.firstIndex(where: { $0.origin == origin }) else { return }
        let replaced = tokens.credential(for: origin)?.grant
        do {
            try tokens.save(credential, for: origin, title: library.blygs[index].title, api: advertised)
        } catch {
            throw .other("Couldn't save the connection to the Keychain.")
        }
        if let replaced { endSignIn(replaced) }
        forgetConnection(origin) // read with the token this one replaces
        tokenAccess[origin] = PostingAccess(capabilities)
        tokenHolders.insert(origin)
        onConnectionsChanged?()
        library.blygs[index].postingAPI = advertised
        library.blygs[index].studioAccess = StudioAccess(capabilities, credential: credential)
        save()
        reconsiderSource(newToken: readingStudio == origin)
        if studio?.studioAccess?.canManage == true, !waitingForManage.isEmpty {
            waitingForManage = []
            triedRequests = []
            Task { await followRequested() }
        }
    }

    func disconnect(_ origin: URL) {
        if let grant = tokens.credential(for: origin)?.grant { endSignIn(grant) }
        tokens.remove(for: origin)
        forgetConnection(origin)
        tokenHolders.remove(origin)
        onConnectionsChanged?()
        guard let index = library.blygs.firstIndex(where: { $0.origin == origin }) else { return }
        library.blygs[index].postingAPI = nil
        library.blygs[index].studioAccess = nil
        library.blygs[index].followsOffered = nil
        if library.readingFrom == origin { library.readingFrom = nil }
        reader.cache.forget(studio: origin)
        save()
        reconsiderSource()
    }

    // MARK: Blogrolls

    /// A blogroll, read and sorted before anything is followed, so the person can be asked first.
    struct BlogrollPlan: Equatable {
        /// The entries to try, in the blogroll's order: not this blyg itself, nor one followed already.
        var toFollow: [Blogroll.Entry] = []
        var alreadyFollowing = 0
        /// The Studio it was compared with and will be followed through, nil for this device's own list.
        var studio: StudioReader.Connection?
    }

    /// Something that couldn't be followed, named for the person to read, with a page to open instead.
    nonisolated struct NotFollowed: Equatable, Sendable {
        var name: String
        /// Its site, not its feed's XML: the page a person can read.
        var link: URL?
    }

    /// What following a blogroll did, for the person to read.
    struct BlogrollResult: Equatable {
        /// Blygs followed, and plain feeds followed.
        var added = 0
        var addedFeeds = 0
        var alreadyFollowing = 0
        /// Entries that couldn't be reached or read, by the name the blogroll gives them.
        var notFollowed: [NotFollowed] = []
        /// Taken, as Studio answered, but not on its list at the address asked for: it followed another address, or said it has
        /// one its list doesn't hold. Only adding this device's own follows fills it, and those stay offered.
        var notListed: [NotFollowed] = []
    }

    enum BlogrollFailure: Error, Equatable {
        case none
        case unreadable(status: Int?)
    }

    /// Fetches and reads the blyg's blogroll (§11). Nothing is followed yet.
    func blogrollPlan(of origin: URL) async throws -> BlogrollPlan {
        if readsFromStudio { return try await studioBlogrollPlan(of: origin) }
        guard let blyg = blyg(origin), let url = Blogroll.url(of: blyg.manifest, origin: origin) else { throw BlogrollFailure.none }
        let fetched: FetchResult
        do { fetched = try await fetcher.get(url) } catch { throw BlogrollFailure.unreadable(status: nil) }
        guard fetched.isOK else { throw BlogrollFailure.unreadable(status: fetched.status) }
        return await plan(Self.readBlogroll(fetched.data), of: origin, followed: Set(library.blygs.map(\.origin)))
    }

    /// Sorts a blogroll's entries into those to follow and those `followed` already.
    func plan(_ entries: [Blogroll.Entry], of origin: URL, followed: Set<URL>) -> BlogrollPlan {
        var plan = BlogrollPlan()
        for entry in entries {
            // Checked by the addresses it's listed under, without fetching anything. One listed some other way
            // (a feed kept apart from its blyg) is caught when it resolves.
            let likely = entry.likelyOrigins
            if likely.contains(origin) { continue }
            if !likely.isDisjoint(with: followed) { plan.alreadyFollowing += 1 } else { plan.toFollow.append(entry) }
        }
        return plan
    }

    @concurrent nonisolated static func readBlogroll(_ data: Data) async -> [Blogroll.Entry] { Blogroll.entries(in: data) }

    /// Follows the blygs and plain feeds a blogroll lists, several at a time, as if each had been added by hand in the
    /// blogroll's order. Once, and add-only: nothing about the blogroll is remembered, and later changes to it aren't
    /// followed. A blyg unfollowed while this runs isn't followed again by it.
    func followBlogroll(_ plan: BlogrollPlan, of origin: URL, progress: (Int, Int) -> Void = { _, _ in }) async -> BlogrollResult {
        if readsFromStudio || plan.studio != nil { return await followBlogrollInStudio(plan, progress: progress) }
        var result = BlogrollResult(alreadyFollowing: plan.alreadyFollowing)
        blogrollsUnderWay += 1
        defer {
            blogrollsUnderWay -= 1
            if blogrollsUnderWay == 0 { unfollowedDuringBlogroll = [] }
        }
        let entries = plan.toFollow
        let missed = await followTogether(entries.map(\.feed), progress: progress) { index in
            guard entries[index].likelyOrigins.isDisjoint(with: self.unfollowedDuringBlogroll) else { return nil }
            return try await self.add(entries[index].feed.absoluteString, in: nil, by: .blogroll)
        } followed: { followed, isNew in
            // Unfollowed while its entry was looked up: `add` leaves it out, and it isn't counted here.
            if followed == origin || unfollowedDuringBlogroll.contains(followed) { return }
            if !isNew {
                result.alreadyFollowing += 1
            } else if blyg(followed)?.isFeed == true {
                result.addedFeeds += 1
            } else {
                result.added += 1
            }
        }
        result.notFollowed = missed.map { NotFollowed(entries[$0]) }
        return result
    }

    /// How many entries of a list are followed at once. Each may have six posts on their way (`Syncer.concurrency`), so
    /// this is few enough that a slow link still brings them all in time.
    nonisolated static let followsAtOnce = 8

    /// How long a list waits before it goes back to a host that asked it to slow down. Shorter in tests.
    @ObservationIgnored var slowDownPause: Duration = .seconds(10)

    /// Follows a list of addresses, `followsAtOnce` at a time, so that a dead one holds up none of the others. Never two on
    /// one host, which many blygs can share: its server has one blyg read at a time, as when the whole list went that way.
    /// What it leaves is what following them one at a time would: the blygs in the list's order, each saved as it lands.
    ///
    /// `follow` is given an entry's index, and returns what it led to, or nil when there was nothing to do. `followed` then
    /// hears whether that was new. An entry whose site answers but that can't be followed is tried once more by itself, after
    /// the others: sharing the link with them may be why. A host that answers 429 is asked nothing more until then, and is
    /// first left alone for `slowDownPause`: with other hosts' entries going on alongside, it may have been asked faster than
    /// by one entry at a time. No more are begun once `isWanted` isn't so.
    /// Returns the entries that couldn't be followed, in the list's order.
    func followTogether(_ addresses: [URL?], while isWanted: () -> Bool = { true }, progress: (Int, Int) -> Void,
                        follow: @escaping @MainActor (Int) async throws -> URL?,
                        followed: (URL, _ isNew: Bool) -> Void = { _, _ in }) async -> [Int] {
        let hosts = addresses.map { $0?.host()?.lowercased() ?? "" }
        var done = 0, missed: [Int] = [], again: [Int] = [], wasLimited = false
        /// Where in the list each blyg this has added comes first.
        var places: [URL: Int] = [:]

        func settle(_ answer: FollowAnswer) {
            switch answer.led {
            case .success(let origin?):
                let place = places[origin]
                if place != nil || !answer.wasThere {
                    places[origin] = min(place ?? answer.index, answer.index)
                    arrange(places)
                }
                followed(origin, place == nil && !answer.wasThere)
            case .success(nil): break
            case .failure: missed.append(answer.index)
            }
            done += 1
            progress(done, hosts.count)
        }

        progress(0, hosts.count)
        await withTaskGroup(of: FollowAnswer.self) { group in
            var waiting = Array(hosts.indices), busy: Set<String> = []
            func startMore() {
                while isWanted(), busy.count < Self.followsAtOnce, let next = waiting.firstIndex(where: { !busy.contains(hosts[$0]) }) {
                    let index = waiting.remove(at: next)
                    busy.insert(hosts[index])
                    group.addTask { await self.answer(at: index, to: follow) }
                }
            }
            startMore()
            for await answer in group {
                busy.remove(hosts[answer.index])
                if case .failure(Resolver.Failure.notFound(_, answered: true, let limited)) = answer.led {
                    again.append(answer.index)
                    if limited {
                        wasLimited = true
                        again += waiting.filter { hosts[$0] == hosts[answer.index] }
                        waiting.removeAll { hosts[$0] == hosts[answer.index] }
                    }
                } else {
                    settle(answer)
                }
                startMore()
            }
        }
        if wasLimited, isWanted() { try? await Task.sleep(for: slowDownPause) }
        for index in again.sorted() {
            guard isWanted() else { break }
            settle(await answer(at: index, to: follow))
        }
        return missed.sorted()
    }

    /// What came of one entry of a list: what it led to, and whether that was followed already when its turn came.
    private struct FollowAnswer: Sendable {
        var index: Int
        var led: Result<URL?, any Error>
        var wasThere = false
    }

    private func answer(at index: Int, to follow: @MainActor (Int) async throws -> URL?) async -> FollowAnswer {
        let before = Set(library.blygs.map(\.origin))
        do {
            let origin = try await follow(index)
            return FollowAnswer(index: index, led: .success(origin), wasThere: origin.map(before.contains) ?? false)
        } catch {
            return FollowAnswer(index: index, led: .failure(error))
        }
    }

    /// Puts the blygs a list added in that list's order, whatever order their answers came in. `places` has each one's place
    /// in it. The others stay where they are.
    private func arrange(_ places: [URL: Int]) {
        var blygs = library.blygs
        let spots = blygs.indices.filter { places[blygs[$0].origin] != nil }
        let ordered = spots.map { blygs[$0] }.sorted { places[$0.origin, default: 0] < places[$1.origin, default: 0] }
        for (spot, blyg) in zip(spots, ordered) { blygs[spot] = blyg }
        guard blygs.map(\.origin) != library.blygs.map(\.origin) else { return }
        library.blygs = blygs
        save()
    }

    func poster(for origin: URL) -> Poster? {
        guard let blyg = blyg(origin), let api = blyg.postingAPI, let client = tokens.client(for: origin, api: api, transport: transport) else { return nil }
        return Poster(client: client, origin: origin)
    }

    /// Whether a reply from `postingFrom` can quote a post on `replyingTo`. A Studio quotes only what it already
    /// holds (§10.2, "quoting follows reading"): its own posts, and posts of blygs it subscribes to. Blyglet's own
    /// follows don't count, because they never reach the Studio.
    enum QuoteAvailability: Equatable, Sendable {
        case available(subscriptionId: String)
        case notFollowed
        case unknown(String)
    }

    /// Whether the token saved for `origin` can post (`PostingAccess`): what its Studio said when it was connected, else
    /// asked now and kept for this connection. Nil when the Studio couldn't be asked or doesn't say, and then it's
    /// asked again next time.
    func postingAccess(postingFrom origin: URL) async -> PostingAccess? {
        if let known = tokenAccess[origin] { return known }
        guard let client = poster(for: origin)?.client else { return nil }
        let connection = connectionChanges[origin]
        let access = await client.postingAccess()
        // Not an answer about a token that has since been replaced or removed.
        guard connectionChanges[origin] == connection else { return nil }
        tokenAccess[origin] = access
        return access
    }

    /// Whether posting from `origin` can size photos: its own Studio bakes `{width=N%}` (see `StudioClient.bakesPhotoWidth`).
    func bakesPhotoWidth(postingFrom origin: URL) async -> Bool {
        guard let client = poster(for: origin)?.client else { return false }
        return await client.bakesPhotoWidth()
    }

    /// Which clips the blyg at `origin` takes (see `StudioClient.clipLimit`).
    func clipLimit(postingTo origin: URL) async -> ClipLimit {
        guard let client = poster(for: origin)?.client else { return .assumed }
        return await client.clipLimit()
    }

    /// Who the composer can suggest when posting from `origin`: its Studio's address book, asked again each time
    /// with the kept copy's validator. Empty when there's no one to suggest or the book can't be read now
    /// (an older Studio has none), and the composer then shows nothing.
    func contacts(postingFrom origin: URL) async -> [StudioContact] {
        guard let client = poster(for: origin)?.client else { return [] }
        let kept = contactBooks[origin]
        let connection = connectionChanges[origin]
        do {
            let book = try await Self.contactBook(of: client, since: kept?.etag) ?? kept
            // Not an answer to a connection that has ended, or been replaced, while it was on its way.
            guard !Task.isCancelled, connectionChanges[origin] == connection else { return [] }
            contactBooks[origin] = book
            return book?.contacts ?? []
        } catch {
            return []
        }
    }

    /// What was read over a connection goes when it does: the book is the owner's own, and the access was the old token's.
    func forgetConnection(_ origin: URL) {
        contactBooks[origin] = nil
        tokenAccess[origin] = nil
        connectionChanges[origin, default: 0] += 1
    }

    @concurrent nonisolated private static func contactBook(of client: StudioClient, since etag: String?) async throws -> ContactBook? {
        try await client.listContacts(etag: etag)
    }

    func quoteAvailability(postingFrom: URL, replyingTo: URL) async -> QuoteAvailability {
        if postingFrom == replyingTo { return .available(subscriptionId: ReplyQuote.ownSubscription) }
        guard let client = poster(for: postingFrom)?.client else { return .unknown("This phone isn't connected to that blyg any more.") }
        do {
            let subscriptions = try await StudioReader.subscriptions(of: client)
            return Self.subscriptionId(for: replyingTo, in: subscriptions).map { .available(subscriptionId: $0) } ?? .notFollowed
        } catch {
            return .unknown((error as? StudioError)?.message ?? error.localizedDescription)
        }
    }

    /// The Studio's subscription to the blyg at `origin`, its address spelled as the app spells one typed in.
    nonisolated static func subscriptionId(for origin: URL, in subscriptions: [StudioSubscription]) -> String? {
        let wanted = BlygURL.candidateOrigin(from: origin.absoluteString) ?? origin
        return subscriptions.first { subscription in
            guard subscription.kind == "blyg", subscription.id?.isEmpty == false,
                  let text = subscription.origin?.trimmingCharacters(in: .whitespaces) else { return false }
            return (BlygURL.candidateOrigin(from: text) ?? URL(string: text)) == wanted
        }?.id
    }

    static func describe(_ failure: ConnectFailure) -> String {
        switch failure {
        case .empty: return "Paste the token first."
        case .rejected: return "The blyg didn't accept that token. Check you copied all of it, and that it's a REST API token."
        // No "you can still read it" here: iOS blocks plain-http loads to public hosts, so often it can't be read either.
        case .needsHTTPS: return StudioClient.needsHTTPS.message + " This blyg's address is http, so this app can't post to it. If it also has an https address, follow that one to post."
        case .feed: return "This is a plain feed, not a blyg, so there's nothing here to post to."
        case .noOwnerAPI(let api): return "There's no Blygger Studio owner API at \(api.absoluteString), so this app can't post to this blyg. You can still read it."
        case .other(let message): return message
        }
    }

    static func describe(_ error: Error) -> String {
        switch error {
        // A `catch` without a pattern hands on `any Error`, though `connect` throws only these.
        case let failure as ConnectFailure: return describe(failure)
        case Syncer.Failure.manifest(let status): return status.map { "Its blyg.json answered \($0)." } ?? "Couldn't reach it."
        case Syncer.Failure.index(let status): return status.map { "Its archive index answered \($0)." } ?? "Couldn't read its archive index."
        case Syncer.Failure.rateLimited: return "It asked us to slow down. Try again later."
        case FeedSyncer.Failure.feed(let status): return status.map { "Its feed answered \($0)." } ?? "Couldn't reach it."
        case FeedSyncer.Failure.notAFeed: return "Its feed couldn't be read as RSS or Atom."
        case Resolver.Failure.notAURL: return "That doesn't look like a web address."
        case Resolver.Failure.notFound(let tried, _, _):
            // iOS refuses plain http to public hosts before any answer, so it can't be anything else.
            if !tried.isEmpty, tried.allSatisfy({ $0.scheme?.lowercased() == "http" }) {
                return "That address is http. Blyglet reads blygs and feeds only at https addresses."
            }
            let list = tried.map { "• \($0.absoluteString)" }.joined(separator: "\n")
            return "No blyg or feed found there. Tried:\n\(list)"
        default: return error.localizedDescription
        }
    }
}

nonisolated extension LibraryModel.NotFollowed {
    /// A blogroll entry, by the name the blogroll gives it.
    init(_ entry: Blogroll.Entry) {
        self.init(name: entry.title ?? entry.feed.host() ?? entry.feed.absoluteString, link: entry.page ?? FeedURL.site(of: entry.feed))
    }
}
