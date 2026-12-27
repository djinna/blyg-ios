import Foundation

// What a connected Studio reads out through `GET {api}/reading` (operation `listReading`), and the subscription
// calls that follow and unfollow through it. Shapes recorded from Studio 0.80.0's own code (see BUILD.md,
// "Studio check list"); a member that isn't there or is the wrong type reads as absent, so a Studio that adds or
// reshapes something doesn't stop the feed.

/// One of Studio's private reading views, each a `listReading` query.
nonisolated enum ReadingLens: Hashable, Sendable, Codable {
    case feed, mentions, saved, background, raw
    case hopper(id: String)
    /// One followed blyg's own posts (`sub=ID`).
    case subscription(id: String)

    /// `order` is never sent: the owner's own setting in Studio decides it.
    var query: [URLQueryItem] {
        switch self {
        case .feed: []
        case .mentions: [URLQueryItem(name: "mentions", value: "true")]
        case .saved: [URLQueryItem(name: "shelf", value: "true")]
        case .background: [URLQueryItem(name: "background", value: "true")]
        case .raw: [URLQueryItem(name: "raw", value: "true")]
        case .hopper(let id): [URLQueryItem(name: "hopper", value: id)]
        case .subscription(let id): [URLQueryItem(name: "sub", value: id)]
        }
    }

    /// Studio's own name for it, in Studio's order.
    var title: String? {
        switch self {
        case .feed: "Feed"
        case .mentions: "Mentions"
        case .saved: "Saved"
        case .background: "Background"
        case .raw: "Raw"
        case .hopper, .subscription: nil
        }
    }

    var storageKey: String {
        switch self {
        case .hopper(let id): "hopper:\(id)"
        case .subscription(let id): "sub:\(id)"
        default: title?.lowercased() ?? "feed"
        }
    }

    static let fixed: [ReadingLens] = [.feed, .mentions, .saved, .background, .raw]
}

nonisolated struct ReadingEntry: Codable, Sendable, Equatable {
    var key: String
    var source: String
    var kind: String
    var withdrawn: Bool
    /// A plain RSS or Atom entry, not a blyg's post.
    var l0: Bool
    var contentHtml: String
    var displayAt: String
    var imported: Imported?
    var own: Own?
    var inResponseTo: Answered?
    /// The posts of a thread's burst, listed on the thread.
    var parts: [Part]

    nonisolated struct Imported: Codable, Sendable, Equatable {
        var subscriptionId: String
        var subscriptionTitle: String
        var remoteId: String
        var sourceUrl: String?
        var version: Int
    }

    nonisolated struct Own: Codable, Sendable, Equatable {
        var id: String
        /// Published privately. Only a token with the private-notes permission is sent these, and the app never saves one.
        var `private`: Bool
        /// Not published yet: a hopper can hold the owner's drafts beside what they read. Never saved either.
        var draft = false
    }

    nonisolated struct Answered: Codable, Sendable, Equatable {
        var label: String?
        var url: String?
        var origin: String?
        var id: String?
        var version: Int?
        var excerpt: String?
        /// The subscription the answered post came by, when Studio holds it (`ReplyQuote.ownSubscription` for the owner's own).
        var sub: String?

        /// The reply's stub as a post's page and row show it ("Replying to ..."). `source` is the answered blyg's name when
        /// the app knows it. Studio's own label names the post, by its heading or as "a fragment", so it comes second.
        func stub(source: String?) -> ItemDocument.StubOf? {
            var cited: [String: Any] = [:]
            if let name = [source, label].compactMap({ $0?.trimmingCharacters(in: .whitespacesAndNewlines) }).first(where: { !$0.isEmpty }) {
                cited["source"] = name
            }
            if let excerpt, !excerpt.isEmpty { cited["excerpt"] = excerpt }
            if let url { cited["url"] = url }
            var json: [String: Any] = [:]
            if let origin { json["origin"] = origin }
            if let id { json["id"] = id }
            if let version { json["version"] = version }
            if let url { json["url"] = url }
            if !cited.isEmpty { json["cited"] = cited }
            guard !json.isEmpty, let data = try? JSONSerialization.data(withJSONObject: json) else { return nil }
            return try? JSONDecoder().decode(ItemDocument.StubOf.self, from: data)
        }
    }

    nonisolated struct Part: Codable, Sendable, Equatable {
        var id: String
        var label: String
    }

    var isPrivate: Bool { own?.private == true }

    /// Whether the app may keep it for reading offline: only what anyone could read at its address, which can't be said of one
    /// of the owner's own that couldn't be read.
    var isPublic: Bool { own.map { !$0.private && !$0.draft } ?? (source == "imported") }

    init(key: String, source: String, kind: String = "fragment", withdrawn: Bool = false, l0: Bool = false,
         contentHtml: String, displayAt: String, imported: Imported? = nil, own: Own? = nil,
         inResponseTo: Answered? = nil, parts: [Part] = []) {
        self.key = key; self.source = source; self.kind = kind; self.withdrawn = withdrawn; self.l0 = l0
        self.contentHtml = contentHtml; self.displayAt = displayAt; self.imported = imported; self.own = own
        self.inResponseTo = inResponseTo; self.parts = parts
    }

    private enum CodingKeys: String, CodingKey {
        case key, source, kind, withdrawn, l0, contentHtml, displayAt, imported, own, inResponseTo, parts
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        key = try c.decode(String.self, forKey: .key)
        source = try c.decode(String.self, forKey: .source)
        displayAt = try c.decode(String.self, forKey: .displayAt)
        kind = (try? c.decode(String.self, forKey: .kind)) ?? "fragment"
        withdrawn = (try? c.decode(Bool.self, forKey: .withdrawn)) ?? false
        l0 = (try? c.decode(Bool.self, forKey: .l0)) ?? false
        contentHtml = (try? c.decode(String.self, forKey: .contentHtml)) ?? ""
        imported = try? c.decode(Imported.self, forKey: .imported)
        own = try? c.decode(Own.self, forKey: .own)
        inResponseTo = try? c.decode(Answered.self, forKey: .inResponseTo)
        parts = (try? c.decode([Part].self, forKey: .parts)) ?? []
    }
}

nonisolated extension ReadingEntry.Imported {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        subscriptionId = try c.decode(String.self, forKey: .subscriptionId)
        remoteId = try c.decode(String.self, forKey: .remoteId)
        subscriptionTitle = (try? c.decode(String.self, forKey: .subscriptionTitle)) ?? ""
        sourceUrl = try? c.decode(String.self, forKey: .sourceUrl)
        version = (try? c.decode(Int.self, forKey: .version)) ?? 1
    }
}

nonisolated extension ReadingEntry.Own {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        // Studio sends these two only when they're true, so one that's there counts as true unless it says false: null does too.
        func isMarked(_ key: CodingKeys) -> Bool { c.contains(key) && (try? c.decode(Bool.self, forKey: key)) != false }
        `private` = isMarked(.private)
        draft = isMarked(.draft)
    }
}

/// One page of `listReading`: the entries, and where the next page starts (nil on the last).
nonisolated struct ReadingPage: Sendable, Equatable {
    var entries: [ReadingEntry]
    var nextCursor: String?
    /// The validator for asking whether this first page has changed.
    var etag: String?
}

nonisolated struct StudioHopper: Codable, Sendable, Equatable, Hashable, Identifiable {
    var id: String
    var name: String
}

/// What `POST /subscriptions` answers without `confirm`: what Studio found at the address, before anything is followed.
nonisolated struct SubscriptionPreview: Decodable, Sendable, Equatable {
    var kind: String
    var title: String?
    var feedUrl: String?
    var origin: String?

    var isFeed: Bool { kind == "rss" }
    /// One public hopper of a blyg, at that list's own address: Studio follows the list, not the whole blyg.
    var isHopper: Bool { kind == "hopper" }
}

nonisolated enum FollowFailure: Error, Equatable {
    /// 403: the token lacks the manage permission.
    case needsManage
    /// 409: Studio follows it already.
    case alreadyFollowed
    /// 422: Studio couldn't reach a blyg or feed at that address.
    case unreachable
    case other(String)
}

nonisolated extension StudioClient {
    /// One page of a reading view. `limit` is at most 50 (Studio's own cap). The first page can carry the `etag` of an
    /// earlier read, and a 304 answers nil. A `cursor-expired` answer (409) is thrown as `StudioError`: start again from the first page.
    /// Off the main actor, as the calls below that decode posts are: a page holds fifty posts in full.
    @concurrent func listReading(_ lens: ReadingLens, cursor: String? = nil, limit: Int = 50, etag: String? = nil) async throws -> ReadingPage? {
        struct Answer: Decodable {
            var items: [Lossy<ReadingEntry>]
            var page: Page?
            struct Page: Decodable { var nextCursor: String? }
        }
        let (data, response) = try await exchange(Requests.listReading(api: api, token: token, lens: lens, cursor: cursor, limit: limit, etag: etag))
        if response.statusCode == 304, etag != nil { return nil }
        let answer: Answer = try Self.decode(data, response)
        return ReadingPage(entries: answer.items.compactMap(\.value), nextCursor: answer.page?.nextCursor,
                           etag: response.value(forHTTPHeaderField: "ETag"))
    }

    /// Every hopper, following the cursor through each page as `listSubscriptions` does.
    func listHoppers() async throws -> [StudioHopper] {
        struct Answer: Decodable { var items: [Lossy<StudioHopper>]; var page: StudioSubscriptionPage.Page? }
        var all: [StudioHopper] = []
        var cursor: String?
        repeat {
            let answer: Answer = try await send(Requests.listHoppers(api: api, token: token, cursor: cursor))
            all += answer.items.compactMap(\.value)
            cursor = answer.page?.nextCursor
        } while cursor != nil && all.count < 2000
        return all
    }

    /// One post of a followed blyg, whole, as the copy Studio holds. `origin` is the blyg's address. Studio's answer has no
    /// version notes: `getImportedHistory` has them.
    @concurrent func getImportedItem(subscription: String, id: String, origin: URL) async throws -> ItemDocument {
        struct Answer: Decodable {
            var kind: String, version: Int, created: String, updated: String, contentHtml: String
            var page: String?
            var author: Author?
            var media: [Lossy<ItemDocument.Media>]?
            var transclusions: [Lossy<ItemDocument.Transclusion>]?
            var stubOf: ItemDocument.StubOf?
        }
        let answer: Answer = try await send(Requests.request("GET", Requests.importedItem(api: api, subscription: subscription, id: id), token: token))
        return ItemDocument(id: id, kind: answer.kind, version: answer.version, created: answer.created, updated: answer.updated,
                            origin: origin.absoluteString, page: answer.page, author: answer.author, contentHTML: answer.contentHtml,
                            media: (answer.media ?? []).compactMap(\.value), stubOf: answer.stubOf,
                            transclusions: (answer.transclusions ?? []).compactMap(\.value))
    }

    /// A followed post's versions and their notes. Studio reads them from the post's own blyg when asked.
    @concurrent func getImportedHistory(subscription: String, id: String) async throws -> [ItemDocument.ChangelogEntry] {
        struct Answer: Decodable { var changelog: [Lossy<ItemDocument.ChangelogEntry>] }
        let url = Requests.importedItem(api: api, subscription: subscription, id: id).appending(path: "history")
        let answer: Answer = try await send(Requests.request("GET", url, token: token))
        return answer.changelog.compactMap(\.value)
    }

    /// One of the owner's own posts as it is published, or nil when it isn't (a draft). Its answer carries the newest
    /// version's note, and no older ones.
    @concurrent func getPublishedItem(id: String, origin: URL) async throws -> ItemDocument? {
        struct Answer: Decodable {
            var created: String
            var media: [Lossy<ItemDocument.Media>]?
            var published: Published?
            struct Published: Decodable {
                var kind: String, version: Int, contentHtml: String, publishedAt: String
                var note: String?
                var pinned: Bool?
                var transclusions: [Lossy<ItemDocument.Transclusion>]?
                var stubOf: ItemDocument.StubOf?
                var stubCite: ItemDocument.Cited?
            }
        }
        let answer: Answer = try await send(Requests.request("GET", api.appending(path: "items").appending(path: id), token: token))
        guard let published = answer.published else { return nil }
        var stub = published.stubOf
        if stub?.cited == nil { stub?.cited = published.stubCite }
        return ItemDocument(id: id, kind: published.kind, version: published.version, created: answer.created, updated: published.publishedAt,
                            origin: origin.absoluteString, contentHTML: published.contentHtml, media: (answer.media ?? []).compactMap(\.value),
                            changelog: [.init(version: published.version, at: published.publishedAt, note: published.note, pinned: published.pinned)],
                            stubOf: stub, transclusions: (published.transclusions ?? []).compactMap(\.value))
    }

    /// What Studio would follow at `address`, without following it.
    func previewSubscription(_ address: String) async throws -> SubscriptionPreview {
        do {
            return try await send(Requests.createSubscription(api: api, token: token, url: address, confirm: false, backfill: true))
        } catch let error as StudioError { throw Self.followFailure(error) }
    }

    /// Follows `address`. `backfill: false` keeps a whole blogroll from making Studio fetch every blyg's history at once.
    @discardableResult
    func createSubscription(_ address: String, backfill: Bool = true) async throws -> StudioSubscription {
        do {
            return try await send(Requests.createSubscription(api: api, token: token, url: address, confirm: true, backfill: backfill))
        } catch let error as StudioError { throw Self.followFailure(error) }
    }

    func deleteSubscription(id: String) async throws {
        struct Done: Decodable {}
        do {
            let _: Done = try await send(Requests.deleteSubscription(api: api, token: token, id: id))
        } catch let error as StudioError { throw Self.followFailure(error) }
    }

    /// Asks Studio to look for new posts now, instead of at its next quarter-hour.
    func pollAllSubscriptions() async throws {
        struct Done: Decodable {}
        let _: Done = try await send(Requests.pollAllSubscriptions(api: api, token: token))
    }

    static func followFailure(_ error: StudioError) -> FollowFailure {
        switch error.status {
        case 403: .needsManage
        case 409: .alreadyFollowed
        case 422: .unreachable
        default: .other(error.message)
        }
    }
}

nonisolated extension Requests {
    static func listReading(api: URL, token: String, lens: ReadingLens, cursor: String?, limit: Int, etag: String?) -> URLRequest {
        var url = api.appending(path: "reading")
        url.append(queryItems: lens.query + [URLQueryItem(name: "limit", value: String(min(max(limit, 1), 50)))]
                   + (cursor.map { [URLQueryItem(name: "cursor", value: $0)] } ?? []))
        var req = request("GET", url, token: token)
        if let etag {
            req.setValue(etag, forHTTPHeaderField: "If-None-Match")
            req.cachePolicy = .reloadIgnoringLocalCacheData // else URLSession's own cache may answer in place of the 304
        }
        return req
    }

    static func importedItem(api: URL, subscription: String, id: String) -> URL {
        api.appending(path: "imports").appending(path: subscription).appending(path: id)
    }

    static func listHoppers(api: URL, token: String, cursor: String?) -> URLRequest {
        var url = api.appending(path: "hoppers")
        if let cursor { url.append(queryItems: [URLQueryItem(name: "cursor", value: cursor)]) }
        return request("GET", url, token: token)
    }

    static func createSubscription(api: URL, token: String, url: String, confirm: Bool, backfill: Bool) -> URLRequest {
        var body: [String: Any] = ["url": url]
        if confirm { body["confirm"] = true }
        if !backfill { body["backfill"] = false }
        return json("POST", api.appending(path: "subscriptions"), token: token, body)
    }

    static func deleteSubscription(api: URL, token: String, id: String) -> URLRequest {
        request("DELETE", api.appending(path: "subscriptions").appending(path: id), token: token)
    }

    static func pollAllSubscriptions(api: URL, token: String) -> URLRequest {
        json("POST", api.appending(path: "subscriptions").appending(path: "poll"), token: token, [:])
    }
}
