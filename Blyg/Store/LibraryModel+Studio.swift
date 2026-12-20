import Foundation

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

    /// The same with its token from the Keychain, for a request. Views ask `studio`: a Keychain read blocks.
    var studioSource: StudioReader.Source? { studio.flatMap { source(of: $0) } }

    private func source(of blyg: SavedBlyg) -> StudioReader.Source? {
        guard let access = blyg.studioAccess, let client = poster(for: blyg.origin)?.client else { return nil }
        return StudioReader.Source(origin: blyg.origin, title: blyg.title, client: client, access: access)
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
        readingStudio = now
        publishFollows()
        if now != nil {
            if now != before { sourceChange = Task { await reader.openIfNeeded() } }
            else if newToken { sourceChange = Task { await reader.show(reader.lens) } }
        } else if before != nil {
            sourceChange = Task { await reader.openIfNeeded(); await refreshAll() }
        }
    }

    /// Opens the Studio's feed as the app opens, unless that has begun already.
    func openStudioFeed() {
        guard readsFromStudio, reader.feed == nil else { return }
        sourceChange = Task { await reader.openIfNeeded() }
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
            setStudioAccess(access, for: blyg.origin)
        }
        reconsiderSource()
    }

    /// After a post went out from `origin`: the feed it shows in is read again.
    func refreshAfterPosting(from origin: URL) async {
        guard let studio else { return await refresh(origin) }
        if studio.origin == origin { await reader.feed?.read() }
    }

    // MARK: Whole posts

    /// The whole of a post in Studio's feed, whose row carries only what the feed shows: its author, its first date, its
    /// own citation and, for the owner's own, its version. Nil for a row that isn't Studio's, and when Studio can't be asked.
    func fullDocument(for entry: TimelineEntry) async -> ItemDocument? {
        guard let item = entry.studioItem, let source = studioSource else { return nil }
        if item.subscription == ReplyQuote.ownSubscription {
            guard var document = try? await source.client.getPublishedItem(id: item.id, origin: source.origin) else { return nil }
            document.author = blyg(source.origin)?.manifest.author
            return document
        }
        return try? await source.client.getImportedItem(subscription: item.subscription, id: item.id, origin: entry.origin)
    }

    /// The versions of a followed post, with their notes. Studio asks the post's own blyg, so this can take longer than the post.
    func versionHistory(of entry: TimelineEntry) async -> [ItemDocument.ChangelogEntry] {
        guard let item = entry.studioItem, item.subscription != ReplyQuote.ownSubscription, let source = studioSource else { return [] }
        return (try? await source.client.getImportedHistory(subscription: item.subscription, id: item.id)) ?? []
    }

    // MARK: Following through the Studio

    /// What Studio found at an address, before anything is followed: the person confirms it.
    func studioFollowPreview(_ input: String) async throws -> SubscriptionPreview {
        try await managedSource().client.previewSubscription(input)
    }

    /// `backfill`: Studio fetches the blyg's earlier posts at once, rather than at its next look round.
    @discardableResult
    func studioFollow(_ address: String, backfill: Bool = true) async throws -> StudioSubscription {
        let made = try await managedSource().client.createSubscription(address, backfill: backfill)
        reader.noteFollowed(made, fetchingPosts: backfill)
        return made
    }

    func studioUnfollow(_ id: String) async throws {
        try await managedSource().client.deleteSubscription(id: id)
        await reader.noteUnfollowed(id: id)
    }

    /// A share sheet request, followed in the Studio. Nothing here asks again: the sheet already showed the blyg.
    func followInStudio(_ request: FollowRequest) async {
        guard follows.requests().contains(where: { $0.id == request.id }) else { return }
        do {
            try await studioFollow(request.address.absoluteString)
            follows.remove(request)
        } catch FollowFailure.alreadyFollowed {
            follows.remove(request)
        } catch FollowFailure.needsManage {
            // Kept, and said in the feed: connecting a token that can follow brings it through (`connect`).
            waitingForManage.append(request.title)
        } catch {
            countFailure(of: request)
        }
    }

    // MARK: Blogrolls through the Studio

    func studioBlogrollPlan(of origin: URL) async throws -> BlogrollPlan {
        guard studio?.studioAccess?.canManage == true else { throw FollowFailure.needsManage }
        let manifest: Manifest
        if let known = blyg(origin) {
            manifest = known.manifest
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
        return await plan(Self.readBlogroll(fetched.data), of: origin, followed: studioFollowed)
    }

    /// The addresses the Studio follows, as it last said.
    var studioFollowed: Set<URL> { Set(reader.subscriptions.compactMap(StudioReader.address(of:))) }

    /// One follow a second, with no backfill of old posts, so a long blogroll doesn't ask Studio to fetch whole archives.
    func followBlogrollInStudio(_ plan: BlogrollPlan, progress: (Int, Int) -> Void) async -> BlogrollResult {
        var result = BlogrollResult(alreadyFollowing: plan.alreadyFollowing)
        for (index, entry) in plan.toFollow.enumerated() {
            progress(index, plan.toFollow.count)
            if index > 0 { try? await Task.sleep(for: studioFollowPace) }
            do {
                let made = try await studioFollow(entry.feed.absoluteString, backfill: false)
                if made.kind == "blyg" { result.added += 1 } else { result.addedFeeds += 1 }
            } catch FollowFailure.alreadyFollowed {
                result.alreadyFollowing += 1
            } catch {
                result.notFollowed.append(NotFollowed(name: entry.title ?? entry.feed.host() ?? entry.feed.absoluteString,
                                                      link: entry.page ?? FeedURL.site(of: entry.feed)))
            }
        }
        progress(plan.toFollow.count, plan.toFollow.count)
        return result
    }

    // MARK: Follow lists

    /// What a Studio follows, and when it said so if it couldn't be asked just now.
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
        let list = try await studioList(of: studio.origin)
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

    // MARK: Moving the device's follows to the Studio

    /// The blygs and feeds this device follows on its own while a Studio is the source. A connected blyg is the person's own.
    /// So is one just added to be connected, whose token is still to come.
    var deviceFollows: [SavedBlyg] {
        readsFromStudio ? library.blygs.filter { !isConnected($0.origin) && !addedToConnect.contains($0.origin) } : []
    }

    /// Adds the person's own blyg, to be connected next.
    func addToConnect(_ input: String) async throws -> URL {
        let origin = try await add(input)
        addedToConnect.insert(origin)
        return origin
    }

    /// Those the Studio doesn't follow, for the person to move or save. None until the Studio has said what it follows:
    /// a saved or missing list would name blygs that are there already.
    var migrationCandidates: [SavedBlyg] {
        guard reader.listIsCurrent else { return [] }
        let followed = studioFollowed
        return deviceFollows.filter { !followed.contains($0.origin) && !followed.contains(FeedURL.normalized($0.origin)) }
    }

    /// With everything the device follows on the Studio's list too, there's nothing to ask about: the device's own list has
    /// moved. Left here, a blyg unfollowed in Studio later would be offered as one to add again.
    func dropFollowsStudioHolds() {
        guard reader.listIsCurrent, !keepingFollows, migrationCandidates.isEmpty else { return }
        removeFromDevice(deviceFollows)
    }

    struct MigrationResult: Equatable {
        var moved = 0
        var alreadyThere = 0
        /// Left on the device's list: Studio didn't take them.
        var kept: [NotFollowed] = []
    }

    /// Adds each of the device's follows to the Studio, and takes off the device's list only those the Studio holds
    /// now. One that failed stays on the device's list, named, so nothing is lost without the person seeing it.
    func moveFollowsToStudio(progress: (Int, Int) -> Void = { _, _ in }) async -> MigrationResult {
        var result = MigrationResult()
        try? await reader.readSubscriptions()
        func leave(_ blyg: SavedBlyg) {
            result.kept.append(NotFollowed(name: blyg.title, link: blyg.isFeed ? FeedURL.site(of: blyg.origin) : blyg.origin))
        }
        // Without the Studio's list nothing is known to be safe there, so nothing is taken off this one.
        guard reader.listIsCurrent else { deviceFollows.forEach(leave); return result }
        let candidates = migrationCandidates
        var failed: Set<URL> = []
        for (index, blyg) in candidates.enumerated() {
            progress(index, candidates.count)
            if index > 0 { try? await Task.sleep(for: studioFollowPace) }
            do {
                try await studioFollow(blyg.origin.absoluteString, backfill: false)
                result.moved += 1
            } catch FollowFailure.alreadyFollowed {
                result.alreadyThere += 1
            } catch {
                failed.insert(blyg.origin)
                leave(blyg)
            }
        }
        progress(candidates.count, candidates.count)
        removeFromDevice(deviceFollows.filter { !failed.contains($0.origin) })
        return result
    }

    /// After the device's list is saved as a file: it is no longer needed here.
    func finishSavingFollows() { removeFromDevice(deviceFollows) }

    // MARK: Disconnecting

    /// Disconnects a Studio once this device follows the same blygs by itself, so reading goes on. Returns what it couldn't
    /// follow. Throws, still connected and having followed nothing, when the Studio's list can't be read and none is saved.
    func disconnectKeepingFollows(_ origin: URL, progress: (Int, Int) -> Void = { _, _ in }) async throws -> [NotFollowed] {
        let list = try await studioList(of: origin).subscriptions
        keepingFollows = true
        defer { keepingFollows = false }
        var missed: [NotFollowed] = []
        for (index, subscription) in list.enumerated() {
            progress(index, list.count)
            guard let address = StudioReader.address(of: subscription), blyg(address) == nil else { continue }
            // One list of a blyg's posts: followed here, its address would bring the whole blyg.
            let followed = subscription.isHopper ? nil : try? await add(address.absoluteString)
            if followed == nil {
                missed.append(NotFollowed(name: StudioReader.name(of: subscription), link: subscription.kind == "blyg" ? address : FeedURL.site(of: address)))
            }
        }
        progress(list.count, list.count)
        disconnect(origin)
        return missed
    }
}
