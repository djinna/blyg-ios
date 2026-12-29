import Foundation
import os

/// A connected Studio as the source of what the device reads and follows. With none connected (or none whose token
/// can read), nothing here is used and the device follows and reads on its own.
extension LibraryModel {
    /// The connected Studios this device can read the feeds of: the token must have the read permission.
    var readableStudios: [SavedBlyg] { postingBlygs.filter { $0.studioAccess?.canRead == true } }

    /// The Studio being read: the one picked in Settings when two are connected, else the first.
    var studio: SavedBlyg? {
        let all = readableStudios
        return all.first { $0.origin == library.readingFrom } ?? all.first
    }

    var readsFromStudio: Bool { studio != nil }

    var studioConnection: StudioReader.Connection? { studio.map { connection(to: $0.origin) } }

    private func connection(to origin: URL) -> StudioReader.Connection {
        .init(origin: origin, change: connectionChanges[origin] ?? 0, session: reader.session)
    }

    /// The same with its token from the Keychain, for a request. Views ask `studio`: a Keychain read blocks.
    var studioSource: StudioReader.Source? { studio.flatMap { source(of: $0) } }

    private func source(of blyg: SavedBlyg) -> StudioReader.Source? {
        guard let access = blyg.studioAccess, let client = poster(for: blyg.origin)?.client else { return nil }
        return StudioReader.Source(connection: connection(to: blyg.origin), title: blyg.title, client: client, access: access)
    }

    /// For a follow or an unfollow: the Studio in use, once its token is known to allow one.
    private func managedSource() throws -> StudioReader.Source {
        guard let studio else { throw FollowFailure.other("No Studio is connected.") }
        guard studio.studioAccess?.canManage == true else { throw FollowFailure.needsManage }
        guard let source = source(of: studio) else { throw FollowFailure.other(StudioReader.noToken.message) }
        return source
    }

    /// What to say about the token's end, if anything: five days before, and after.
    func studioNotice(now: Date = .now) -> StudioAccess.Notice { studio?.studioAccess?.notice(now: now) ?? .none }

    /// After a connection starts, ends or changes what it can do: the feed is read again from whichever source is now in use.
    /// `newToken`: the Studio may be the same, but what it refused before it may now answer.
    func reconsiderSource(newToken: Bool = false) {
        let now = studio?.origin
        let before = readingStudio
        let lens = reader.lens
        readingStudio = now
        // Before the share sheet's list is written, so that one Studio's list is never written as another's.
        if now != before || newToken { reader.endSession() }
        publishFollows()
        if now != nil {
            if now != before { sourceChange = Task { await reader.openIfNeeded() } }
            else if newToken { sourceChange = Task { await reader.show(lens) } }
        } else if before != nil {
            sourceChange = Task { await reader.openIfNeeded(); await refreshAll() }
        }
    }

    /// Opens the Studio's feed as the app opens, unless that has begun already.
    func openStudioFeed() {
        guard readsFromStudio, reader.feed == nil else { return }
        sourceChange = Task { await reader.openIfNeeded() }
    }

    /// A blyg connected before the app knew Studio's feeds has never said whether it can be read. Its answer decides the
    /// source, so this returns once it has been asked.
    func sourceSettled() async {
        guard postingBlygs.contains(where: { $0.studioAccess == nil }) else { return }
        let asking = settlingSource ?? Task { await refreshStudioAccess() }
        settlingSource = asking
        await asking.value
        settlingSource = nil
    }

    /// Asks each connected Studio again what its token can do, so a token changed in Studio shows its new boxes. A Studio
    /// that can't be asked keeps what it last said.
    func refreshStudioAccess() async {
        for blyg in postingBlygs {
            guard let api = blyg.postingAPI, let token = tokenStore.token(for: blyg.origin) else { continue }
            let connection = connectionChanges[blyg.origin]
            let client = StudioClient(api: api, token: token, transport: transport)
            guard let capabilities = try? await client.getCapabilities(), let access = StudioAccess(capabilities, token: token),
                  connectionChanges[blyg.origin] == connection else { continue }
            tokenAccess[blyg.origin] = PostingAccess(capabilities)
            setStudioAccess(access, for: blyg.origin)
        }
        reconsiderSource()
    }

    // MARK: Names

    /// A blyg's own name as its `blyg.json` gives it now, for each connected blyg. Reading from a Studio refreshes no blyg,
    /// so one renamed since would keep its old name here, in the share sheet and on the watch.
    func refreshConnectedNames() async {
        for origin in postingBlygs.map(\.origin) {
            let connection = connectionChanges[origin]
            guard let manifest = try? await publishedManifest(of: origin), connectionChanges[origin] == connection else { continue }
            setTitle(manifest.title, for: origin)
            shareName(of: origin)
        }
    }

    /// The share sheet and the watch know a blyg by the name kept with its token. Kept again when the blyg has another.
    func shareName(of origin: URL) {
        guard let blyg = blyg(origin), isConnected(origin),
              let shared = tokenStore.connections().first(where: { $0.origin == origin }), shared.title != blyg.title,
              let token = tokenStore.token(for: origin) else { return }
        do {
            try tokenStore.save(token, for: origin, title: blyg.title, api: shared.api)
            onConnectionsChanged?()
        } catch {
            Log.store.error("couldn't share a blyg's new name: \(String(describing: error), privacy: .public)")
        }
    }

    /// What a blyg's `blyg.json` says now.
    private func publishedManifest(of origin: URL) async throws(BlogrollFailure) -> Manifest {
        guard let answer = try? await fetcher.get(BlygURL.manifest(origin: origin)) else { throw .unreadable(status: nil) }
        guard answer.isOK else { throw .unreadable(status: answer.status) }
        guard let manifest = try? JSONDecoder().decode(Manifest.self, from: answer.data) else { throw .unreadable(status: nil) }
        return manifest
    }

    /// After a post went out from `origin`: the feed it shows in is read again.
    func refreshAfterPosting(from origin: URL) async {
        guard let studio else { return await refresh(origin) }
        if studio.origin == origin { await reader.feed?.read() }
    }

    // MARK: Whole posts

    /// The whole of a post in Studio's feed, whose row carries only what the feed shows: its author, its first date, its
    /// own citation and, for a followed post, its version. The owner's own row has no version, which a reply names, until
    /// this reads it. Nil for a row that isn't Studio's, when Studio can't be asked, and when its connection has changed since.
    func fullDocument(for entry: TimelineEntry) async -> ItemDocument? {
        guard let item = entry.studioItem, let source = source(for: item) else { return nil }
        let isOwn = item.subscription == ReplyQuote.ownSubscription
        let found = isOwn ? try? await source.client.getPublishedItem(id: item.id, origin: source.origin)
            : try? await source.client.getImportedItem(subscription: item.subscription, id: item.id, origin: entry.origin)
        guard var document = found, connection(to: source.origin) == source.connection else { return nil }
        if isOwn { document.author = blyg(source.origin)?.manifest.author }
        return document
    }

    /// The versions of a followed post, with their notes. Studio asks the post's own blyg, so this can take longer than the post.
    func versionHistory(of entry: TimelineEntry) async -> [ItemDocument.ChangelogEntry] {
        guard let item = entry.studioItem, item.subscription != ReplyQuote.ownSubscription, let source = source(for: item) else { return [] }
        let versions = try? await source.client.getImportedHistory(subscription: item.subscription, id: item.id)
        return connection(to: source.origin) == source.connection ? versions ?? [] : []
    }

    /// The Studio a row came from, which needn't be the one being read by the time the row is opened.
    private func source(for item: TimelineEntry.StudioItem) -> StudioReader.Source? { blyg(item.studio).flatMap { source(of: $0) } }

    // MARK: Following through the Studio

    /// What a Studio found at an address, shown before anything is followed. Confirming it follows that address on that Studio,
    /// whatever has been typed or connected since.
    struct StudioMatch {
        var address: String
        var found: SubscriptionPreview
        var studio: StudioReader.Connection
    }

    static let studioChanged = FollowFailure.other("The Studio this phone reads from has changed. Look the address up again.")

    func studioFollowPreview(_ address: String) async throws -> StudioMatch {
        let source = try managedSource()
        return StudioMatch(address: address, found: try await source.client.previewSubscription(address), studio: source.connection)
    }

    /// Follows what the person was shown and confirmed.
    @discardableResult
    func studioFollow(_ match: StudioMatch) async throws -> StudioSubscription {
        let source = try managedSource()
        guard source.connection == match.studio else { throw Self.studioChanged }
        return try await follow(match.address, through: source)
    }

    /// Every follow through a Studio. `backfill`: Studio fetches the blyg's earlier posts at once, rather than at its next look round.
    private func follow(_ address: String, through source: StudioReader.Source, backfill: Bool = true) async throws -> StudioSubscription {
        guard reader.isCurrent(source) else { throw Self.studioChanged }
        let made = try await source.client.createSubscription(address, backfill: backfill)
        #if DEBUG
        LaunchFlags.keepReceipt(made.id)
        #endif
        guard reader.isCurrent(source) else { return made }
        // Asked for from the share sheet too: left waiting, that request would follow it again after an unfollow.
        if let followed = StudioReader.address(of: made) { follows.removeRequest(followed) }
        await reader.noteFollowed(made, fetchingPosts: backfill, by: source)
        return made
    }

    func studioUnfollow(_ id: String) async throws {
        let source = try managedSource()
        let address = reader.subscriptions.first { $0.id == id }.flatMap(StudioReader.address(of:))
        // Before Studio is asked: neither a blogroll under way nor a share sheet request may follow it again meanwhile.
        if let address {
            follows.removeRequest(address)
            if blogrollsUnderWay > 0 { unfollowedDuringBlogroll.insert(address) }
        }
        do {
            try await source.client.deleteSubscription(id: id)
        } catch {
            if let address { unfollowedDuringBlogroll.remove(address) }
            throw error
        }
        // Off this device's own list too, or disconnecting would bring it back.
        if let address, reader.isCurrent(source) { deviceFollows.filter { Self.isFollowed($0, in: [address]) }.forEach { remove($0.origin) } }
        await reader.noteUnfollowed(id: id, by: source)
    }

    /// A share sheet request, followed in the Studio. Nothing here asks again: the sheet already showed the blyg, so only that
    /// blyg is followed, not whatever its address leads to by now.
    func followInStudio(_ request: FollowRequest, while isSame: () -> Bool) async {
        /// Whether an answer still settles this request: it doesn't once the connection asked over has ended, nor when the blyg
        /// was unfollowed or followed by hand while Studio looked.
        func counts() -> Bool { isSame() && follows.requests().contains { $0.id == request.id } }
        guard counts() else { return }
        do {
            let source = try managedSource()
            let address = request.address.absoluteString
            let found = try await source.client.previewSubscription(address)
            guard counts() else { return }
            guard found.kind == "blyg", found.origin.flatMap({ BlygURL.candidateOrigin(from: $0) }) == request.address else { return countFailure(of: request) }
            _ = try await follow(address, through: source)
            if counts() { follows.remove(request) }
        } catch {
            guard counts() else { return }
            switch error {
            case FollowFailure.alreadyFollowed: follows.remove(request)
            // Kept, and said in the feed: connecting a token that can follow brings it through (`connect`).
            case FollowFailure.needsManage: waitingForManage.append(request.title)
            default: countFailure(of: request)
            }
        }
    }

    // MARK: Blogrolls through the Studio

    func studioBlogrollPlan(of origin: URL) async throws -> BlogrollPlan {
        guard let studio, studio.studioAccess?.canManage == true else { throw FollowFailure.needsManage }
        let connection = connection(to: studio.origin)
        let manifest: Manifest
        if let known = blyg(origin) {
            // This phone's copy isn't refreshed while it reads from a Studio: only the blyg itself can say it has no blogroll.
            do {
                manifest = known.isFeed ? known.manifest : try await publishedManifest(of: origin)
            } catch {
                guard known.manifest.blogroll != nil else { throw error }
                manifest = known.manifest
            }
        } else if let found = try? await Resolver(fetcher: fetcher, blygsOnly: true).resolve(origin.absoluteString) {
            manifest = found.manifest
        } else {
            throw BlogrollFailure.unreadable(status: nil)
        }
        guard let url = Blogroll.url(of: manifest, origin: origin) else { throw BlogrollFailure.none }
        let fetched: FetchResult
        do { fetched = try await fetcher.get(url) } catch { throw BlogrollFailure.unreadable(status: nil) }
        guard fetched.isOK else { throw BlogrollFailure.unreadable(status: fetched.status) }
        if !reader.listIsCurrent { try? await reader.readSubscriptions() }
        var plan = await plan(Self.readBlogroll(fetched.data), of: origin, followed: studioFollowed)
        plan.studio = connection
        return plan
    }

    /// The addresses the Studio follows, as it last said.
    var studioFollowed: Set<URL> { Set(reader.subscriptions.compactMap(StudioReader.address(of:))) }

    /// One follow a second, with no backfill of old posts, so a long blogroll doesn't ask Studio to fetch whole archives. A
    /// blyg unfollowed while this runs isn't followed again by it, and nothing more is followed once the Studio is no longer
    /// the one the plan was made for.
    func followBlogrollInStudio(_ plan: BlogrollPlan, progress: (Int, Int) -> Void) async -> BlogrollResult {
        var result = BlogrollResult(alreadyFollowing: plan.alreadyFollowing)
        blogrollsUnderWay += 1
        defer {
            blogrollsUnderWay -= 1
            if blogrollsUnderWay == 0 { unfollowedDuringBlogroll = [] }
        }
        let source = (try? managedSource()).flatMap { $0.connection == plan.studio ? $0 : nil }
        for (index, entry) in plan.toFollow.enumerated() {
            progress(index, plan.toFollow.count)
            do {
                guard let source, reader.isCurrent(source) else { throw Self.studioChanged }
                if index > 0 { try? await Task.sleep(for: studioFollowPace) }
                if await isUnfollowed(entry, asking: source) { continue }
                let made = try await follow(entry.feed.absoluteString, through: source, backfill: false)
                if made.kind == "blyg" { result.added += 1 } else { result.addedFeeds += 1 }
            } catch FollowFailure.alreadyFollowed {
                result.alreadyFollowing += 1
            } catch {
                result.notFollowed.append(NotFollowed(entry))
            }
        }
        progress(plan.toFollow.count, plan.toFollow.count)
        return result
    }

    /// Whether the person unfollowed what this entry leads to since the blogroll began. An address can lead to a blyg it doesn't
    /// name, so once something has been unfollowed Studio is asked where each one goes before it is followed.
    private func isUnfollowed(_ entry: Blogroll.Entry, asking source: StudioReader.Source) async -> Bool {
        guard !unfollowedDuringBlogroll.isEmpty else { return false }
        guard entry.likelyOrigins.isDisjoint(with: unfollowedDuringBlogroll) else { return true }
        guard let found = try? await source.client.previewSubscription(entry.feed.absoluteString), let address = StudioReader.address(of: found) else { return false }
        return unfollowedDuringBlogroll.contains(address)
    }

    // MARK: Follow lists

    static let connectionChanged = FollowFailure.other("The connection to your Studio changed meanwhile, so this stopped. Try again.")

    /// What a Studio follows, and when it said so if it couldn't be asked just now. The connection can end while it's asked: the
    /// caller checks before using the answer.
    private func studioList(of origin: URL) async throws -> (subscriptions: [StudioSubscription], savedOn: Date?) {
        do {
            guard let blyg = blyg(origin), let source = source(of: blyg) else { throw StudioReader.noToken }
            return (try await StudioReader.subscriptions(of: source.client), nil)
        } catch {
            let kept = await reader.cache.kept(for: origin)
            guard let read = kept.listRead else { throw error }
            return (kept.subscriptions, read)
        }
    }

    /// The follows in use as OPML: the Studio's list while one is the source, else this device's own. `savedOn` is set when
    /// Studio couldn't be asked and the list is the one last read from it; with none saved, this throws.
    func followsAsOPML() async throws -> (data: Data, savedOn: Date?) {
        guard let studio else { return (Self.opml(of: library.blygs), nil) }
        let connection = studioConnection
        let list = try await studioList(of: studio.origin)
        guard studioConnection == connection else { throw Self.connectionChanged }
        let entries = list.subscriptions.compactMap { subscription in
            StudioReader.address(of: subscription).map {
                OPML.Entry(title: subscription.title ?? "", address: $0, isFeed: subscription.kind != "blyg")
            }
        }
        return (OPML.make(title: "Blyglet follows", entries: entries), list.savedOn)
    }

    static func opml(of blygs: [SavedBlyg]) -> Data {
        OPML.make(title: "Blyglet follows", entries: blygs.map { OPML.Entry(title: $0.title, address: $0.origin, isFeed: $0.isFeed) })
    }

    // MARK: Offering the device's follows to the Studio

    /// The blygs and feeds this device follows on its own, unused while a Studio is the source. A connected blyg is the person's
    /// own. So is one just added to be connected, whose token is still to come.
    private var deviceFollows: [SavedBlyg] {
        readsFromStudio ? library.blygs.filter { !isConnected($0.origin) && !addedToConnect.contains($0.origin) } : []
    }

    /// Adds the person's own blyg, to be connected next.
    func addToConnect(_ input: String) async throws -> URL {
        let origin = try await add(input)
        addedToConnect.insert(origin)
        return origin
    }

    /// Those of them the Studio doesn't follow, until the offer is settled. Empty until the Studio has said what it follows: a
    /// saved or missing list would name blygs that are there already.
    var followsToOffer: [SavedBlyg] {
        guard reader.listIsCurrent, studio?.followsOffered != true else { return [] }
        let followed = studioFollowed
        return deviceFollows.filter { !Self.isFollowed($0, in: followed) }
    }

    private static func isFollowed(_ blyg: SavedBlyg, in followed: Set<URL>) -> Bool {
        followed.contains(blyg.origin) || followed.contains(FeedURL.normalized(blyg.origin))
    }

    /// Adds the follows the person was shown to the Studio, as a blogroll is. The device's own list stays as it is, to go back to
    /// once the Studio is disconnected. Studio's answer alone doesn't end the offer: it ends once Studio's list holds each one at
    /// the address this device follows (`settleEmptyOffer`, as each follow is taken). A follow Studio made at another address, or
    /// one it says it has though its list doesn't, stays offered and is named in `notListed`.
    func copyFollowsToStudio(_ shown: [SavedBlyg], progress: (Int, Int) -> Void = { _, _ in }) async -> BlogrollResult {
        let connection = studioConnection
        let entries = shown.map { Blogroll.Entry(title: $0.title, feed: $0.origin, page: $0.isFeed ? nil : $0.origin) }
        var result = await followBlogrollInStudio(BlogrollPlan(toFollow: entries, studio: connection), progress: progress)
        guard studioConnection == connection else { return result }
        let followed = studioFollowed, refused = result.notFollowed
        result.notListed = zip(shown, entries).compactMap { blyg, entry in
            Self.isFollowed(blyg, in: followed) || refused.contains(NotFollowed(entry)) ? nil : NotFollowed(entry)
        }
        return result
    }

    /// A Studio that follows everything the device does has nothing to be asked about.
    func settleEmptyOffer() { if reader.listIsCurrent, followsToOffer.isEmpty { settleOffer() } }

    // MARK: Disconnecting

    /// Disconnects a Studio once this device follows the same blygs by itself, so reading goes on. Returns what it couldn't
    /// follow. Throws, still connected and having followed nothing, when the Studio's list can't be read and none is saved. Throws
    /// too, following nothing more, once its session ends: another Studio is read, its token is replaced or it's disconnected.
    func disconnectKeepingFollows(_ origin: URL, progress: (Int, Int) -> Void = { _, _ in }) async throws -> [NotFollowed] {
        let connection = connection(to: origin)
        func isSame() -> Bool { self.connection(to: origin) == connection }
        let list = try await studioList(of: origin).subscriptions
        var missed: [NotFollowed] = []
        for (index, subscription) in list.enumerated() {
            guard isSame() else { throw Self.connectionChanged }
            progress(index, list.count)
            guard let address = StudioReader.address(of: subscription), blyg(address) == nil else { continue }
            // One list of a blyg's posts: followed here, its address would bring the whole blyg.
            let followed = subscription.isHopper ? nil : try? await add(address.absoluteString, if: isSame)
            if followed == nil {
                missed.append(NotFollowed(name: StudioReader.name(of: subscription), link: subscription.kind == "blyg" ? address : FeedURL.site(of: address)))
            }
        }
        guard isSame() else { throw Self.connectionChanged }
        progress(list.count, list.count)
        disconnect(origin)
        return missed
    }
}
