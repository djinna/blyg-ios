import Foundation
import SwiftUI
import Testing
@testable import Blyg

/// Studio's answers as Studio 0.80.0 gave them (2026-12-20, its own code run on a Mac, with a throwaway owner, made-up
/// feeds and a made-up blyg, Field Book). The capabilities lists are cut to the operations the app reads, and members
/// nothing reads are left out of the longer answers; every other value is as recorded.
enum StudioAnswers {
    static let api = "https://sample.example/api"
    static let manageOperations = #""createSubscription","deleteSubscription","pollAllSubscriptions","listReading","listHoppers","listSubscriptions","getImportedItem","createItem","publishItem""#
    static let postingOperations = #""listReading","listHoppers","listSubscriptions","getImportedItem","createItem","publishItem""#
    static func capabilities(manage: Bool) -> String {
        let scopes = manage ? #""owner:read","owner:draft","owner:publish","owner:manage""# : #""owner:read","owner:draft","owner:publish""#
        return #"{"contractVersion":"7.7.0","endpoints":{"publicBase":"https://sample.example","studio":"https://sample.example/studio","api":"\#(api)","media":"https://sample.example/media"},"scopes":[\#(scopes)],"operations":[\#(manage ? manageOperations : postingOperations)]}"#
    }

    static let previewFollow = #"{"needsConfirm":true,"kind":"rss","feedUrl":"https://smallradio.example/feed.xml","title":"smallradio.example"}"#
    static let followed = #"{"id":"2vy3v3hntwbvbqpfk5g0hsrt0g","kind":"rss","origin":"https://smallradio.example/feed.xml","feedUrl":"https://smallradio.example/feed.xml","title":"smallradio.example","status":"active","lastPollAt":null,"failCount":0,"lastIndexSyncAt":null,"inBlogroll":false,"flags":[],"created":"2026-12-20T17:57:10Z","titleFollowsSource":true,"background":false,"hopperFeedUrl":null}"#
    static let forbidden = #"{"code":"forbidden","message":"insufficient scope"}"#
    static let conflict = #"{"code":"conflict","message":"already subscribed to smallradio.example"}"#
    static let unreachable = #"{"code":"unprocessable","message":"could not resolve this URL to a blyg or a feed","details":{"tried":["https://nowhere.example/feed.xml/blyg.json"]}}"#
    static let polled = #"{"polling":2}"#
    static let deleted = #"{"ok":true}"#
    static let hoppers = #"{"items":[{"id":"h1h1h1h1h1h1h1h1h1h1h1h1h1","name":"Picks","slug":"picks","public":false,"created":"2026-12-01T10:00:00Z","slugFrozen":false,"description":""}],"page":{"limit":100,"nextCursor":null}}"#
    static let subscriptions = #"{"items":[{"id":"2rnatd0jeqrmqvwdqghb98b02m","kind":"rss","origin":"https://oaknotes.example/feed.xml","feedUrl":"https://oaknotes.example/feed.xml","title":"Oak Notes","status":"active","hopperFeedUrl":null},{"id":"2vy3v3hntwbvbqpfk5g0hsrt0g","kind":"rss","origin":"https://smallradio.example/feed.xml","feedUrl":"https://smallradio.example/feed.xml","title":"Small Radio","status":"active","hopperFeedUrl":null}],"page":{"limit":100,"nextCursor":null}}"#

    static func imported(_ sub: String, _ title: String, _ remote: String, _ at: String, _ page: String, _ words: String, withdrawn: Bool = false) -> String {
        #"{"source":"imported","kind":"fragment","withdrawn":\#(withdrawn),"l0":true,"contentHtml":"<p><a href=\"\#(page)\">\#(words)</a></p>\n<p>\#(words) body</p>\n","displayAt":"\#(at)","imported":{"subscriptionId":"\#(sub)","subscriptionTitle":"\#(title)","remoteId":"\#(remote)","sourceUrl":"\#(page)","kind":"fragment","withdrawn":\#(withdrawn),"l0":true,"updated":"\#(at)","observedAt":"2026-12-20T17:57:10Z","contentHtml":"","pinnedVersionRetained":null,"version":1,"readVersion":null},"key":"imported:[\"\#(sub)\",\"\#(remote)\"]","background":{"reasons":[],"placement":null,"blyg":false}}"#
    }
    static let oak = imported("2rnatd0jeqrmqvwdqghb98b02m", "Oak Notes", "l0-1148833c002cc6088a5faffbdbce156e", "2026-12-16T10:00:00Z", "https://oaknotes.example/1", "Oak one")
    static let radio2 = imported("2vy3v3hntwbvbqpfk5g0hsrt0g", "Small Radio", "l0-c465335f1fe08aba3b051bb0d0b38003", "2026-12-15T10:00:00Z", "https://smallradio.example/2", "Radio two")
    static let radio1 = imported("2vy3v3hntwbvbqpfk5g0hsrt0g", "Small Radio", "l0-19799dd2663f534848c4341349a130f4", "2026-12-14T10:00:00Z", "https://smallradio.example/1", "Radio one")

    // Field Book's posts, and the owner's own.
    static let fieldBook = "4s763kqyqxd6mtk489sdgt2rrc"
    static let fieldBookOrigin = URL(string: "https://fieldbook.example/blyg/")!
    static let heronsId = "0000000000000000000000000h"
    static let kingfisherId = "0000000000000000000000001h"
    static let previewFieldBook = #"{"needsConfirm":true,"kind":"blyg","origin":"https://fieldbook.example/blyg/","title":"Field Book"}"#
    static let fieldBookFollowed = #"{"id":"4s763kqyqxd6mtk489sdgt2rrc","kind":"blyg","origin":"https://fieldbook.example/blyg/","feedUrl":"https://fieldbook.example/blyg/feed.xml","title":"Field Book","status":"active","lastPollAt":null,"failCount":0,"hopperFeedUrl":null}"#
    static let herons = #"{"source":"imported","kind":"fragment","withdrawn":false,"l0":false,"contentHtml":"<p>Herons by the lock, two of them.</p>\n","displayAt":"2026-12-16T09:00:00Z","imported":{"subscriptionId":"4s763kqyqxd6mtk489sdgt2rrc","subscriptionTitle":"Field Book","remoteId":"0000000000000000000000000h","sourceUrl":"https://fieldbook.example/blyg/f/0000000000000000000000000h/","kind":"fragment","withdrawn":false,"l0":false,"updated":"2026-12-16T09:00:00Z","observedAt":"2026-12-20T19:19:32Z","pinnedVersionRetained":null,"version":2,"readVersion":null},"key":"imported:[\"4s763kqyqxd6mtk489sdgt2rrc\",\"0000000000000000000000000h\"]"}"#
    static let kingfisher = #"{"source":"imported","kind":"thread","withdrawn":false,"l0":false,"contentHtml":"<p>And a kingfisher.</p>\n","displayAt":"2026-12-16T09:00:00Z","imported":{"subscriptionId":"4s763kqyqxd6mtk489sdgt2rrc","subscriptionTitle":"Field Book","remoteId":"0000000000000000000000001h","sourceUrl":"https://fieldbook.example/blyg/t/0000000000000000000000001h/","kind":"thread","withdrawn":false,"l0":false,"updated":"2026-12-16T09:00:00Z","observedAt":"2026-12-20T19:19:32Z","pinnedVersionRetained":null,"version":1,"readVersion":null},"key":"imported:[\"4s763kqyqxd6mtk489sdgt2rrc\",\"0000000000000000000000001h\"]","inResponseTo":{"origin":"https://fieldbook.example/blyg/","id":"0000000000000000000000000h","version":1,"url":null,"quoted":false,"label":"a fragment","excerpt":"Herons by the lock, two of them.","excerptHtml":"<p>Herons by the lock, two of them.</p>","sub":"4s763kqyqxd6mtk489sdgt2rrc"}}"#
    static let ownId = "35rjch4byy4m4nnb9jsfee77gc"
    static let own = #"{"source":"own","kind":"fragment","withdrawn":false,"l0":false,"contentHtml":"<p>My own <strong>post</strong>.</p>\n","displayAt":"2026-12-20T19:19:32Z","own":{"id":"35rjch4byy4m4nnb9jsfee77gc","kind":"fragment","withdrawn":false,"updated":"2026-12-20T19:19:32Z"},"key":"own:35rjch4byy4m4nnb9jsfee77gc"}"#
    static let ownDraft = #"{"source":"own","kind":"fragment","withdrawn":false,"l0":false,"contentHtml":"<p>Still a draft.</p>\n","displayAt":"2026-12-20T19:19:32Z","own":{"id":"16fbvzsxbc5hc4mzj5pynf54qb","kind":"fragment","withdrawn":false,"updated":"2026-12-20T19:19:32Z","draft":true},"key":"own:16fbvzsxbc5hc4mzj5pynf54qb"}"#
    static let heronsWhole = #"{"subscriptionId":"4s763kqyqxd6mtk489sdgt2rrc","remoteId":"0000000000000000000000000h","kind":"fragment","state":"current","version":2,"created":"2026-12-15T08:00:00Z","updated":"2026-12-16T09:00:00Z","observedAt":"2026-12-20T19:19:32Z","contentMd":"Herons by the lock, two of them.","contentHtml":"<p>Herons by the lock, two of them.</p>\n","l0":false,"pinnedVersionRetained":null,"page":"f/0000000000000000000000000h/","author":{"name":"Fay Field","url":"https://fieldbook.example/blyg/","sig":{"alg":"none"}},"media":[],"transclusions":null,"stubOf":null,"forkedFrom":null,"generated":null,"syndication":null}"#
    static let heronsHistory = #"{"current":2,"withdrawn":false,"changelog":[{"version":1,"at":"2026-12-15T08:00:00Z","note":null,"pinned":false,"generated":false},{"version":2,"at":"2026-12-16T09:00:00Z","note":"counted again","pinned":false,"generated":false}]}"#
    static let ownWhole = #"{"id":"35rjch4byy4m4nnb9jsfee77gc","revision":2,"kind":"fragment","status":"public","created":"2026-12-20T19:19:32Z","updated":"2026-12-20T19:19:32Z","version":1,"contentMd":"My own **post**.","dirty":false,"stubOf":null,"media":[],"publishedMedia":[],"published":{"kind":"fragment","itemId":"35rjch4byy4m4nnb9jsfee77gc","version":1,"contentMd":"My own **post**.","contentHtml":"<p>My own <strong>post</strong>.</p>\n","publishedAt":"2026-12-20T19:19:32Z","note":null,"transclusions":[],"pinned":false,"pinnedAt":null,"stubOf":null,"stubCite":null,"noteGenerated":false}}"#

    static let elsewhereFollowed = #"{"id":"s1","kind":"blyg","origin":"https://elsewhere.example/blyg/","title":"Elsewhere Journal","hopperFeedUrl":null}"#
    static let feedsFollowed = #"{"id":"s4","kind":"rss","origin":"https://feeds.example/feed.xml","feedUrl":"https://feeds.example/feed.xml","title":"Feeds","hopperFeedUrl":null}"#

    static func list(_ subscriptions: [String]) -> String {
        #"{"items":[\#(subscriptions.joined(separator: ","))],"page":{"limit":100,"nextCursor":null}}"#
    }

    /// The 1-based pages of a feed of `count` Oak Notes entries, 50 to a page as Studio sends them, newest first.
    static func pages(of count: Int, path: String) -> [String: (Int, String)] {
        let days = ISO8601DateFormatter()
        let entries = (0..<count).map { n in
            imported("2rnatd0jeqrmqvwdqghb98b02m", "Oak Notes", "l0-\(n)", days.string(from: Date(timeIntervalSince1970: 1_797_000_000 - Double(n) * 3600)),
                     "https://oaknotes.example/\(n)", "Oak \(n)")
        }
        var answers: [String: (Int, String)] = [:]
        for start in stride(from: 0, to: count, by: 50) {
            let key = "GET \(api)/\(path)" + (start == 0 ? "" : "&cursor=c\(start)")
            answers[key] = (200, page(Array(entries[start..<min(start + 50, count)]), next: start + 50 < count ? "c\(start + 50)" : nil))
        }
        return answers
    }

    static func page(_ items: [String], next: String? = nil) -> String {
        #"{"items":[\#(items.joined(separator: ","))],"page":{"limit":50,"nextCursor":\#(next.map { "\"\($0)\"" } ?? "null")},"readState":true,"readStateClear":true}"#
    }
}

/// A Studio token as a JWT whose claims end at `ends`: what Studio mints, with a signature that nothing here checks.
func studioToken(ends: Date?) -> String {
    func part(_ json: String) -> String {
        Data(json.utf8).base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
    let claims = ends.map { #"{"sub":"owner","exp":\#(Int($0.timeIntervalSince1970))}"# } ?? #"{"sub":"owner"}"#
    return "\(part(#"{"alg":"ES256"}"#)).\(part(claims)).c2ln"
}

@MainActor @Suite("A connected Studio's feeds")
struct StudioFeedsTests {
    static let api = StudioAnswers.api
    static let readingKey = "GET \(api)/reading?limit=50"
    static let subscriptionsKey = "GET \(api)/subscriptions"
    static let followKey = "POST \(api)/subscriptions"
    static let capabilitiesKey = "GET \(api)/capabilities"
    static let radio = "2vy3v3hntwbvbqpfk5g0hsrt0g"

    /// What the Studio at sample.example answers, before a test's own changes.
    static func answers(manage: Bool, _ extra: [String: (Int, String)] = [:]) -> [String: (Int, String)] {
        [
            capabilitiesKey: (200, StudioAnswers.capabilities(manage: manage)),
            readingKey: (200, StudioAnswers.page([StudioAnswers.oak, StudioAnswers.radio2, StudioAnswers.radio1])),
            "GET \(api)/hoppers": (200, StudioAnswers.hoppers),
            subscriptionsKey: (200, StudioAnswers.subscriptions),
        ].merging(extra) { _, new in new }
    }

    /// Reads Studio's feed once per refresh, and follows a list without the app's pause between two follows.
    func model(_ transport: FakeTransport, fetcher: any Fetching = FakeFetcher.sample(), store: (any LibraryPersisting)? = nil,
               tokens: any TokenStore = MemoryTokenStore(), follows: any FollowStore = MemoryFollowStore(),
               cache: ReadingCache = ReadingCache(), pace: Duration = .zero) -> LibraryModel {
        let model = LibraryModel(store: store, fetcher: fetcher, tokens: tokens, follows: follows, transport: transport,
                                 buildTimeline: { $0.timeline(now: feedNow, reusing: $1) }, readingCache: cache, studioFollowPace: pace)
        model.reader.looksAgainAfter = []
        return model
    }

    /// The sample blyg, connected, with its Studio's feed read.
    func studio(manage: Bool, token: String = "secret", answers extra: [String: (Int, String)] = [:],
                fetcher: any Fetching = FakeFetcher.sample(), cache: ReadingCache = ReadingCache()) async throws -> (LibraryModel, FakeTransport) {
        let transport = FakeTransport(Self.answers(manage: manage, extra))
        let model = model(transport, fetcher: fetcher, cache: cache)
        try await model.add("sample.example")
        try await connect(model, token: token)
        return (model, transport)
    }

    func connect(_ model: LibraryModel, token: String = "secret") async throws {
        try await model.connect(Fixtures.origin, token: token)
        await model.sourceChange?.value
    }

    static let other = "https://elsewhere.example/blyg/api"

    /// The sample blyg's Studio, being read, and a second one connected beside it, which follows Field Book.
    func twoStudios(fetcher: any Fetching = FakeFetcher.sample()) async throws -> (LibraryModel, FakeTransport, MemoryFollowStore) {
        let follows = MemoryFollowStore()
        let transport = FakeTransport(Self.answers(manage: true, [
            "GET \(Self.other)/capabilities": (200, StudioAnswers.capabilities(manage: true).replacingOccurrences(of: Self.api, with: Self.other)),
            "GET \(Self.other)/reading?limit=50": (200, StudioAnswers.page([StudioAnswers.herons])),
            "GET \(Self.other)/subscriptions": (200, StudioAnswers.list([StudioAnswers.fieldBookFollowed])),
        ]))
        let model = model(transport, fetcher: fetcher, follows: follows)
        try await model.add("sample.example")
        try await connect(model)
        _ = try await model.addToConnect("elsewhere.example/blyg/")
        try await model.connect(Fixtures.elsewhereOrigin, token: "other")
        await model.sourceChange?.value
        return (model, transport, follows)
    }

    func titles(_ model: LibraryModel) -> [String] { model.reader.feed?.rows.map(\.blygTitle) ?? [] }

    // MARK: What a token can do

    @Test func aTokenWithManageCanReadFollowAndPollAndOneWithoutCannotFollow() async throws {
        let (withManage, _) = try await studio(manage: true)
        let access = try #require(withManage.blyg(Fixtures.origin)?.studioAccess)
        #expect(access.canRead && access.canManage && access.canPoll && access.canDraft && access.canPublish)
        let (without, _) = try await studio(manage: false)
        let reading = try #require(without.blyg(Fixtures.origin)?.studioAccess)
        #expect(reading.canRead && !reading.canManage && !reading.canPoll)
    }

    @Test func aTokenThatCanOnlyPostLeavesTheDeviceReadingOnItsOwn() async throws {
        let transport = FakeTransport([Self.capabilitiesKey: (200, SandboxResponses.capabilities.replacingOccurrences(of: "blyg-sandbox.exe.xyz", with: "sample.example"))])
        let model = model(transport)
        try await model.add("sample.example")
        try await connect(model)
        #expect(!model.readsFromStudio)
        #expect(transport.keys == [Self.capabilitiesKey])
    }

    // MARK: Reading

    @Test func theFeedIsStudiosReadingFeedInItsOwnOrder() async throws {
        let (model, transport) = try await studio(manage: true)
        #expect(model.readsFromStudio)
        let read = transport.sent.first { $0.url?.path().hasSuffix("/reading") == true }
        #expect(read?.url?.absoluteString == "https://sample.example/api/reading?limit=50") // no `order`: Studio's own
        #expect(titles(model) == ["Oak Notes", "Small Radio", "Small Radio"])
        #expect(model.reader.hoppers.map(\.name) == ["Picks"])
    }

    @Test func eachFeedAsksStudioForItsOwnView() async throws {
        let lenses: [(ReadingLens, String)] = [(.mentions, "mentions=true"), (.saved, "shelf=true"), (.background, "background=true"),
                                               (.raw, "raw=true"), (.hopper(id: "h1"), "hopper=h1"), (.subscription(id: "s1"), "sub=s1")]
        let (model, transport) = try await studio(manage: true, answers: Dictionary(uniqueKeysWithValues: lenses.map {
            ("GET \(Self.api)/reading?\($0.1)&limit=50", (200, StudioAnswers.page([StudioAnswers.oak])))
        }))
        for (lens, query) in lenses {
            await model.reader.show(lens)
            #expect(transport.keys.contains("GET https://sample.example/api/reading?\(query)&limit=50"))
            #expect(titles(model) == ["Oak Notes"], "\(lens)")
        }
    }

    @Test func aRowTakesItsDateItsRssMarkAndItsPageFromStudiosEntry() async throws {
        let (model, _) = try await studio(manage: true)
        let first = try #require(model.reader.feed?.rows.first)
        #expect(first.sortDate == ISO8601DateFormatter().date(from: "2026-12-16T10:00:00Z"))
        #expect(first.isFeed) // l0: the rss mark, opening Safari
        #expect(first.feedLink == URL(string: "https://oaknotes.example/1"))
        #expect(first.excerpt.hasPrefix("Oak one"))
    }

    @Test func aWithdrawnEntryIsNotShown() async throws {
        let gone = StudioAnswers.imported("2rnatd0jeqrmqvwdqghb98b02m", "Oak Notes", "l0-gone", "2026-12-17T10:00:00Z", "https://oaknotes.example/gone", "Gone", withdrawn: true)
        let (model, _) = try await studio(manage: true, answers: [Self.readingKey: (200, StudioAnswers.page([gone, StudioAnswers.oak]))])
        #expect(titles(model) == ["Oak Notes"])
        #expect(model.reader.feed?.rows.first?.excerpt.hasPrefix("Oak one") == true)
    }

    /// Studio labels the answered post "a fragment"; the app names the blyg it's from, as its own feed does.
    @Test func aReplyNamesTheBlygItAnswersAndAVersionedRowItsVersion() async throws {
        let (model, _) = try await studio(manage: true, answers: [
            Self.readingKey: (200, StudioAnswers.page([StudioAnswers.kingfisher, StudioAnswers.herons])),
            Self.subscriptionsKey: (200, StudioAnswers.list([StudioAnswers.fieldBookFollowed])),
        ])
        let rows = try #require(model.reader.feed?.rows)
        #expect(rows.map { $0.document.stubOf?.label } == ["Field Book", nil])
        #expect(rows.map(\.document.version) == [1, 2])
        #expect(rows.map(\.origin) == [StudioAnswers.fieldBookOrigin, StudioAnswers.fieldBookOrigin])
    }

    @Test func aThreadListsItsPartsOnItsOwnRow() async throws {
        let parts = #","parts":[{"sub":null,"id":"01p1","label":"Part one"},{"sub":null,"id":"01p2","label":"Part two"}]}"#
        let thread = String(StudioAnswers.kingfisher.dropLast()) + parts
        let (model, _) = try await studio(manage: true, answers: [Self.readingKey: (200, StudioAnswers.page([thread]))])
        #expect(model.reader.feed?.rows.map(\.partLabels) == [["Part one", "Part two"]])
    }

    @Test func theFirst200PostsAreReadAndSavedAndScrollingReadsTheRest() async throws {
        let cache = ReadingCache()
        let (model, _) = try await studio(manage: true, answers: StudioAnswers.pages(of: 230, path: "reading?limit=50"), cache: cache)
        let feed = try #require(model.reader.feed)
        #expect(feed.rows.count == 200)
        #expect(feed.hasMore)
        await feed.loadMore()
        #expect(feed.rows.count == 230)
        #expect(feed.rows.last?.excerpt.hasPrefix("Oak 229") == true)
        #expect(!feed.hasMore)
        #expect(await cache.kept(for: Fixtures.origin).lenses["feed"]?.entries.count == 200)
    }

    /// Reading again stops at the posts saved for offline reading, however far scrolling had got.
    @Test func aRefreshAfterScrollingFarReadsOnlyTheSavedPartAgainAndKeepsTheRest() async throws {
        let (model, transport) = try await studio(manage: true, answers: StudioAnswers.pages(of: 330, path: "reading?limit=50"))
        let feed = try #require(model.reader.feed)
        while feed.hasMore { await feed.loadMore() }
        #expect(feed.rows.count == 330)
        let before = transport.keys.count
        await feed.read()
        #expect(transport.keys.dropFirst(before).filter { $0.contains("/reading") }.count == 4)
        #expect(feed.rows.count == 330 && feed.hasMore)
        // Post 220 has left the feed: it goes when its page is read again, and the ones further down stay.
        transport.set(Self.readingKey + "&cursor=c200", (200, StudioAnswers.page(
            (200..<250).filter { $0 != 220 }.map { StudioAnswers.imported("2rnatd0jeqrmqvwdqghb98b02m", "Oak Notes", "l0-\($0)", "2026-12-11T10:00:00Z", "https://oaknotes.example/\($0)", "Oak \($0)") }, next: "c250")))
        await feed.loadMore()
        #expect(feed.rows.count == 329)
        #expect(!feed.rows.contains { $0.excerpt.hasPrefix("Oak 220") } && feed.rows.last?.excerpt.hasPrefix("Oak 329") == true)
    }

    @Test func theFirstPostsShowWithoutWaitingForTheFollowListOrTheHoppers() async throws {
        let transport = FakeTransport(Self.answers(manage: true))
        let lists = [transport.delay(Self.subscriptionsKey), transport.delay("GET \(Self.api)/hoppers")]
        let model = model(transport)
        try await model.add("sample.example")
        try await model.connect(Fixtures.origin, token: "secret")
        await until { model.reader.feed?.rows.count == 3 }
        #expect(model.reader.subscriptions.isEmpty && model.reader.hoppers.isEmpty)
        lists.forEach { $0.release() }
        await model.sourceChange?.value
        #expect(model.reader.subscriptions.count == 2 && model.reader.hoppers.count == 1)
    }

    @Test func everyHopperIsListedHoweverManyPagesStudioSendsThemIn() async throws {
        func hoppers(_ names: [String], next: String?) -> String {
            #"{"items":[\#(names.map { #"{"id":"h-\#($0)","name":"\#($0)"}"# }.joined(separator: ","))],"page":{"limit":100,"nextCursor":\#(next.map { "\"\($0)\"" } ?? "null")}}"#
        }
        let (model, _) = try await studio(manage: true, answers: [
            "GET \(Self.api)/hoppers": (200, hoppers(["Picks", "Birds"], next: "p2")),
            "GET \(Self.api)/hoppers?cursor=p2": (200, hoppers(["Recipes"], next: nil)),
        ])
        #expect(model.reader.hoppers.map(\.name) == ["Picks", "Birds", "Recipes"])
    }

    /// A post links to one that came in another of the Studio's feeds: it opens here, whichever feed is showing.
    @Test func aLinkToAPostFromAnotherFeedOpensInTheAppUntilItsBlygIsLetGo() async throws {
        let cache = ReadingCache(), tokens = MemoryTokenStore(), store = CountingStore()
        defer { store.removeFiles() }
        let transport = FakeTransport(Self.answers(manage: true, [
            "GET \(Self.api)/reading?shelf=true&limit=50": (200, StudioAnswers.page([StudioAnswers.herons])),
            Self.subscriptionsKey: (200, StudioAnswers.list([StudioAnswers.fieldBookFollowed])),
            "DELETE \(Self.api)/subscriptions/\(StudioAnswers.fieldBook)": (200, StudioAnswers.deleted),
        ]))
        let first = model(transport, store: store, tokens: tokens, cache: cache)
        try await first.add("sample.example")
        try await connect(first)
        let link = StudioAnswers.fieldBookOrigin.appending(path: "f/\(StudioAnswers.heronsId)/")
        #expect(first.entry(forPage: link) == nil)
        await first.reader.show(.saved)
        #expect(first.entry(forPage: link)?.blygTitle == "Field Book")
        await first.reader.show(.feed)
        #expect(first.reader.feed?.rows.contains { $0.document.id == StudioAnswers.heronsId } == false)
        #expect(first.entry(forPage: link)?.blygTitle == "Field Book")
        await first.saveFinished()

        // Opened again, it's in the copy saved of the other feed.
        let again = model(transport, store: store, tokens: tokens, cache: cache)
        await again.refreshAtLaunch()
        await again.sourceChange?.value
        #expect(again.entry(forPage: link)?.document.id == StudioAnswers.heronsId)
        try await again.studioUnfollow(StudioAnswers.fieldBook)
        #expect(again.entry(forPage: link) == nil)
    }

    /// The posts don't wait for the follow list, so a post can be showing before the list says which blyg it's from.
    @Test func aLinkToAPostOpensInTheAppBeforeTheFollowListHasAnswered() async throws {
        let transport = FakeTransport(Self.answers(manage: true, [
            Self.readingKey: (200, StudioAnswers.page([StudioAnswers.herons])),
            Self.subscriptionsKey: (200, StudioAnswers.list([StudioAnswers.fieldBookFollowed])),
        ]))
        let model = model(transport)
        try await model.add("sample.example")
        let list = transport.delay(Self.subscriptionsKey)
        try await model.connect(Fixtures.origin, token: "secret")
        await until { !titles(model).isEmpty }
        #expect(model.reader.subscriptions.isEmpty)
        let link = StudioAnswers.fieldBookOrigin.appending(path: "f/\(StudioAnswers.heronsId)/")
        #expect(model.entry(forPage: link)?.document.id == StudioAnswers.heronsId)
        list.release()
        await model.sourceChange?.value
        #expect(model.entry(forPage: link)?.document.id == StudioAnswers.heronsId)
    }

    @Test func aPageThatCantBeReadLeavesTheRowsAndCanBeAskedForAgain() async throws {
        let pages = StudioAnswers.pages(of: 230, path: "reading?limit=50")
        let (model, transport) = try await studio(manage: true, answers: pages)
        let feed = try #require(model.reader.feed)
        let last = Self.readingKey + "&cursor=c200"
        transport.set(last, (503, #"{"code":"unavailable","message":"Try again later"}"#))
        await feed.loadMore()
        #expect(feed.rows.count == 200 && feed.hasMore && !feed.loading)
        #expect(feed.moreFailure == "Try again later")
        transport.set(last, try #require(pages[last]))
        await feed.loadMore()
        #expect(feed.rows.count == 230 && feed.moreFailure == nil)
    }

    @Test func anExpiredCursorStartsTheFeedAgainFromItsFirstPage() async throws {
        let (model, transport) = try await studio(manage: true, answers: StudioAnswers.pages(of: 230, path: "reading?limit=50"))
        let feed = try #require(model.reader.feed)
        // Studio has dropped the sequence this page belongs to; its first page now holds two posts, and is the last.
        transport.set(Self.readingKey + "&cursor=c200", (409, #"{"code":"cursor-expired","message":"cursor expired"}"#))
        transport.set(Self.readingKey, (200, StudioAnswers.page([StudioAnswers.oak, StudioAnswers.radio2])))
        await feed.loadMore()
        #expect(titles(model) == ["Oak Notes", "Small Radio"])
        #expect(!feed.hasMore && !feed.loading && feed.failure == nil && feed.moreFailure == nil)
    }

    static let expired = (409, #"{"code":"cursor-expired","message":"Collection changed; restart from its first page"}"#)

    /// Intent: "While Studio looks for new posts, the feed shows what it has, the new posts included, and no error: nothing
    /// is wrong, and the rest comes as scrolling reaches it." Each blyg Studio finishes looking in expires every cursor.
    @Test(arguments: [false, true])
    func cursorsExpiringAgainWhileTheFeedIsReadLeaveItsPostsAndNoError(atTheFirstPageToo: Bool) async throws {
        let pages = StudioAnswers.pages(of: 230, path: "reading?limit=50")
        let (model, transport) = try await studio(manage: true, answers: pages)
        let feed = try #require(model.reader.feed)
        await feed.loadMore()
        #expect(feed.rows.count == 230)

        let new = StudioAnswers.imported(Self.radio, "Small Radio", "l0-new", "2026-12-28T10:00:00Z", "https://smallradio.example/3", "Radio three")
        let first = try #require(pages[Self.readingKey])
        let fresh = (200, first.1.replacingOccurrences(of: #"{"items":["#, with: #"{"items":[\#(new),"#))
        transport.set(Self.readingKey, atTheFirstPageToo ? Self.expired : fresh)
        transport.queue(Self.readingKey, [first, fresh].suffix(atTheFirstPageToo ? 1 : 2))
        transport.set(Self.readingKey + "&cursor=c50", Self.expired)
        await feed.read()
        #expect(feed.failure == nil && feed.moreFailure == nil && !feed.loading)
        #expect(feed.rows.count == 231 && Set(feed.rows.map(\.id)).count == 231)
        #expect(feed.rows.first?.excerpt.hasPrefix("Radio three") == true)
        #expect(feed.hasMore)

        // Studio is done: reaching the end reads the feed through, and it's as Studio has it.
        transport.set(Self.readingKey, fresh)
        for (key, page) in pages where key != Self.readingKey { transport.set(key, page) }
        while feed.hasMore, feed.failure == nil, feed.moreFailure == nil { await feed.loadMore() }
        #expect(feed.rows.map(\.document.id) == ["l0-new"] + (0..<230).map { "l0-\($0)" })
        #expect(feed.failure == nil && feed.moreFailure == nil)
    }

    /// Intent: "When Studio changes so fast that not even the first page comes, and there's nothing to scroll on to, the feed
    /// says its posts are old rather than that they're everything." True of a feed read to its end and of one just opened
    /// from what was saved.
    @Test(arguments: [false, true])
    func aFirstPageThatNeverComesIsSaidWhereScrollingCantReadOn(openedFromSaved: Bool) async throws {
        let pages = StudioAnswers.pages(of: 60, path: "reading?limit=50")
        let (model, transport) = try await studio(manage: true, answers: pages)
        var feed = try #require(model.reader.feed)
        #expect(feed.rows.count == 60 && !feed.hasMore)
        transport.set(Self.readingKey, Self.expired)
        if openedFromSaved {
            await model.reader.show(.feed)
            feed = try #require(model.reader.feed)
        } else {
            await feed.read()
        }
        #expect(feed.rows.count == 60 && !feed.hasMore && !feed.loading)
        #expect(feed.failure != nil)

        let new = StudioAnswers.imported(Self.radio, "Small Radio", "l0-new", "2026-12-28T10:00:00Z", "https://smallradio.example/3", "Radio three")
        let first = try #require(pages[Self.readingKey])
        transport.set(Self.readingKey, (200, first.1.replacingOccurrences(of: #"{"items":["#, with: #"{"items":[\#(new),"#)))
        await feed.read()
        #expect(feed.rows.count == 61 && feed.failure == nil)
    }

    /// Only the expired cursor is quiet. Anything else that stops the feed's reading is said, as it always was.
    @Test(arguments: [
        (401, #"{"code":"unauthorized","message":"no"}"#, "Your Studio didn't accept this token. It may have ended: connect again with a new one."),
        (409, #"{"code":"conflict","message":"Something else is in the way"}"#, "Something else is in the way"),
        (429, #"{"code":"rate-limit","message":"API work budget exceeded"}"#, "API work budget exceeded"),
        (500, #"{"code":"internal","message":"Studio broke"}"#, "Studio broke"),
        (-1, "", "Couldn't reach your Studio."),
    ], [false, true])
    func anyOtherFailureWhileTheFeedIsReadIsStillShown(answer: (Int, String, String), afterStartingAgain: Bool) async throws {
        let (model, transport) = try await studio(manage: true, answers: StudioAnswers.pages(of: 230, path: "reading?limit=50"))
        let feed = try #require(model.reader.feed)
        transport.queue(Self.readingKey + "&cursor=c50", afterStartingAgain ? [Self.expired] : [])
        transport.set(Self.readingKey + "&cursor=c50", (answer.0, answer.1))
        await feed.read()
        #expect(feed.failure?.hasPrefix(answer.2) == true)
        #expect(feed.rows.count == 200 && !feed.loading)
    }

    @Test func theRowsShowingStayWhileTheFeedIsReadAgain() async throws {
        let (model, transport) = try await studio(manage: true, answers: StudioAnswers.pages(of: 120, path: "reading?limit=50"))
        let feed = try #require(model.reader.feed)
        let second = transport.delay(Self.readingKey + "&cursor=c50")
        let reading = Task { await feed.read() }
        await until { second.wasReached } // the first page is in, and the second on its way
        #expect(feed.rows.count == 120)
        second.release()
        await reading.value
        #expect(feed.rows.count == 120)
    }

    @Test func aReadAgainSendsTheLastETagAndANotModifiedAnswerKeepsTheRows() async throws {
        let transport = FakeTransport(Self.answers(manage: true))
        transport.tag(Self.readingKey, #"W/"v1""#)
        let model = model(transport)
        try await model.add("sample.example")
        try await connect(model)
        transport.set(Self.readingKey, (304, ""))
        await model.reader.feed?.read()
        let last = transport.sent.last { $0.url?.path().hasSuffix("/reading") == true }
        #expect(last?.value(forHTTPHeaderField: "If-None-Match") == #"W/"v1""#)
        #expect(titles(model).count == 3 && model.reader.feed?.failure == nil)
    }

    @Test func pullToRefreshAsksStudioToLookForNewPostsOnlyWhenTheTokenMay() async throws {
        let poll = "POST \(Self.api)/subscriptions/poll"
        let (model, transport) = try await studio(manage: true, answers: [poll: (200, StudioAnswers.polled)])
        let before = transport.keys.count
        await model.refreshAll()
        let after = transport.keys.dropFirst(before)
        #expect(after.first == poll)
        #expect(after.contains(Self.readingKey))
        let (reading, readingTransport) = try await studio(manage: false, answers: [poll: (200, StudioAnswers.polled)])
        await reading.refreshAll()
        #expect(!readingTransport.keys.contains(poll))
    }

    /// A pull on a followed blyg's page asks Studio to look for new posts as the feed's pull does, when the token may, and
    /// reads that blyg's posts again, once more after Studio has had time to look (the plan's pull to refresh).
    @Test(arguments: [true, false])
    func pullingABlygsPageAsksStudioToLookForNewPostsOnlyWhenTheTokenMay(manage: Bool) async throws {
        let poll = "POST \(Self.api)/subscriptions/poll"
        let radioPage = "GET \(Self.api)/reading?sub=\(Self.radio)&limit=50"
        let (model, transport) = try await studio(manage: manage, answers: [
            poll: (200, StudioAnswers.polled), radioPage: (200, StudioAnswers.page([StudioAnswers.radio1])),
        ])
        model.reader.looksAgainAfter = [.milliseconds(1)]
        let page = try #require(model.reader.separateFeed(.subscription(id: Self.radio)))
        await page.open()
        let before = transport.keys.count
        transport.queue(radioPage, [(200, StudioAnswers.page([StudioAnswers.radio1]))])
        transport.set(radioPage, (200, StudioAnswers.page([StudioAnswers.radio2, StudioAnswers.radio1])))
        await model.reader.refresh(page)
        await model.reader.lookedAgain()
        let after = Array(transport.keys.dropFirst(before))
        #expect(after.first == (manage ? poll : radioPage))
        #expect(after.filter { $0 == poll }.count == (manage ? 1 : 0))
        #expect(page.rows.count == (manage ? 2 : 1), "what Studio found after the pull's answer")
    }

    /// A Feed pull or a follow while a blyg page's later read is waiting starts the wait again without dropping the page,
    /// and asks Studio nothing more.
    @Test(arguments: [false, true])
    func aPagesLaterReadOutlivesAFeedPullOrAFollowMeanwhile(byAFollow: Bool) async throws {
        let poll = "POST \(Self.api)/subscriptions/poll"
        let radioPage = "GET \(Self.api)/reading?sub=\(Self.radio)&limit=50"
        let (model, transport) = try await studio(manage: true, answers: [
            poll: (200, StudioAnswers.polled), radioPage: (200, StudioAnswers.page([StudioAnswers.radio1])),
            Self.followKey: (200, StudioAnswers.previewFollow),
        ])
        let page = try #require(model.reader.separateFeed(.subscription(id: Self.radio)))
        await page.open()
        model.reader.looksAgainAfter = [.seconds(600)]
        await model.reader.refresh(page)
        model.reader.looksAgainAfter = [.milliseconds(1)]
        transport.set(radioPage, (200, StudioAnswers.page([StudioAnswers.radio2, StudioAnswers.radio1])))
        if byAFollow {
            let found = try await model.studioFollowPreview("smallradio.example")
            transport.set(Self.followKey, (201, StudioAnswers.followed))
            _ = try await model.studioFollow(found)
        } else {
            await model.refreshAll()
        }
        await model.reader.lookedAgain()
        #expect(page.rows.count == 2, "the page shows what Studio found after its pull")
        #expect(transport.keys.filter { $0 == poll }.count == (byAFollow ? 1 : 2))
    }

    /// A page's later read under way as its session ends (a new token here) goes no further: the new session's feed is read
    /// only by that session.
    @Test func aLaterReadFromAnEndedSessionNeverReadsTheNextSessionsFeed() async throws {
        let radioPage = "GET \(Self.api)/reading?sub=\(Self.radio)&limit=50"
        let (model, transport) = try await studio(manage: true, answers: [
            "POST \(Self.api)/subscriptions/poll": (200, StudioAnswers.polled), radioPage: (200, StudioAnswers.page([StudioAnswers.radio1])),
        ])
        let page = try #require(model.reader.separateFeed(.subscription(id: Self.radio)))
        await page.open()
        model.reader.looksAgainAfter = [.milliseconds(1)]
        let held = transport.delay(radioPage)
        let pulling = Task { await model.reader.refresh(page) }
        await until { transport.keys.filter { $0 == radioPage }.count == 3 } // its opening, the pull's read and the later one
        try await connect(model, token: "newer")
        func newFeedReads() -> Int {
            transport.sent.filter { "GET \($0.url!.absoluteString)" == Self.readingKey && $0.value(forHTTPHeaderField: "Authorization") == "Bearer newer" }.count
        }
        let ownReads = newFeedReads()
        held.release()
        await pulling.value
        await model.reader.lookedAgain()
        #expect(ownReads > 0, "the new session read its own feed")
        #expect(newFeedReads() == ownReads, "the ended session's later read stopped at the page")
    }

    /// A follow Studio accepted, whose list update is under way as another Studio is picked, leaves that Studio's session
    /// alone: no later read of its feed, and no restart of its wait.
    @Test func aFollowFinishingAsAnotherStudioIsPickedStartsNoLaterReadThere() async throws {
        let (model, transport, _) = try await twoStudios()
        transport.set(Self.followKey, (200, StudioAnswers.previewFollow))
        transport.set("GET \(Self.api)/reading?sub=\(Self.radio)&limit=50", (200, StudioAnswers.page([StudioAnswers.radio1])))
        let page = try #require(model.reader.separateFeed(.subscription(id: Self.radio)))
        await page.open()
        model.reader.looksAgainAfter = [.milliseconds(1)]
        let found = try await model.studioFollowPreview("smallradio.example")
        transport.set(Self.followKey, (201, StudioAnswers.followed))
        // The list update tells the app the list changed, then waits for the rows of the blyg page still open: the person
        // picks the other Studio there, after the follow's own check that its session is current, and that Studio opens
        // during the wait.
        let listChanged = model.reader.onListChanged
        var picked = false
        model.reader.onListChanged = { [weak model] in
            listChanged()
            if !picked { picked = true; model?.setReadingFrom(Fixtures.elsewhereOrigin) }
        }
        let otherFeed = "GET \(Self.other)/reading?limit=50"
        let before = transport.keys.filter { $0 == otherFeed }.count
        try await model.studioFollow(found)
        await model.sourceChange?.value
        await model.reader.lookedAgain()
        #expect(picked)
        #expect(transport.keys.filter { $0 == otherFeed }.count == before + 1, "the other Studio's feed is read only as it opens")
        withExtendedLifetime(page) {}
    }

    /// Studio answers the request to look for new posts before it has looked, so the feed is read again a little later.
    @Test func postsStudioFindsAfterAnsweringARefreshStillArrive() async throws {
        let (model, transport) = try await studio(manage: true, answers: ["POST \(Self.api)/subscriptions/poll": (200, StudioAnswers.polled)])
        model.reader.looksAgainAfter = [.milliseconds(1)]
        let new = StudioAnswers.imported(Self.radio, "Small Radio", "l0-new", "2026-12-20T10:00:00Z", "https://smallradio.example/3", "Radio three")
        transport.queue(Self.readingKey, [(200, StudioAnswers.page([StudioAnswers.oak]))])
        transport.set(Self.readingKey, (200, StudioAnswers.page([new, StudioAnswers.oak])))
        await model.refreshAll()
        await model.reader.lookedAgain()
        #expect(model.reader.feed?.rows.first?.excerpt.hasPrefix("Radio three") == true)
    }

    @Test func savedPostsStayReadableWhenStudioCantBeReached() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "blyg reading \(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = CountingStore(), tokens = MemoryTokenStore(), cache = ReadingCache(directory: folder)
        defer { store.removeFiles() }
        let online = model(FakeTransport(Self.answers(manage: true)), store: store, tokens: tokens, cache: cache)
        try await online.add("sample.example")
        try await connect(online)
        await online.saveFinished()
        await cache.written()

        let down = FakeTransport([:])
        for key in [Self.readingKey, Self.subscriptionsKey, Self.capabilitiesKey, "GET \(Self.api)/hoppers"] { down.set(key, (-1, "")) }
        let offline = model(down, store: store, tokens: tokens, cache: ReadingCache(directory: folder))
        await offline.refreshAtLaunch()
        await offline.sourceChange?.value
        #expect(titles(offline) == ["Oak Notes", "Small Radio", "Small Radio"])
        #expect(offline.reader.feed?.failure != nil)
        #expect(offline.reader.hoppers.map(\.name) == ["Picks"])
        #expect(offline.reader.subscriptions.count == 2 && !offline.reader.listIsCurrent)
    }

    @Test func disconnectingForgetsWhatWasSavedFromTheStudio() async throws {
        let cache = ReadingCache()
        let (model, _) = try await studio(manage: true, cache: cache)
        #expect(await cache.kept(for: Fixtures.origin).lenses["feed"]?.entries.count == 3)
        model.disconnect(Fixtures.origin)
        #expect(await cache.kept(for: Fixtures.origin).lenses.isEmpty)
        #expect(await cache.kept(for: Fixtures.origin).subscriptions.isEmpty)
    }

    /// A feed can hold the owner's drafts and private posts beside what they read (docs/privacy.md: they are shown, never saved).
    /// Nor is one saved whose mark, or whole entry, this app can't read: it may be either.
    @Test func onlyWhatIsKnownToBePublicIsSaved() async throws {
        func own(_ id: String, _ fields: String) -> String {
            StudioAnswers.ownDraft.replacingOccurrences(of: "16fbvzsxbc5hc4mzj5pynf54qb", with: id).replacingOccurrences(of: #""draft":true"#, with: fields)
        }
        let unknown = own("unknown", #""private":true"#).replacingOccurrences(of: #""own":{"id":"unknown""#, with: #""own":{"id":7"#)
        let cache = ReadingCache()
        let (model, _) = try await studio(manage: true, answers: [
            "GET \(Self.api)/reading?hopper=h1&limit=50": (200, StudioAnswers.page([
                StudioAnswers.herons, StudioAnswers.ownDraft, own("private", #""private":true"#), own("odd", #""private":"yes""#),
                own("oddDraft", #""draft":{}"#), own("null", #""private":null"#), own("nullDraft", #""draft":null"#), unknown, StudioAnswers.own,
                own("public", #""private":false,"draft":false"#)])),
        ], cache: cache)
        await model.reader.show(.hopper(id: "h1"))
        #expect(model.reader.feed?.rows.map(\.notPublic) == [nil, .draft, .private, .private, .draft, .private, .draft, nil, nil])
        #expect(await cache.kept(for: Fixtures.origin).lenses["hopper:h1"]?.entries.map(\.key)
            == ["imported:[\"4s763kqyqxd6mtk489sdgt2rrc\",\"0000000000000000000000000h\"]", "own:35rjch4byy4m4nnb9jsfee77gc", "own:public"])
    }

    /// The tint each blyg's own color gives its rows stays, with a Studio as the source (the approved plan).
    @Test func aBlygsOwnColorTintsItsRowsInStudiosFeed() async throws {
        let fetcher = FakeFetcher.sample()
        fetcher.set("https://fieldbook.example/blyg/blyg.json", .init(body: #"{"blyg":"0.4","title":"Field Book","generator":"blygger-studio/0.80.0"}"#))
        fetcher.set("https://fieldbook.example/blyg/style.css", .init(body: "/* theme: Custom (light) */\n:root { --pencil: #c71585; }\n"))
        let (model, _) = try await studio(manage: true, answers: [
            Self.readingKey: (200, StudioAnswers.page([StudioAnswers.herons, StudioAnswers.oak])),
            Self.subscriptionsKey: (200, StudioAnswers.list([StudioAnswers.fieldBookFollowed])),
        ], fetcher: fetcher)
        await model.reader.themesSettled()
        #expect(model.reader.feed?.rows.map { $0.tint?.light } == [0xC71585, nil])
        let asked = fetcher.requestCount
        await model.reader.feed?.read()
        await model.reader.themesSettled()
        #expect(fetcher.requestCount == asked) // once a day
    }

    // MARK: Whole posts

    @Test func aFollowedPostOpensWholeWithItsAuthorAndItsVersionNote() async throws {
        let item = "GET \(Self.api)/imports/\(StudioAnswers.fieldBook)/\(StudioAnswers.heronsId)"
        let (model, _) = try await studio(manage: true, answers: [
            Self.readingKey: (200, StudioAnswers.page([StudioAnswers.herons])),
            item: (200, StudioAnswers.heronsWhole), item + "/history": (200, StudioAnswers.heronsHistory),
        ])
        let row = try #require(model.reader.feed?.rows.first)
        let whole = try #require(await model.fullDocument(for: row))
        #expect(whole.author?.name == "Fay Field")
        #expect(whole.created == "2026-12-15T08:00:00Z") // the row has only the date it's shown under
        #expect(BlygURL.page(for: whole, origin: row.origin)?.absoluteString == "https://fieldbook.example/blyg/f/0000000000000000000000000h/")
        #expect(await model.versionHistory(of: row).map(\.note) == [nil, "counted again"])
    }

    /// Studio's feed doesn't say which version the owner's own post is, and a reply has to name it.
    @Test func theOwnersOwnPostGetsItsVersionFromStudioBeforeItCanBeAnswered() async throws {
        let (model, _) = try await studio(manage: true, answers: [
            Self.readingKey: (200, StudioAnswers.page([StudioAnswers.own])),
            "GET \(Self.api)/items/\(StudioAnswers.ownId)": (200, StudioAnswers.ownWhole),
        ])
        let row = try #require(model.reader.feed?.rows.first)
        #expect(row.blygTitle == "Sample Notes")
        #expect(row.document.version == 0)
        #expect(await model.fullDocument(for: row)?.version == 1)
    }

    // MARK: One source at a time

    @Test func theDevicesOwnReadingStopsWhileAStudioIsTheSourceAndComesBackAfter() async throws {
        let fetcher = FakeFetcher.sample()
        let transport = FakeTransport(Self.answers(manage: false))
        let model = model(transport, fetcher: fetcher)
        try await model.add("elsewhere.example/blyg/")
        try await model.add("sample.example")
        try await connect(model)
        let index = "https://elsewhere.example/blyg/items/index.json"
        func asked() -> Int { fetcher.requested.filter { $0 == index }.count }
        let before = asked()
        await model.refreshAll()
        await model.refresh(Fixtures.elsewhereOrigin)
        await model.refreshStale(now: .now.addingTimeInterval(3600))
        #expect(asked() == before)

        model.disconnect(Fixtures.origin)
        await model.sourceChange?.value
        #expect(model.reader.feed == nil)
        #expect(asked() == before + 1)
        #expect(model.timeline.contains { $0.origin == Fixtures.elsewhereOrigin })
    }

    @Test func withTwoStudiosConnectedThePickedOneIsReadAndBothCanBePostedTo() async throws {
        let (model, _, _) = try await twoStudios()
        #expect(titles(model) == ["Oak Notes", "Small Radio", "Small Radio"]) // the first stays the source until another is picked
        model.setReadingFrom(Fixtures.elsewhereOrigin)
        await model.sourceChange?.value
        #expect(titles(model) == ["Field Book"])
        #expect(model.postingBlygs.map(\.origin) == [Fixtures.origin, Fixtures.elsewhereOrigin])
    }

    // MARK: Answers that arrive after the connection they were asked over

    @Test func whatWasOnItsWayWhenAStudioIsDisconnectedDoesntBringItsFeedBack() async throws {
        let cache = ReadingCache()
        let (model, transport) = try await studio(manage: true, answers: [Self.followKey: (201, StudioAnswers.fieldBookFollowed)], cache: cache)
        let feed = try #require(model.reader.feed)
        let source = try #require(model.studioSource)
        let gates = [Self.readingKey, Self.subscriptionsKey, "GET \(Self.api)/hoppers"].map { transport.delay($0) }
        transport.set("GET \(Self.api)/hoppers", (200, StudioAnswers.hoppers.replacingOccurrences(of: "Picks", with: "Birds")))
        let reading = Task { await feed.read() }
        await until { gates.allSatisfy(\.wasReached) }
        model.disconnect(Fixtures.origin)
        gates.forEach { $0.release() }
        await reading.value
        await model.sourceChange?.value
        // A follow Studio made just as it was disconnected isn't written back either.
        await model.reader.noteFollowed(try #require(model.reader.subscriptions.first ?? StudioSubscription(kind: "blyg")), fetchingPosts: false, by: source)
        let kept = await cache.kept(for: Fixtures.origin)
        #expect(kept.lenses.isEmpty && kept.subscriptions.isEmpty && kept.hoppers.isEmpty)
        #expect(model.reader.subscriptions.isEmpty && model.reader.hoppers.isEmpty)
    }

    /// One Studio picked, then another, then the first again: its connection never changed, but what was asked before the switch
    /// belongs to a reading that ended.
    @Test func answersFromBeforeASwitchAwayAndBackChangeNothing() async throws {
        let other = "https://elsewhere.example/blyg/api"
        let cache = ReadingCache(), follows = MemoryFollowStore()
        let transport = FakeTransport(Self.answers(manage: true, [
            "GET \(other)/capabilities": (200, StudioAnswers.capabilities(manage: true).replacingOccurrences(of: Self.api, with: other)),
            "GET \(other)/reading?limit=50": (200, StudioAnswers.page([StudioAnswers.herons])),
            "GET \(other)/hoppers": (200, StudioAnswers.hoppers), "GET \(other)/subscriptions": (200, StudioAnswers.list([StudioAnswers.fieldBookFollowed])),
        ]))
        let model = model(transport, follows: follows, cache: cache)
        try await model.add("sample.example")
        let asked = [Self.readingKey, Self.subscriptionsKey, "GET \(Self.api)/hoppers"]
        let first = asked.map { transport.delay($0) }
        try await model.connect(Fixtures.origin, token: "secret")
        let opening = model.sourceChange
        await until { first.allSatisfy(\.wasReached) }

        _ = try await model.addToConnect("elsewhere.example/blyg/")
        try await model.connect(Fixtures.elsewhereOrigin, token: "other")
        model.setReadingFrom(Fixtures.elsewhereOrigin)
        await model.sourceChange?.value
        #expect(titles(model) == ["Field Book"])
        let shared = follows.followed()
        #expect(shared.contains(StudioAnswers.fieldBookOrigin))

        let second = asked.map { transport.delay($0) }
        model.setReadingFrom(Fixtures.origin)
        await until { second.allSatisfy(\.wasReached) }
        first.forEach { $0.release() }
        await opening?.value
        #expect(titles(model).isEmpty && model.reader.hoppers.isEmpty && model.reader.subscriptions.isEmpty)
        let kept = await cache.kept(for: Fixtures.origin)
        #expect(kept.lenses.isEmpty && kept.hoppers.isEmpty && kept.subscriptions.isEmpty)
        #expect(follows.followed() == shared)

        second.forEach { $0.release() }
        await model.sourceChange?.value
        #expect(titles(model) == ["Oak Notes", "Small Radio", "Small Radio"])
        #expect(model.reader.hoppers.map(\.name) == ["Picks"] && model.reader.subscriptions.count == 2)
    }

    /// A blyg's page asked for its posts with the token that a new one replaces, and is still open.
    @Test func aBlygsOpenPageIsReadAgainWithANewTokenAndTheOldOnesAnswerIsNotSaved() async throws {
        let key = "GET \(Self.api)/reading?sub=\(Self.radio)&limit=50"
        let cache = ReadingCache()
        let (model, transport) = try await studio(manage: true, answers: [key: (200, StudioAnswers.page([StudioAnswers.radio1]))], cache: cache)
        func asked() -> [URLRequest] { transport.sent.filter { "GET \($0.url!.absoluteString)" == key } }
        let old = transport.delay(key)
        func scene() -> UIWindowScene? { UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first }
        await until { scene() != nil } // the tests can start before iOS has given the app one
        let window = UIWindow(windowScene: try #require(scene()))
        window.rootViewController = UIHostingController(rootView: StudioSubscriptionView(id: Self.radio).environment(model))
        window.isHidden = false
        defer { window.isHidden = true }
        await until { asked().count == 1 }
        // The page keeps its feed to itself, so a second one like it stands for what its answer does.
        let feed = try #require(model.reader.separateFeed(.subscription(id: Self.radio)))
        let reading = Task { await feed.open() }
        await until { asked().count == 2 }

        let new = transport.delay(key)
        try await connect(model, token: "newer")
        await until { new.wasReached }
        #expect(asked().last?.value(forHTTPHeaderField: "Authorization") == "Bearer newer")
        old.release()
        await reading.value
        #expect(feed.rows.isEmpty)
        #expect(await cache.kept(for: Fixtures.origin).lenses[feed.lens.storageKey] == nil)
        new.release()
    }

    /// A post's whole text and its versions, asked for before the Studio was disconnected or its token replaced.
    @Test(arguments: [true, false])
    func aPostAskedForBeforeItsConnectionChangedIsNotShown(byANewToken: Bool) async throws {
        let theirs = "GET \(Self.api)/imports/\(StudioAnswers.fieldBook)/\(StudioAnswers.heronsId)"
        let own = "GET \(Self.api)/items/\(StudioAnswers.ownId)"
        let (model, transport) = try await studio(manage: true, answers: [
            Self.readingKey: (200, StudioAnswers.page([StudioAnswers.herons, StudioAnswers.own])),
            theirs: (200, StudioAnswers.heronsWhole), theirs + "/history": (200, StudioAnswers.heronsHistory), own: (200, StudioAnswers.ownWhole),
        ])
        let rows = try #require(model.reader.feed?.rows)
        #expect(rows.map(\.blygTitle) == ["Field Book", "Sample Notes"])
        let gates = [theirs, theirs + "/history", own].map { transport.delay($0) }
        let bodies = rows.map { row in Task { await model.fullDocument(for: row) } }
        let versions = Task { await model.versionHistory(of: rows[0]) }
        await until { gates.allSatisfy(\.wasReached) }
        if byANewToken { try await connect(model, token: "newer") } else { model.disconnect(Fixtures.origin) }
        gates.forEach { $0.release() }
        for body in bodies { #expect(await body.value == nil) }
        #expect(await versions.value.isEmpty)
    }

    /// Two Studios connected: a post opened from the first one's feed after the other was picked is still the first one's.
    @Test func aPostIsReadWholeFromTheStudioItsRowCameFrom() async throws {
        let other = "https://elsewhere.example/blyg/api"
        let item = "/imports/\(StudioAnswers.fieldBook)/\(StudioAnswers.heronsId)"
        let (model, transport) = try await studio(manage: true, answers: [
            Self.readingKey: (200, StudioAnswers.page([StudioAnswers.herons])),
            "GET \(Self.api)\(item)": (200, StudioAnswers.heronsWhole), "GET \(Self.api)\(item)/history": (200, StudioAnswers.heronsHistory),
            "GET \(other)/capabilities": (200, StudioAnswers.capabilities(manage: true).replacingOccurrences(of: "https://sample.example/api", with: other)),
            "GET \(other)/reading?limit=50": (200, StudioAnswers.page([])),
            "GET \(other)/subscriptions": (200, StudioAnswers.list([])),
        ])
        let row = try #require(model.reader.feed?.rows.first)
        _ = try await model.addToConnect("elsewhere.example/blyg/")
        try await model.connect(Fixtures.elsewhereOrigin, token: "other")
        model.setReadingFrom(Fixtures.elsewhereOrigin)
        await model.sourceChange?.value
        #expect(await model.fullDocument(for: row)?.author?.name == "Fay Field")
        #expect(await model.versionHistory(of: row).count == 2)
        #expect(!transport.keys.contains { $0.contains(other + "/imports") })
    }

    @Test func aBlogrollStopsWhenItsStudioIsDisconnected() async throws {
        let transport = FakeTransport(Self.answers(manage: true, [Self.subscriptionsKey: (200, StudioAnswers.list([])),
                                                                  Self.followKey: (201, StudioAnswers.fieldBookFollowed)]))
        let model = model(transport)
        try await model.add("sample.example")
        try await connect(model)
        let plan = try await model.blogrollPlan(of: Fixtures.origin)
        let first = transport.delay(Self.followKey)
        let following = Task { await model.followBlogroll(plan, of: Fixtures.origin) }
        await until { first.wasReached }
        model.disconnect(Fixtures.origin)
        first.release()
        let result = await following.value
        #expect(transport.keys.filter { $0 == Self.followKey }.count == 1)
        #expect(result.added == 1 && result.notFollowed.count == 2)
        #expect(model.library.blygs.map(\.origin) == [Fixtures.origin])
    }

    // MARK: Following

    @Test func followingAsksFirstThenConfirmsAndNothingIsSavedOnTheDevice() async throws {
        let (model, transport) = try await studio(manage: true, answers: [Self.followKey: (200, StudioAnswers.previewFollow)])
        let found = try await model.studioFollowPreview("smallradio.example")
        #expect(found.found.isFeed && found.found.title == "smallradio.example")
        #expect(String(decoding: transport.sent.last?.httpBody ?? Data(), as: UTF8.self) == #"{"url":"smallradio.example"}"#)

        transport.set(Self.followKey, (201, StudioAnswers.followed))
        let made = try await model.studioFollow(found)
        #expect(made.id == Self.radio)
        let body = try JSONSerialization.jsonObject(with: transport.sent.last?.httpBody ?? Data()) as? [String: Any]
        #expect(body?["url"] as? String == "smallradio.example" && body?["confirm"] as? Bool == true)
        #expect(model.library.blygs.map(\.origin) == [Fixtures.origin]) // the Studio keeps the list
    }

    /// The person confirmed what one Studio found: connecting again, or picking another Studio, asks for it afresh.
    @Test func aMatchIsConfirmedOnlyOverTheConnectionItWasShownFrom() async throws {
        let (model, transport) = try await studio(manage: true, answers: [Self.followKey: (200, StudioAnswers.previewFollow)])
        let found = try await model.studioFollowPreview("smallradio.example")
        try await connect(model, token: "another")
        let before = transport.keys.count
        await #expect(throws: LibraryModel.studioChanged) { try await model.studioFollow(found) }
        #expect(transport.keys.count == before)
    }

    @Test(arguments: [(409, StudioAnswers.conflict, FollowFailure.alreadyFollowed), (422, StudioAnswers.unreachable, .unreachable), (403, StudioAnswers.forbidden, .needsManage)])
    func studiosRefusalsAreNamed(status: Int, body: String, expected: FollowFailure) async throws {
        let (model, transport) = try await studio(manage: true, answers: [Self.followKey: (200, StudioAnswers.previewFollow)])
        let found = try await model.studioFollowPreview("smallradio.example")
        transport.set(Self.followKey, (status, body))
        await #expect(throws: expected) { try await model.studioFollow(found) }
        await #expect(throws: expected) { _ = try await model.studioFollowPreview("smallradio.example") }
    }

    @Test func withoutManageNothingIsSentAndTheMissingBoxIsNamed() async throws {
        let (model, transport) = try await studio(manage: false)
        let before = transport.keys.count
        await #expect(throws: FollowFailure.needsManage) { _ = try await model.studioFollowPreview("smallradio.example") }
        await #expect(throws: FollowFailure.needsManage) { try await model.studioUnfollow(Self.radio) }
        await #expect(throws: FollowFailure.needsManage) { _ = try await model.blogrollPlan(of: Fixtures.origin) }
        #expect(transport.keys.count == before)
        #expect(StudioBoxes.manage.firstWords == "Change settings")
        #expect(StudioBoxes.sourcesPage(of: Fixtures.origin).absoluteString == "https://sample.example/studio/reading?view=sources")
    }

    @Test func unfollowingDeletesInStudioAndTakesItsPostsOutOfTheFeedAndTheSavedCopy() async throws {
        let cache = ReadingCache()
        let delete = "DELETE \(Self.api)/subscriptions/\(Self.radio)"
        let (model, transport) = try await studio(manage: true, answers: [delete: (200, StudioAnswers.deleted)], cache: cache)
        try await model.studioUnfollow(Self.radio)
        #expect(transport.keys.last == delete)
        #expect(titles(model) == ["Oak Notes"])
        #expect(model.reader.subscriptions.map(\.title) == ["Oak Notes"])
        #expect(await cache.kept(for: Fixtures.origin).lenses["feed"]?.entries.count == 1)
        #expect(StudioFollowText.unfollow.contains("Studio keeps it in its trash for 30 days"))
    }

    /// Another device unfollowed Small Radio: its posts leave the feed, its own page and every saved feed, as they do for an
    /// unfollow here, and not a page asked for before the list said so brings them back.
    @Test func aBlygLetGoOnAnotherDeviceLeavesEveryFeedHereToo() async throws {
        let cache = ReadingCache()
        let all = StudioAnswers.page([StudioAnswers.oak, StudioAnswers.radio2, StudioAnswers.radio1])
        let radioPage = "GET \(Self.api)/reading?sub=\(Self.radio)&limit=50"
        let (model, transport) = try await studio(manage: true, answers: [
            "GET \(Self.api)/reading?raw=true&limit=50": (200, all), radioPage: (200, StudioAnswers.page([StudioAnswers.radio2])),
        ], cache: cache)
        await model.reader.show(.raw)
        await model.reader.show(.feed)
        let page = try #require(model.reader.separateFeed(.subscription(id: Self.radio)))
        await page.open()
        #expect(page.rows.count == 1)

        let late = transport.delay(Self.readingKey)
        let reading = Task { await model.reader.feed?.read() }
        await until { late.wasReached }
        let oakAlone = StudioAnswers.list([#"{"id":"2rnatd0jeqrmqvwdqghb98b02m","kind":"rss","origin":"https://oaknotes.example/feed.xml","feedUrl":"https://oaknotes.example/feed.xml","title":"Oak Notes","hopperFeedUrl":null}"#])
        transport.set(Self.subscriptionsKey, (200, oakAlone))
        try await model.reader.readSubscriptions()
        #expect(titles(model) == ["Oak Notes"] && page.rows.isEmpty)
        late.release() // Studio wrote this page before the unfollow
        await reading.value
        #expect(titles(model) == ["Oak Notes"])
        let kept = await cache.kept(for: Fixtures.origin)
        #expect(kept.lenses["feed"]?.entries.count == 1 && kept.lenses["raw"]?.entries.count == 1)
        #expect(kept.lenses["sub:\(Self.radio)"] == nil)
    }

    @Test func aListAskedForBeforeAFollowDoesntTakeTheFollowAway() async throws {
        let (model, transport) = try await studio(manage: true, answers: [Self.followKey: (200, StudioAnswers.previewFieldBook)])
        let found = try await model.studioFollowPreview("fieldbook.example/blyg/")
        transport.set(Self.followKey, (201, StudioAnswers.fieldBookFollowed))
        let late = transport.delay(Self.subscriptionsKey)
        let listing = Task { try await model.reader.readSubscriptions() }
        await until { late.wasReached }
        try await model.studioFollow(found)
        late.release()
        try await listing.value
        #expect(model.reader.subscriptions.map(\.title) == ["Oak Notes", "Small Radio", "Field Book"])
    }

    @Test func aShareSheetRequestFollowsInStudioAndIsCleared() async throws {
        let follows = MemoryFollowStore()
        let transport = FakeTransport(Self.answers(manage: true, [Self.followKey: (201, StudioAnswers.fieldBookFollowed)]))
        transport.queue(Self.followKey, [(200, StudioAnswers.previewFieldBook)])
        let model = model(transport, follows: follows)
        try await model.add("sample.example")
        try await connect(model)
        try follows.save(FollowRequest(address: StudioAnswers.fieldBookOrigin, title: "Field Book", asked: .now))
        await model.followRequested()
        let body = try JSONSerialization.jsonObject(with: transport.sent.last { $0.httpMethod == "POST" }?.httpBody ?? Data()) as? [String: Any]
        #expect(body?["url"] as? String == "https://fieldbook.example/blyg/" && body?["confirm"] as? Bool == true)
        #expect(follows.requests().isEmpty)
        // The sheet now says it's followed, and no longer offers the blygs only this phone once followed.
        #expect(follows.followed() == [Fixtures.origin, StudioAnswers.fieldBookOrigin])
    }

    @Test func aShareSheetRequestWaitsForATokenThatCanFollow() async throws {
        let follows = MemoryFollowStore()
        let transport = FakeTransport(Self.answers(manage: false, [Self.followKey: (201, StudioAnswers.fieldBookFollowed)]))
        let model = model(transport, follows: follows)
        try await model.add("sample.example")
        try await connect(model)
        try follows.save(FollowRequest(address: StudioAnswers.fieldBookOrigin, title: "Field Book", asked: .now))
        await model.followRequested()
        #expect(model.waitingForManage == ["Field Book"])
        #expect(follows.requests().count == 1 && !transport.keys.contains(Self.followKey))

        transport.set(Self.capabilitiesKey, (200, StudioAnswers.capabilities(manage: true)))
        transport.queue(Self.followKey, [(200, StudioAnswers.previewFieldBook)])
        try await connect(model, token: "stronger")
        await until { follows.requests().isEmpty }
        #expect(model.waitingForManage.isEmpty)
        #expect(confirmed(transport) == ["https://fieldbook.example/blyg/"])
    }

    /// The addresses the Studio was told to follow, not only asked about.
    func confirmed(_ transport: FakeTransport) -> [String] {
        transport.sent.filter { $0.httpMethod == "POST" }.compactMap { request in
            let body = try? JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any]
            return body?["confirm"] as? Bool == true ? body?["url"] as? String : nil
        }
    }

    /// The person tapped Follow on Field Book in the share sheet. Its address now leads to another blyg, which nobody approved.
    @Test func aShareSheetRequestFollowsOnlyTheBlygTheSheetShowed() async throws {
        let follows = MemoryFollowStore()
        let (moved, request) = (StudioAnswers.previewFieldBook.replacingOccurrences(of: "fieldbook", with: "someoneelse"),
                                FollowRequest(address: StudioAnswers.fieldBookOrigin, title: "Field Book", asked: .now))
        let transport = FakeTransport(Self.answers(manage: true, [Self.followKey: (200, moved)]))
        let model = model(transport, follows: follows)
        try await model.add("sample.example")
        try await connect(model)
        try follows.save(request)
        await model.followRequested()
        #expect(confirmed(transport).isEmpty)
        #expect(follows.requests().map(\.tries) == [1]) // tried again at the next launch, as without a Studio
    }

    /// On its last try, a request is asked of the Studio, and before the answer comes its token is
    /// replaced or another Studio is picked. That answer neither clears the request nor uses up the try, and it's asked again.
    @Test(arguments: [(0, (200, StudioAnswers.previewFieldBook)), (0, (-1, "")), (1, (201, StudioAnswers.fieldBookFollowed)),
                      (1, (409, StudioAnswers.conflict)), (1, (422, StudioAnswers.unreachable))], [true, false])
    func aShareSheetRequestOutlivesTheConnectionItWasAskedOver(late: (answered: Int, with: (Int, String)), byANewToken: Bool) async throws {
        let (model, transport, follows) = try await twoStudios()
        let request = FollowRequest(address: StudioAnswers.fieldBookOrigin, title: "Field Book", asked: .now, tries: LibraryModel.maxFollowTries - 1)
        try follows.save(request)
        transport.queue(Self.followKey, Array(repeating: (200, StudioAnswers.previewFieldBook), count: late.answered) + [late.with])
        let preview = transport.delay(Self.followKey)
        let asking = Task { await model.followRequested() }
        await until { preview.wasReached }
        let create = transport.delay(Self.followKey)
        if late.answered == 1 {
            preview.release()
            await until { create.wasReached }
        }
        if byANewToken { try await connect(model, token: "newer") } else { model.setReadingFrom(Fixtures.elsewhereOrigin) }
        [preview, create].forEach { $0.release() }
        await asking.value
        #expect(follows.requests() == [request])

        let key = byANewToken ? Self.followKey : "POST \(Self.other)/subscriptions"
        transport.queue(key, [(200, StudioAnswers.previewFieldBook), (201, StudioAnswers.fieldBookFollowed)])
        await model.followRequested()
        #expect(follows.requests().isEmpty)
        #expect(transport.keys.last { $0.hasPrefix("POST") } == key)
    }

    /// The same, asked of the phone itself: a Studio is connected before the address answers, and may be disconnected again too.
    /// It's then followed wherever the app reads from by the time it's asked again.
    @Test(arguments: [true, false], [true, false])
    func aShareSheetRequestLookedUpAsAStudioIsConnectedIsAskedAgain(answers: Bool, disconnectedAgain: Bool) async throws {
        let follows = MemoryFollowStore(), fetcher = FakeFetcher.sample()
        let transport = FakeTransport(Self.answers(manage: true, [Self.followKey: (201, StudioAnswers.elsewhereFollowed)]))
        let model = model(transport, fetcher: fetcher, follows: follows)
        try await model.add("sample.example")
        let request = FollowRequest(address: Fixtures.elsewhereOrigin, title: "Elsewhere Journal", asked: .now, tries: LibraryModel.maxFollowTries - 1)
        try follows.save(request)
        let lookup = fetcher.delayNext("https://elsewhere.example/blyg/blyg.json")
        let asking = Task { await model.followRequested() }
        await until { lookup.wasReached }
        try await connect(model)
        if disconnectedAgain {
            model.disconnect(Fixtures.origin)
            await model.sourceChange?.value
        }
        if !answers { fetcher.fail("elsewhere.example", with: .timedOut) }
        lookup.release()
        await asking.value
        #expect(model.library.blygs.map(\.origin) == [Fixtures.origin] && follows.requests() == [request])

        fetcher.fail("elsewhere.example", with: nil)
        transport.queue(Self.followKey, [(200, StudioAnswers.previewFieldBook.replacingOccurrences(of: "fieldbook", with: "elsewhere"))])
        await model.followRequested()
        #expect(follows.requests().isEmpty)
        #expect(confirmed(transport) == (disconnectedAgain ? [] : ["https://elsewhere.example/blyg/"]))
        #expect(model.library.blygs.map(\.origin) == [Fixtures.origin] + (disconnectedAgain ? [Fixtures.elsewhereOrigin] : []))
    }

    /// A request still waiting when its blyg is unfollowed would follow it again at the next launch.
    @Test func unfollowingInStudioClearsAShareSheetRequestForTheSameBlyg() async throws {
        let follows = MemoryFollowStore()
        let delete = "DELETE \(Self.api)/subscriptions/\(StudioAnswers.fieldBook)"
        let transport = FakeTransport(Self.answers(manage: true, [Self.subscriptionsKey: (200, StudioAnswers.list([StudioAnswers.fieldBookFollowed])),
                                                                  delete: (200, StudioAnswers.deleted), Self.followKey: (200, StudioAnswers.previewFieldBook)]))
        let model = model(transport, follows: follows)
        try await model.add("sample.example")
        try await connect(model)
        try follows.save(FollowRequest(address: StudioAnswers.fieldBookOrigin, title: "Field Book", asked: .now))
        let asking = transport.delay(Self.followKey)
        let requested = Task { await model.followRequested() }
        await until { asking.wasReached }
        try await model.studioUnfollow(StudioAnswers.fieldBook) // while Studio is still looking the address up
        asking.release()
        await requested.value
        #expect(follows.requests().isEmpty && confirmed(transport).isEmpty)
    }

    /// A blyg connected with an earlier version of the app hasn't said whether its feeds can be read: until it has, nobody knows
    /// whose list a request belongs on.
    @Test func aShareSheetRequestWaitsUntilTheSourceIsKnown() async throws {
        let store = CountingStore(), tokens = MemoryTokenStore(), follows = MemoryFollowStore()
        defer { store.removeFiles() }
        let fetcher = FakeFetcher.sample()
        let transport = FakeTransport(Self.answers(manage: true, [Self.followKey: (201, StudioAnswers.elsewhereFollowed)]))
        let before = model(transport, fetcher: fetcher, store: store, tokens: tokens, follows: follows)
        try await before.add("sample.example")
        try await connect(before)
        before.setStudioAccess(nil, for: Fixtures.origin)
        await before.saveFinished()

        try follows.save(FollowRequest(address: Fixtures.elsewhereOrigin, title: "Elsewhere Journal", asked: .now))
        transport.queue(Self.followKey, [(200, #"{"needsConfirm":true,"kind":"blyg","origin":"https://elsewhere.example/blyg/","title":"Elsewhere Journal"}"#)])
        let updated = model(transport, fetcher: fetcher, store: store, tokens: tokens, follows: follows)
        #expect(!updated.readsFromStudio)
        await updated.followRequested()
        #expect(confirmed(transport) == ["https://elsewhere.example/blyg/"])
        #expect(updated.library.blygs.map(\.origin) == [Fixtures.origin])
    }

    // MARK: Blogrolls

    @Test func aBlogrollIsFollowedThroughStudioOneASecondAtMostAndWithoutOldPosts() async throws {
        let transport = FakeTransport(Self.answers(manage: true, [Self.subscriptionsKey: (200, StudioAnswers.list([]))]))
        let model = model(transport, pace: .milliseconds(40))
        try await model.add("sample.example")
        try await connect(model)
        let plan = try await model.blogrollPlan(of: Fixtures.origin)
        #expect(plan.toFollow.map { $0.feed.host() } == ["elsewhere.example", "plain.example", "feeds.example"])
        transport.queue(Self.followKey, [(201, StudioAnswers.fieldBookFollowed), (409, StudioAnswers.conflict), (422, StudioAnswers.unreachable)])
        let start = ContinuousClock.now
        let result = await model.followBlogroll(plan, of: Fixtures.origin)
        #expect(ContinuousClock.now - start >= .milliseconds(80)) // two waits among three follows
        #expect(result.added == 1 && result.alreadyFollowing == 1 && result.notFollowed.count == 1)
        let posts = transport.sent.filter { $0.httpMethod == "POST" }
        #expect(posts.count == 3)
        for post in posts {
            let body = try JSONSerialization.jsonObject(with: post.httpBody ?? Data()) as? [String: Any]
            #expect(body?["backfill"] as? Bool == false && body?["confirm"] as? Bool == true)
        }
    }

    /// This phone's copy of a blyg stays as it was while it reads from a Studio, so a blogroll added since isn't in it. Only
    /// what the blyg says now can mean it has none.
    @Test func aBlogrollAddedSinceTheStudioWasConnectedIsFound() async throws {
        let now = "https://sample.example/blyg.json"
        let before = Fixtures.manifest.replacingOccurrences(of: #""blogroll""#, with: #""blogroll-not-yet""#)
        try #require(before != Fixtures.manifest)
        let fetcher = FakeFetcher.sample()
        fetcher.set(now, .init(body: before))
        let (model, _) = try await studio(manage: true, answers: [Self.subscriptionsKey: (200, StudioAnswers.list([]))], fetcher: fetcher)
        await #expect(throws: LibraryModel.BlogrollFailure.none) { try await model.blogrollPlan(of: Fixtures.origin) }

        fetcher.set(now, .init(status: 503, body: "Busy"))
        await #expect(throws: LibraryModel.BlogrollFailure.unreadable(status: 503)) { try await model.blogrollPlan(of: Fixtures.origin) }

        fetcher.set(now, .init(body: Fixtures.manifest))
        #expect(try await model.blogrollPlan(of: Fixtures.origin).toFollow.count == 3)
    }

    /// A blogroll the phone knows of is still read when the blyg's manifest can't be; one taken down since is none.
    @Test func aKnownBlogrollIsReadWithoutTheManifestAndOneTakenDownIsNone() async throws {
        let now = "https://sample.example/blyg.json"
        let fetcher = FakeFetcher.sample()
        let (model, _) = try await studio(manage: true, answers: [Self.subscriptionsKey: (200, StudioAnswers.list([]))], fetcher: fetcher)
        fetcher.set(now, .init(status: 503, body: "Busy"))
        #expect(try await model.blogrollPlan(of: Fixtures.origin).toFollow.count == 3)
        fetcher.set(now, .init(body: Fixtures.manifest.replacingOccurrences(of: #""blogroll""#, with: #""blogroll-gone""#)))
        await #expect(throws: LibraryModel.BlogrollFailure.none) { try await model.blogrollPlan(of: Fixtures.origin) }
    }

    // MARK: A blyg's new name

    /// The share sheet and the watch show the name kept with the token. A blyg renamed since gets its new one there, with
    /// the same token and address, whether this phone reads from its Studio or from the blyg itself.
    @Test(arguments: [true, false]) func aRenamedBlygHasItsNewNameInTheShareSheetAndOnTheWatch(readsFromStudio: Bool) async throws {
        let now = "https://sample.example/blyg.json"
        let title = try #require(try decode(Manifest.self, Fixtures.manifest).title)
        let renamed = Fixtures.manifest.replacingOccurrences(of: "\"\(title)\"", with: #""Renamed Journal""#)
        let fetcher = FakeFetcher.sample(), tokens = MemoryTokenStore()
        var answers = Self.answers(manage: true)
        if !readsFromStudio { // a Studio from before its feeds could be read
            answers[Self.capabilitiesKey] = (200, StudioAnswers.capabilities(manage: false).replacingOccurrences(of: #""listReading","#, with: ""))
        }
        let model = model(FakeTransport(answers), fetcher: fetcher, tokens: tokens)
        try await model.add("sample.example")
        try await connect(model)
        #expect(model.readsFromStudio == readsFromStudio)
        var told = 0
        model.onConnectionsChanged = { told += 1 }
        let connected = try #require(tokens.connections().first)
        #expect(connected.title == title)

        await model.refreshAtLaunch() // nothing new: the watch isn't told
        fetcher.set(now, .init(body: renamed))
        await model.refreshAtLaunch()
        await until { tokens.connections().first?.title == "Renamed Journal" }
        #expect(tokens.connections() == [.init(origin: connected.origin, title: "Renamed Journal", api: connected.api)])
        #expect(tokens.token(for: Fixtures.origin) == "secret")
        #expect(model.blyg(Fixtures.origin)?.title == "Renamed Journal")
        #expect(told == 1)

        // An answer that can't be read changes no name.
        fetcher.set(now, .init(status: 503, body: "Busy"))
        await model.refreshAtLaunch()
        #expect(tokens.connections().first?.title == "Renamed Journal")
        #expect(told == 1)
    }

    /// Disconnected while its name is being read: the token stays gone.
    @Test func aNameThatComesAfterDisconnectingBringsNoTokenBack() async throws {
        let now = "https://sample.example/blyg.json"
        let fetcher = FakeFetcher.sample(), tokens = MemoryTokenStore()
        let model = model(FakeTransport(Self.answers(manage: true)), fetcher: fetcher, tokens: tokens)
        try await model.add("sample.example")
        try await connect(model)
        fetcher.set(now, .init(body: Fixtures.manifest.replacingOccurrences(of: "\"title\"", with: "\"was\"")))
        let gate = fetcher.delayNext(now)
        let reading = Task { await model.refreshConnectedNames() }
        await until { gate.wasReached }
        model.disconnect(Fixtures.origin)
        gate.release()
        await reading.value
        #expect(tokens.connections().isEmpty && tokens.token(for: Fixtures.origin) == nil)
    }

    /// The rule a blogroll keeps without a Studio: what the person unfollows while it runs, it doesn't follow again, by the
    /// address it lists or by one that leads to the same blyg.
    @Test func aBlogrollThroughStudioDoesntBringBackWhatIsUnfollowedMeanwhile() async throws {
        let plain = #"{"id":"s-plain","kind":"rss","origin":"https://feeds.example/feed.xml","feedUrl":"https://feeds.example/feed.xml","title":"Plain","hopperFeedUrl":null}"#
        let transport = FakeTransport(Self.answers(manage: true, [
            Self.subscriptionsKey: (200, StudioAnswers.list([])),
            "DELETE \(Self.api)/subscriptions/s-plain": (200, StudioAnswers.deleted), "DELETE \(Self.api)/subscriptions/\(StudioAnswers.fieldBook)": (200, StudioAnswers.deleted),
        ]))
        let model = model(transport)
        try await model.add("sample.example")
        try await connect(model)
        let plan = try await model.blogrollPlan(of: Fixtures.origin)
        #expect(plan.toFollow.map { $0.feed.host() } == ["elsewhere.example", "plain.example", "feeds.example"])
        // The second entry's address leads to Field Book.
        transport.queue(Self.followKey, [(201, StudioAnswers.elsewhereFollowed), (200, StudioAnswers.previewFieldBook)])
        let first = transport.delay(Self.followKey)
        let following = Task { await model.followBlogroll(plan, of: Fixtures.origin) }
        await until { first.wasReached }
        // Meanwhile, by hand: both followed, and unfollowed again.
        let source = try #require(model.studioSource)
        for made in [plain, StudioAnswers.fieldBookFollowed] {
            let subscription = try JSONDecoder().decode(StudioSubscription.self, from: Data(made.utf8))
            await model.reader.noteFollowed(subscription, fetchingPosts: false, by: source)
            try await model.studioUnfollow(try #require(subscription.id))
        }
        first.release()
        let result = await following.value
        #expect(confirmed(transport).count == 1)
        #expect(result.added == 1 && result.notFollowed.isEmpty)
        #expect(model.reader.subscriptions.map(\.title) == ["Elsewhere Journal"])
    }

    // MARK: Offering this phone's follows
    // Jenna, 2026-12-21: "Yes, keep it. The phone uses Studio's list while connected, without deleting its own follows."

    /// The sample blyg connected on a phone that already follows a blyg and a feed on its own.
    private func phoneWithItsOwnFollows(listing subscriptions: (Int, String), store: (any LibraryPersisting)? = nil,
                                        tokens: any TokenStore = MemoryTokenStore()) async throws -> (LibraryModel, FakeTransport) {
        let transport = FakeTransport(Self.answers(manage: true, [Self.subscriptionsKey: subscriptions]))
        let model = model(transport, store: store, tokens: tokens)
        for address in ["elsewhere.example/blyg/", "https://feeds.example/feed.xml", "sample.example"] { try await model.add(address) }
        #expect(!model.readsFromStudio)
        try await connect(model)
        return (model, transport)
    }
    private let ownFollows = [Fixtures.elsewhereOrigin, URL(string: "https://feeds.example/feed.xml")!]
    private let nothing = (200, StudioAnswers.list([]))

    /// The Studio's answers: each follow made, though as another one than was asked for; both there already, though its list
    /// holds neither; neither reachable. None shows the Studio following what the phone does, so both stay offered, and the
    /// phone keeps its list.
    @Test(arguments: [(201, StudioAnswers.followed, [0, 2, 0, 0, 2]), (409, StudioAnswers.conflict, [0, 0, 2, 0, 2]),
                      (422, StudioAnswers.unreachable, [0, 0, 0, 2, 0])])
    func followsStudioDoesntListStayOfferedAndThePhoneKeepsItsList(status: Int, body: String, counts: [Int]) async throws {
        let (model, transport) = try await phoneWithItsOwnFollows(listing: nothing)
        #expect(model.followsToOffer.map(\.origin) == ownFollows) // the connected blyg is the person's own
        transport.set(Self.followKey, (status, body))
        let result = await model.copyFollowsToStudio(model.followsToOffer)
        #expect([result.added, result.addedFeeds, result.alreadyFollowing, result.notFollowed.count, result.notListed.count] == counts)
        #expect(model.library.blygs.map(\.origin) == ownFollows + [Fixtures.origin])
        #expect(model.followsToOffer.map(\.origin) == ownFollows)
    }

    /// One follow made at the address asked for and one at another: only the second is still offered, and it is named.
    @Test func onlyTheFollowStudioDoesntListStaysOffered() async throws {
        let (model, transport) = try await phoneWithItsOwnFollows(listing: nothing)
        transport.queue(Self.followKey, [(201, StudioAnswers.elsewhereFollowed), (201, StudioAnswers.followed)])
        let result = await model.copyFollowsToStudio(model.followsToOffer)
        #expect(result.notListed == [.init(name: "Field Notes", link: URL(string: "https://feeds.example/"))])
        #expect(model.followsToOffer.map(\.origin) == [ownFollows[1]])
    }

    @Test func disconnectingWhileFollowsAreAddedSendsNoMoreAndThePhoneKeepsItsList() async throws {
        let (model, transport) = try await phoneWithItsOwnFollows(listing: nothing)
        transport.set(Self.followKey, (201, StudioAnswers.elsewhereFollowed))
        let first = transport.delay(Self.followKey)
        let adding = Task { await model.copyFollowsToStudio(model.followsToOffer) }
        await until { first.wasReached }
        model.disconnect(Fixtures.origin)
        first.release()
        let result = await adding.value
        #expect(result.added == 1 && result.notFollowed.count == 1)
        #expect(transport.keys.filter { $0 == Self.followKey }.count == 1)
        #expect(model.library.blygs.map(\.origin) == ownFollows + [Fixtures.origin])
    }

    /// Once the Studio follows each of them as the phone does, a blyg unfollowed on another device isn't offered back to it, even
    /// after the app has been closed. The phone's own list still has it once the Studio is disconnected, unless it was unfollowed
    /// on this phone.
    @Test func aBlygUnfollowedElsewhereIsNotOfferedAgainAndOneUnfollowedHereLeavesBothLists() async throws {
        let store = CountingStore(), tokens = MemoryTokenStore()
        defer { store.removeFiles() }
        let (first, transport) = try await phoneWithItsOwnFollows(listing: nothing, store: store, tokens: tokens)
        transport.queue(Self.followKey, [(201, StudioAnswers.elsewhereFollowed), (201, StudioAnswers.feedsFollowed)])
        _ = await first.copyFollowsToStudio(first.followsToOffer)
        await first.saveFinished()

        let model = model(transport, store: store, tokens: tokens) // opened again, and by now the Studio follows nothing
        await model.refreshAtLaunch()
        await model.sourceChange?.value
        #expect(model.reader.listIsCurrent && model.reader.subscriptions.isEmpty)
        #expect(model.followsToOffer.isEmpty)
        model.disconnect(Fixtures.origin)
        await model.sourceChange?.value
        #expect(model.library.blygs.map(\.origin) == ownFollows + [Fixtures.origin])

        transport.set(Self.subscriptionsKey, (200, StudioAnswers.list([StudioAnswers.elsewhereFollowed])))
        transport.set("DELETE \(Self.api)/subscriptions/s1", (200, StudioAnswers.deleted))
        try await connect(model)
        #expect(model.followsToOffer.map(\.origin) == [ownFollows[1]]) // a new connection asks anew
        try await model.studioUnfollow("s1")
        model.disconnect(Fixtures.origin)
        #expect(model.library.blygs.map(\.origin) == [ownFollows[1], Fixtures.origin])
    }

    /// Nothing is offered before the Studio has said what it follows, nor when it follows everything the phone does. Then what is
    /// unfollowed elsewhere isn't offered back to it either.
    @Test func aStudioThatFollowsEverythingIsOfferedNothing() async throws {
        let (model, transport) = try await phoneWithItsOwnFollows(listing: (503, #"{"code":"unavailable","message":"Try again later"}"#))
        #expect(model.followsToOffer.isEmpty)
        for list in [[StudioAnswers.elsewhereFollowed, StudioAnswers.feedsFollowed], [StudioAnswers.feedsFollowed]] {
            transport.set(Self.subscriptionsKey, (200, StudioAnswers.list(list)))
            try await model.reader.readSubscriptions()
            #expect(model.reader.subscriptions.count == list.count && model.followsToOffer.isEmpty)
        }
        #expect(!transport.keys.contains(Self.followKey))
        #expect(model.library.blygs.map(\.origin) == ownFollows + [Fixtures.origin])
    }

    @Test func aBlygAddedToBeConnectedIsNotOfferedToStudio() async throws {
        let (model, _) = try await studio(manage: true)
        let mine = try await model.addToConnect("elsewhere.example/blyg/")
        try await model.reader.readSubscriptions()
        #expect(model.followsToOffer.isEmpty)
        #expect(model.blyg(mine) != nil)
    }

    // MARK: Export

    @Test func exportSavesTheListInUse() async throws {
        let (model, transport) = try await studio(manage: true)
        let fresh = try await model.followsAsOPML()
        #expect(Blogroll.entries(in: fresh.data).map(\.title) == ["Oak Notes", "Small Radio"])
        #expect(fresh.savedOn == nil)
        // Studio can't be asked: the list last read, dated.
        transport.set(Self.subscriptionsKey, (-1, ""))
        let kept = try await model.followsAsOPML()
        #expect(Blogroll.entries(in: kept.data).count == 2)
        #expect(kept.savedOn != nil)

        model.disconnect(Fixtures.origin)
        let own = try await model.followsAsOPML()
        #expect(Blogroll.entries(in: own.data).map(\.title) == ["Sample Notes"])
    }

    /// Another Studio is picked while the first one's list is being asked for. Neither that list
    /// nor the saved copy of it is handed over as the list in use.
    @Test(arguments: [(200, StudioAnswers.subscriptions), (-1, "")])
    func aListAskedForBeforeASwitchIsNotExported(status: Int, body: String) async throws {
        let (model, transport, _) = try await twoStudios()
        transport.set(Self.subscriptionsKey, (status, body))
        let list = transport.delay(Self.subscriptionsKey)
        let exporting = Task { try await model.followsAsOPML() }
        await until { list.wasReached }
        model.setReadingFrom(Fixtures.elsewhereOrigin)
        list.release()
        await #expect(throws: LibraryModel.connectionChanged) { _ = try await exporting.value }
        #expect(Blogroll.entries(in: try await model.followsAsOPML().data).map(\.title) == ["Field Book"])
    }

    @Test func exportSaysSoWhenThereIsNoListToSave() async throws {
        let (model, _) = try await studio(manage: true, answers: [Self.subscriptionsKey: (503, #"{"code":"unavailable","message":"Try again later"}"#)])
        await #expect(throws: StudioError.self) { _ = try await model.followsAsOPML() }
    }

    // MARK: Disconnecting

    @Test func disconnectingCanKeepFollowingTheSameBlygsOnTheDevice() async throws {
        let list = StudioAnswers.list([
            #"{"id":"s1","kind":"blyg","origin":"https://elsewhere.example/blyg/","title":"Elsewhere Journal","hopperFeedUrl":null}"#,
            #"{"id":"s2","kind":"blyg","origin":"https://gone.example/","title":"Gone","hopperFeedUrl":null}"#,
            // One public hopper of a blyg: the device can't follow one list, and mustn't follow the whole blyg in its place.
            #"{"id":"s3","kind":"rss","origin":"https://fieldbook.example/blyg/","feedUrl":"https://fieldbook.example/blyg/h/picks/feed.xml","title":"Picks — Field Book","hopperFeedUrl":"https://fieldbook.example/blyg/h/picks/feed.xml"}"#,
        ])
        let fetcher = FakeFetcher.sample()
        fetcher.set("https://fieldbook.example/blyg/h/picks/feed.xml", FakeFetcher.Answer(body: Fixtures.plainFeed)) // readable, so only the app's own rule leaves it out
        let (model, _) = try await studio(manage: true, answers: [Self.subscriptionsKey: (200, list)], fetcher: fetcher)
        let missed = try await model.disconnectKeepingFollows(Fixtures.origin)
        #expect(missed.map(\.name) == ["Gone", "Picks — Field Book"])
        #expect(model.library.blygs.map(\.origin) == [Fixtures.origin, Fixtures.elsewhereOrigin])
        #expect(!model.readsFromStudio && !model.isConnected(Fixtures.origin))
    }

    /// The token is replaced or another Studio is picked while the list is asked for, or while a
    /// blyg on it is looked up. What arrives after that is followed by nobody, and the Studio stays connected.
    @Test(arguments: [true, false], [true, false])
    func keepingTheSameBlygsStopsWhenTheConnectionEnds(whileReadingTheList: Bool, byANewToken: Bool) async throws {
        let fetcher = FakeFetcher.sample()
        for (url, answer) in Fixtures.responses where url.contains("elsewhere.example") {
            func named(_ text: String) -> String { text.replacingOccurrences(of: "elsewhere.example", with: "fieldbook.example") }
            fetcher.set(named(url), .init(status: answer.status, body: named(answer.body)))
        }
        let (model, transport, _) = try await twoStudios(fetcher: fetcher)
        transport.set(Self.subscriptionsKey, (200, StudioAnswers.list([StudioAnswers.fieldBookFollowed])))
        let wait = whileReadingTheList ? transport.delay(Self.subscriptionsKey) : fetcher.delayNext("https://fieldbook.example/blyg/blyg.json")
        let keeping = Task { try await model.disconnectKeepingFollows(Fixtures.origin) }
        await until { wait.wasReached }
        if byANewToken { try await model.connect(Fixtures.origin, token: "newer") } else { model.setReadingFrom(Fixtures.elsewhereOrigin) }
        wait.release()
        await #expect(throws: LibraryModel.connectionChanged) { _ = try await keeping.value }
        #expect(model.library.blygs.map(\.origin) == [Fixtures.origin, Fixtures.elsewhereOrigin])
        #expect(model.isConnected(Fixtures.origin))
    }

    /// Several are looked up at once: the device's list comes out in Studio's order, and so do those it couldn't follow.
    @Test(arguments: 0..<4) func keepingTheSameBlygsKeepsTheStudiosOrder(seed: UInt64) async throws {
        let hosts = (0..<12).map { [3, 8].contains($0) ? "empty\($0).example" : "b\($0).example" }
        let list = hosts.map { #"{"id":"\#($0)","kind":"blyg","origin":"https://\#($0)/","title":"\#($0)","hopperFeedUrl":null}"# }
        let fetcher = ListedBlygs(seed: seed)
        let (model, _) = try await studio(manage: true, answers: [Self.subscriptionsKey: (200, StudioAnswers.list(list))], fetcher: fetcher)
        var steps: [Int] = []
        let missed = try await model.disconnectKeepingFollows(Fixtures.origin) { done, _ in steps.append(done) }
        #expect(missed.map(\.name) == ["empty3.example", "empty8.example"])
        #expect(model.library.blygs.map { $0.origin.host() } == ["sample.example"] + hosts.filter { $0.hasPrefix("b") })
        #expect(steps == Array(0...12))
        #expect(fetcher.mostHostsAtOnce > 1)
    }

    /// The connection ends with several lookups out: none of their answers is followed, and no more addresses are asked.
    @Test func keepingTheSameBlygsStopsWithSeveralUnderWay() async throws {
        let list = (0..<12).map { #"{"id":"s\#($0)","kind":"blyg","origin":"https://b\#($0).example/","title":"b\#($0)","hopperFeedUrl":null}"# }
        let fetcher = ListedBlygs(seed: nil)
        let (model, _) = try await studio(manage: true, answers: [Self.subscriptionsKey: (200, StudioAnswers.list(list))], fetcher: fetcher)
        let gates = (0..<12).map { fetcher.hang("b\($0).example") }
        func looked() -> Int { fetcher.asked.count { $0.contains("//b") } }
        let keeping = Task { try await model.disconnectKeepingFollows(Fixtures.origin) }
        await until { looked() == LibraryModel.followsAtOnce }
        try await model.connect(Fixtures.origin, token: "newer")
        gates.forEach { $0.release() }
        await #expect(throws: LibraryModel.connectionChanged) { _ = try await keeping.value }
        #expect(model.library.blygs.map(\.origin) == [Fixtures.origin])
        #expect(model.isConnected(Fixtures.origin))
        #expect(looked() == LibraryModel.followsAtOnce)
    }

    /// A Studio connected while this device's own list is being added to changes nothing about that: the rest are followed
    /// here, and it's the Studio that fetches from then on.
    @Test func aBlogrollGoesOnWhenAStudioIsConnected() async throws {
        let fetcher = ListedBlygs(seed: nil)
        let model = model(FakeTransport(Self.answers(manage: true)), fetcher: fetcher)
        try await model.add("sample.example")
        let gates = (0..<12).map { fetcher.hang("b\($0).example") }
        let plan = LibraryModel.BlogrollPlan(toFollow: (0..<12).map { .init(title: nil, feed: URL(string: "https://b\($0).example/feed.xml")!) })
        let following = Task { await model.followBlogroll(plan, of: Fixtures.origin) }
        await until { fetcher.asked.contains { $0.contains("//b0") } }
        try await connect(model)
        gates.forEach { $0.release() }
        #expect(await following.value == .init(added: 12))
        #expect(model.library.blygs.dropFirst().map { $0.origin.host() } == (0..<12).map { "b\($0).example" })
        #expect(!fetcher.asked.contains { $0.contains("//b") && $0.contains("index.json") })
    }

    @Test func aStudioWhoseListCantBeReadStaysConnected() async throws {
        let (model, _) = try await studio(manage: true, answers: [Self.subscriptionsKey: (503, #"{"code":"unavailable","message":"Try again later"}"#)])
        await #expect(throws: StudioError.self) { _ = try await model.disconnectKeepingFollows(Fixtures.origin) }
        #expect(model.readsFromStudio && model.isConnected(Fixtures.origin))
    }

    /// The page of a connected blyg warns when its token can't post. The boxes can change in Studio, or with a new token.
    @Test func whatATokenCanPostIsKnownAnewWithEachAnswerFromItsStudio() async throws {
        let (model, transport) = try await studio(manage: true)
        #expect(await model.postingAccess(postingFrom: Fixtures.origin)?.canDraft == true)
        transport.set(Self.capabilitiesKey, (200, StudioAnswers.capabilities(manage: true).replacingOccurrences(of: #""createItem","publishItem""#, with: #""getItem""#)))
        await model.refreshStudioAccess()
        #expect(model.blyg(Fixtures.origin)?.studioAccess?.canDraft == false)
        #expect(await model.postingAccess(postingFrom: Fixtures.origin)?.canDraft == false)
    }

    @Test func aTokenThatMerelyEndedIsNotADisconnection() async throws {
        let (model, transport) = try await studio(manage: true, token: studioToken(ends: .now.addingTimeInterval(-60)))
        for key in [Self.readingKey, Self.subscriptionsKey] { transport.set(key, (401, #"{"code":"unauthorized","message":"unauthorized"}"#)) }
        await model.refreshAll()
        #expect(model.isConnected(Fixtures.origin) && model.readsFromStudio)
        #expect(titles(model).count == 3) // the posts read before stay
        guard case .ended = model.studioNotice() else { Issue.record("expected the ended notice"); return }
    }
}

@MainActor @Suite("When a Studio token ends")
struct TokenEndTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let access = { (ends: Date?) in StudioAccess(canRead: true, canManage: true, tokenEnds: ends) }

    @Test(arguments: [(6.0, "none"), (5.0, "soon"), (1.0, "soon"), (-0.5, "ended")])
    func theWarningStartsFiveDaysBeforeTheEnd(days: Double, expected: String) {
        let notice = access(now.addingTimeInterval(days * 86_400)).notice(now: now)
        switch (notice, expected) {
        case (.none, "none"), (.endsSoon, "soon"), (.ended, "ended"): break
        default: Issue.record("\(days) days left gave \(notice)")
        }
        #expect(StudioAccess.warnDays == 5)
    }

    @Test func aTokenReadsItsEndDateFromItsOwnClaim() {
        let ends = Date(timeIntervalSince1970: 1_803_000_000)
        #expect(TokenClaims.expiry(of: studioToken(ends: ends)) == ends)
        #expect(TokenClaims.expiry(of: studioToken(ends: nil)) == nil)
        #expect(TokenClaims.expiry(of: "not a token") == nil)
    }
}

@Suite("Studio's token boxes and the follow list file")
struct StudioBoxesAndOPMLTests {
    @Test func theSevenBoxesAreInStudiosOrder() {
        #expect(StudioBoxes.all.map(\.scope) == ["owner:read", "owner:private", "owner:draft", "owner:publish", "owner:manage", "reading:state", "owner:editorial"])
        #expect(StudioBoxes.all.filter(\.everyday).map(\.scope) == ["owner:read", "owner:draft", "owner:publish", "owner:manage"])
        #expect(StudioBoxes.all.map(\.firstWords).prefix(3) == ["Read private drafts", "Read and change private items", "Create and edit drafts"])
    }

    @Test func aFollowListFileReadsBackAsTheSameBlygsAndFeeds() {
        let blyg = URL(string: "https://sample.example/")!
        let feed = URL(string: "https://oaknotes.example/feed.xml?format=rss")!
        let data = OPML.make(title: "Blyglet follows", entries: [.init(title: "Sample & <Co>", address: blyg, isFeed: false),
                                                                 .init(title: "Oak Notes", address: feed, isFeed: true)])
        let read = Blogroll.entries(in: data)
        #expect(read.map(\.feed) == [URL(string: "https://sample.example/feed.xml")!, feed])
        #expect(read.map(\.title) == ["Sample & <Co>", "Oak Notes"])
        #expect(read.first?.page == blyg)
    }
}
