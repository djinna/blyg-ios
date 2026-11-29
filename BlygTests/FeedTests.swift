import Foundation
import Testing
@testable import Blyg

/// Plain RSS and Atom feeds, the spec's legacy L0 subscription (§12.1 step 6, §13.6): a summary and a link per entry.
@MainActor struct FeedTests {
    static let base = URL(string: "https://feeds.example/feed.xml")!

    // MARK: Reading a feed

    @Test func rss2EntriesAreReadByNamespaceWithTheirDates() throws {
        let feed = try #require(FeedParser.parse(Data(Fixtures.plainFeed.utf8), base: Self.base))
        #expect(feed.title == "Field Notes")
        #expect(feed.site?.absoluteString == "https://feeds.example/")
        #expect(feed.entries.count == 2)
        let first = feed.entries[0]
        #expect(first.guid == "fieldnotes-102")
        // The item's own <link>, not the channel's <atom:link rel="self">.
        #expect(first.link?.absoluteString == "https://feeds.example/2026/11/pressing-flowers")
        #expect(first.title == "Notes on pressing flowers")
        #expect(first.date == BlygDate.parse("2026-11-19T15:30:00Z"))
        #expect(HTMLText.plainText(from: first.summaryHTML ?? "") == "Two weeks under a dictionary is about right for most petals.\nFerns take longer.")
        // CDATA, and a numeric zone.
        #expect(feed.entries[1].date == BlygDate.parse("2026-11-17T08:05:00Z"))
        #expect(HTMLText.plainText(from: feed.entries[1].summaryHTML ?? "") == "Herons, two of them, and a lock keeper who knew their names.")
    }

    @Test func atomEntriesTakeTheirAlternateLinkAndContent() throws {
        let atom = """
        <?xml version="1.0" encoding="utf-8"?>
        <feed xmlns="http://www.w3.org/2005/Atom"><title type="text">A &amp; B</title>
        <link rel="self" href="https://atom.example/atom.xml"/><link href="https://atom.example/"/>
        <entry><id>tag:atom.example,2026:1</id><title type="html">Fish &amp;amp; chips</title>
        <link rel="replies" href="https://atom.example/1#comments"/><link rel="alternate" href="/posts/1"/>
        <published>2026-11-19T10:00:00+01:00</published><updated>2026-11-20T10:00:00Z</updated>
        <summary>Short.</summary>
        <content type="xhtml"><div xmlns="http://www.w3.org/1999/xhtml"><p>One &lt;two&gt;.</p><p>Three.</p></div></content></entry>
        <entry><id>tag:atom.example,2026:2</id><title>Plain &lt;b&gt;text&lt;/b&gt;</title><link href="https://atom.example/posts/2"/>
        <updated>2026-11-18T09:00:00.250Z</updated><summary type="html">&lt;p&gt;Only a summary.&lt;/p&gt;</summary></entry>
        </feed>
        """
        let feed = try #require(FeedParser.parse(Data(atom.utf8), base: URL(string: "https://atom.example/atom.xml")!))
        #expect(feed.title == "A & B")
        #expect(feed.site?.absoluteString == "https://atom.example/")
        let first = feed.entries[0]
        #expect(first.guid == "tag:atom.example,2026:1")
        #expect(first.link?.absoluteString == "https://atom.example/posts/1") // alternate, resolved; not replies
        #expect(first.title == "Fish & chips")
        #expect(first.date == BlygDate.parse("2026-11-19T09:00:00Z")) // published, with its offset
        // Content before summary, as Studio reads it; inline XHTML is read as its text, paragraph by paragraph.
        #expect(HTMLText.plainText(from: first.summaryHTML ?? "") == "One <two>.\nThree.")
        // Atom's default type is text: angle brackets in it are text, not tags.
        #expect(feed.entries[1].title == "Plain <b>text</b>")
        #expect(feed.entries[1].date == BlygDate.parse("2026-11-18T09:00:00.250Z"))
        #expect(HTMLText.plainText(from: feed.entries[1].summaryHTML ?? "") == "Only a summary.")
    }

    @Test func rss1AndOtherDateSpellingsAreRead() throws {
        let rdf = """
        <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#" xmlns="http://purl.org/rss/1.0/" xmlns:dc="http://purl.org/dc/elements/1.1/">
        <channel rdf:about="https://rdf.example/"><title>RDF</title><link>https://rdf.example/</link></channel>
        <item rdf:about="https://rdf.example/a"><title>A</title><link>https://rdf.example/a</link><dc:date>2026-11-19T10:00:00Z</dc:date></item>
        </rdf:RDF>
        """
        let feed = try #require(FeedParser.parse(Data(rdf.utf8), base: URL(string: "https://rdf.example/index.rdf")!))
        #expect(feed.title == "RDF")
        #expect(feed.entries.map(\.guid) == ["https://rdf.example/a"])
        #expect(feed.entries.first?.date == BlygDate.parse("2026-11-19T10:00:00Z"))
        // RFC 822 without the weekday, without seconds, and with a named zone.
        #expect(FeedDate.parse("19 Nov 2026 15:30:00 GMT") == BlygDate.parse("2026-11-19T15:30:00Z"))
        #expect(FeedDate.parse("Thu, 19 Nov 2026 15:30 +0000") == BlygDate.parse("2026-11-19T15:30:00Z"))
        #expect(FeedDate.parse("Thu, 19 Nov 2026 10:30:00 EST") == BlygDate.parse("2026-11-19T15:30:00Z"))
        #expect(FeedDate.parse("Thu, 5 Nov 2026 10:30:00 -0500") == BlygDate.parse("2026-11-05T15:30:00Z"))
        #expect(FeedDate.parse("sometime") == nil)
    }

    @Test func whatIsntAWellFormedFeedIsNone() {
        #expect(FeedParser.parse(Data("<html><head><title>Hi</title></head><body></body></html>".utf8), base: Self.base) == nil)
        #expect(FeedParser.parse(Data(Fixtures.manifest.utf8), base: Self.base) == nil)
        #expect(FeedParser.parse(Data(Fixtures.blogroll.utf8), base: Self.base) == nil)
        // Malformed, as Studio treats it: nothing is salvaged, not even the entries before the error.
        let broken = "<rss version=\"2.0\"><channel><item><guid>a</guid></item><item><title>Fish & chips</title></item></channel></rss>"
        #expect(FeedParser.parse(Data(broken.utf8), base: Self.base) == nil)
    }

    @Test func entriesWithoutAGuidOrLinkAreSkippedAndABigFeedIsCut() throws {
        let odd = """
        <rss version="2.0"><channel><title>Odd</title>
        <item><title>No id at all</title></item>
        <item><guid isPermaLink="true">https://odd.example/p</guid><title>Link from guid</title></item>
        <item><link>javascript:alert(1)</link><guid>x</guid></item></channel></rss>
        """
        let feed = try #require(FeedParser.parse(Data(odd.utf8), base: Self.base))
        #expect(feed.entries.map(\.guid) == ["https://odd.example/p", "x"])
        #expect(feed.entries[0].link?.absoluteString == "https://odd.example/p")
        #expect(feed.entries[1].link == nil) // not a web address
        let items = (0..<300).map { "<item><guid>g\($0)</guid></item>" }.joined()
        let big = try #require(FeedParser.parse(Data("<rss version=\"2.0\"><channel>\(items)</channel></rss>".utf8), base: Self.base))
        #expect(big.entries.count == FeedParser.maxEntries) // stopping at the cap isn't a malformed feed
    }

    // MARK: Entries as items

    @Test func anEntryIsItsTitleLinkedThenItsSummaryAsEscapedText() throws {
        let entry = ParsedFeed.Entry(guid: "g", link: URL(string: "https://feeds.example/a?b=1&c=2"), title: "Tom & <Jerry>",
                                     summaryHTML: "<p>One <script>alert(1)</script>two.</p><p>" + String(repeating: "x", count: 3_000) + "</p>")
        let html = FeedEntries.contentHTML(for: entry)
        #expect(html.hasPrefix(#"<p><a href="https://feeds.example/a?b=1&amp;c=2">Tom &amp; &lt;Jerry&gt;</a></p>"#))
        #expect(html.contains("<p>One two.</p>"))
        #expect(!html.contains("<script"))
        #expect(HTMLText.plainText(from: html).count < FeedEntries.summaryLimit + 100)
        // The id is Studio's form, never a valid blyg id (26 characters of Crockford base32).
        let id = FeedEntries.syntheticID(feed: Self.base, key: "g")
        #expect(id.hasPrefix("l0-") && id.count == 35)
        #expect(id == FeedEntries.syntheticID(feed: Self.base, key: "g"))
        #expect(id != FeedEntries.syntheticID(feed: URL(string: "https://other.example/feed.xml")!, key: "g"))
    }

    @Test func aChangedEntryIsALocalEditAndOneThatLeftTheFeedIsKept() throws {
        var blyg = SavedBlyg(origin: Self.base, manifest: Manifest(blyg: ""), addedAt: .distantPast, feed: FeedSource())
        let feed = try #require(FeedParser.parse(Data(Fixtures.plainFeed.utf8), base: Self.base))
        let first = Date(timeIntervalSince1970: 1_000)
        FeedEntries.apply(feed, to: &blyg, now: first)
        #expect(blyg.manifest.title == "Field Notes")
        #expect(blyg.feed?.site?.absoluteString == "https://feeds.example/")
        #expect(blyg.items.count == 2)
        let id = FeedEntries.syntheticID(feed: Self.base, key: "fieldnotes-102")
        #expect(blyg.items[id]?.version == 1)
        #expect(blyg.items[id]?.document?.page == "https://feeds.example/2026/11/pressing-flowers")
        #expect(blyg.items[id]?.document?.updated == "2026-11-19T15:30:00Z")
        #expect(blyg.items[id]?.isShowable == true)

        // The same again: nothing changes, not even when it was seen.
        FeedEntries.apply(feed, to: &blyg, now: first.addingTimeInterval(60))
        #expect(blyg.items[id]?.version == 1)
        #expect(blyg.items[id]?.versionSeenAt == first)

        // Changed under the same guid, with the other entry gone from the feed.
        var edited = feed
        edited.entries = [feed.entries[0]]
        edited.entries[0].title = "Notes on pressing flowers, again"
        FeedEntries.apply(edited, to: &blyg, now: first.addingTimeInterval(120))
        #expect(blyg.items[id]?.version == 2)
        #expect(blyg.items[id]?.document?.created == "2026-11-19T15:30:00Z")
        #expect(blyg.items.count == 2) // a feed is a window: what scrolled out of it is kept
    }

    @Test func aSavedFeedStillLooksLikeABlygToAnOlderBuild() throws {
        var library = Library()
        library.blygs = [SavedBlyg(origin: Self.base, manifest: Manifest(blyg: "", title: "Field Notes"), addedAt: .distantPast,
                                   feed: FeedSource(site: URL(string: "https://feeds.example/")))]
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys] // as LibraryStore writes it
        let json = try #require(String(data: try encoder.encode(library), encoding: .utf8))
        // Version 1, and a manifest with its "blyg" key: what build 12 needs to read the file rather than set it aside.
        let object = try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        #expect(object["version"] as? Int == 1)
        let saved = try #require((object["blygs"] as? [[String: Any]])?.first)
        #expect((saved["manifest"] as? [String: Any])?["blyg"] as? String == "")
        // And a file without the field (any earlier build's) reads as blygs.
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let old = json.replacingOccurrences(of: #","feed":{"site":"https:\/\/feeds.example\/"}"#, with: "")
        #expect(old != json)
        #expect(try decoder.decode(Library.self, from: Data(old.utf8)).blygs.first?.feed == nil)
    }

    // MARK: Resolving

    @Test func aPlainFeedResolvesAsAFeedKnownByItsOwnAddress() async throws {
        let fetcher = FakeFetcher.sample()
        fetcher.set("https://feeds.example/feed.xml?format=rss", .init(body: Fixtures.plainFeed))
        let resolved = try await Resolver(fetcher: fetcher).resolve("feeds.example/feed.xml?format=rss#top")
        // Query kept, fragment dropped: unlike a blyg's origin, no slash is added either.
        #expect(resolved.origin.absoluteString == "https://feeds.example/feed.xml?format=rss")
        #expect(resolved.manifest.title == "Field Notes")
        #expect(resolved.feed?.parsed.entries.count == 2)
        #expect(fetcher.requestCount <= Resolver.maxFetches)
    }

    @Test func aBlygFoundAtAConventionalMountWinsOverAPlainFeed() async throws {
        let fetcher = FakeFetcher.sample()
        fetcher.set("https://both.example/news/feed.xml", .init(body: Fixtures.plainFeed))
        fetcher.set("https://both.example/blyg/blyg.json", .init(body: #"{"blyg":"0.4","title":"Both"}"#))
        let resolved = try await Resolver(fetcher: fetcher).resolve("https://both.example/news/feed.xml")
        #expect(resolved.feed == nil)
        #expect(resolved.origin.absoluteString == "https://both.example/blyg/")
    }

    @Test func aPageThatNamesItsFeedResolvesToTheFeed() async throws {
        let fetcher = FakeFetcher.sample()
        fetcher.set("https://site.example/", .init(body: """
            <html><head><link rel="stylesheet" href="/s.css"><link rel="alternate" type="application/rss+xml" title="RSS" href="/feed.xml"></head></html>
            """))
        fetcher.set("https://site.example/feed.xml", .init(body: Fixtures.plainFeed))
        let resolved = try await Resolver(fetcher: fetcher).resolve("site.example")
        #expect(resolved.origin.absoluteString == "https://site.example/feed.xml")
        #expect(resolved.feed != nil)
        #expect(fetcher.requestCount <= Resolver.maxFetches)
        // A blyg's own feed, which names its manifest, still resolves to the blyg.
        let blyg = try await Resolver(fetcher: fetcher).resolve("https://sample.example/feed.xml")
        #expect(blyg.feed == nil && blyg.origin == Fixtures.origin)
    }

    @Test func anHttpAddressThatFindsNothingSaysSo() {
        let tried = [URL(string: "http://old.example/blyg.json")!, URL(string: "http://old.example/feed")!]
        #expect(LibraryModel.describe(Resolver.Failure.notFound(tried: tried)).contains("only at https"))
        let mixed = tried + [URL(string: "https://old.example/blyg.json")!]
        #expect(LibraryModel.describe(Resolver.Failure.notFound(tried: mixed)).hasPrefix("No blyg or feed found there."))
    }

    // MARK: Following and refreshing

    @Test func aFollowedFeedShowsItsEntriesInTheFeedWithoutASecondFetch() async throws {
        let fetcher = FakeFetcher.sample()
        let model = LibraryModel(inMemoryWith: fetcher)
        let origin = try await model.add("https://feeds.example/feed.xml")
        #expect(origin == Fixtures.plainFeedURL)
        #expect(fetcher.requested.filter { $0 == Fixtures.plainFeedURL.absoluteString }.count == 1)
        let blyg = try #require(model.blyg(origin))
        #expect(blyg.isFeed)
        #expect(blyg.title == "Field Notes")
        #expect(blyg.postCount == 2)
        let rows = model.timeline.filter(\.isFeed)
        #expect(rows.map(\.feedLink?.absoluteString) == ["https://feeds.example/2026/11/pressing-flowers", "https://feeds.example/2026/11/canal-walk"])
        #expect(rows.first?.excerpt.hasPrefix("Notes on pressing flowers\nTwo weeks under a dictionary") == true)
        // A blyg's post isn't a feed entry, and opens in the app.
        try await model.add("sample.example")
        #expect(model.timeline.contains { !$0.isFeed && $0.feedLink == nil })
        // Refreshing it fetches the feed, off the main actor.
        await model.refresh(origin)
        #expect(model.blyg(origin)?.lastError == nil)
        #expect(!fetcher.askedOnMainThread)
    }

    @Test func refreshingAsksWhetherTheFeedHasChanged() async throws {
        let fetcher = ConditionalFetcher()
        let model = LibraryModel(inMemoryWith: fetcher)
        let origin = try await model.add("https://feeds.example/feed.xml")
        #expect(model.blyg(origin)?.feed?.etag == "\"v1\"")
        await model.refresh(origin)
        #expect(fetcher.conditionalHeaders == ["If-None-Match": "\"v1\"", "If-Modified-Since": "Thu, 19 Nov 2026 15:30:00 GMT"])
        #expect(model.blyg(origin)?.lastError == nil) // a 304 changes nothing
        #expect(model.blyg(origin)?.postCount == 2)

        fetcher.status = 404
        await model.refresh(origin)
        #expect(model.blyg(origin)?.lastError == "Its feed answered 404.")
        #expect(model.blyg(origin)?.postCount == 2) // a failed refresh changes nothing else
    }

    @Test func aFeedCantBeConnected() async throws {
        let model = LibraryModel(inMemoryWith: FakeFetcher.sample())
        let origin = try await model.add("https://feeds.example/feed.xml")
        await #expect(throws: LibraryModel.ConnectFailure.feed) { try await model.connect(origin, token: "anything") }
        #expect(!model.isConnected(origin))
    }

    @Test func aReplyToAFeedEntryNamesItsPageNeverItsLocalID() throws {
        let entry = TimelineEntry(origin: Self.base, blygTitle: "Field Notes",
                                  document: ItemDocument(id: "l0-0123456789abcdef0123456789abcdef", kind: "fragment", version: 2,
                                                         created: "2026-11-19T15:30:00Z", updated: "2026-11-19T15:30:00Z",
                                                         page: "https://feeds.example/2026/11/pressing-flowers", contentHTML: "<p>x</p>"),
                                  sortDate: .now, excerpt: "Notes on pressing flowers", imageURL: nil, isFeed: true)
        let link = try #require(entry.feedLink)
        let target = ReplyTarget(feedEntry: entry, page: link)
        let stub = target.stubOf(retrieved: Date(timeIntervalSince1970: 0))
        #expect(stub["url"] as? String == "https://feeds.example/2026/11/pressing-flowers")
        #expect(stub["origin"] == nil && stub["id"] == nil && stub["version"] == nil)
        let cited = try #require(stub["cited"] as? [String: Any])
        #expect(cited["source"] as? String == "Field Notes")
        #expect(cited["url"] as? String == "https://feeds.example/2026/11/pressing-flowers")
        // The request the composer sends: the local id appears nowhere in it (§13.6: never exported).
        let request = Requests.createItem(api: URL(string: "https://sample.example/api")!, token: "t", contentMd: "Hi", kind: "thread", stubOf: stub)
        let body = try #require(request.httpBody.flatMap { String(data: $0, encoding: .utf8) })
        #expect(!body.contains("l0-"))
        #expect(body.contains("pressing-flowers"))
    }
}

/// Serves the fixture feed with validators, and a 304 to a request that sends them back.
final class ConditionalFetcher: Fetching, @unchecked Sendable {
    private let lock = NSLock()
    private var headers: [String: String] = [:]
    private var answer = 200
    var conditionalHeaders: [String: String] { lock.withLock { headers } }
    var status: Int {
        get { lock.withLock { answer } }
        set { lock.withLock { answer = newValue } }
    }

    func get(_ url: URL) async throws -> FetchResult { try await get(url, headers: [:]) }

    func get(_ url: URL, headers: [String: String]) async throws -> FetchResult {
        guard url == Fixtures.plainFeedURL else { return FetchResult(data: Data(), finalURL: url, status: 404, contentType: nil) }
        let status = lock.withLock { () -> Int in
            if !headers.isEmpty { self.headers = headers }
            return answer
        }
        if status != 200 { return FetchResult(data: Data(), finalURL: url, status: status, contentType: nil) }
        if headers["If-None-Match"] == "\"v1\"" { return FetchResult(data: Data(), finalURL: url, status: 304, contentType: nil) }
        return FetchResult(data: Data(Fixtures.plainFeed.utf8), finalURL: url, status: 200, contentType: "application/rss+xml",
                           etag: "\"v1\"", lastModified: "Thu, 19 Nov 2026 15:30:00 GMT")
    }
}
