import Foundation
import Testing
@testable import Blyg

/// A post's Responses section and the answered-post card under "Replying to". Intent: the feedback list of
/// 2026-12-01 ("show reply threads") and the approved reply-threads plan: saved replies of followed blygs, oldest
/// first, withdrawn ones left out, nothing fetched.
@Suite("Responses to a post") @MainActor
struct ResponsesTests {
    private let post = (origin: Fixtures.elsewhereOrigin, id: Fixtures.elsewherePost)

    private func model(following origins: [String], fetcher: FakeFetcher = .sample()) async throws -> LibraryModel {
        let model = LibraryModel(inMemoryWith: fetcher)
        for origin in origins { try await model.add(origin) }
        return model
    }

    private func entry(_ model: LibraryModel) throws -> TimelineEntry {
        let blyg = try #require(model.blyg(post.origin))
        let document = try #require(blyg.items[post.id]?.document)
        return TimelineEntry(blyg: blyg, document: document, sortDate: Fixtures.now)
    }

    @Test func aSavedReplyFromAFollowedBlygIsListedAndFetchesNothing() async throws {
        let fetcher = FakeFetcher.sample()
        let model = try await model(following: ["https://elsewhere.example/blyg/", "https://replies.example/"], fetcher: fetcher)
        let before = fetcher.requestCount
        let list = await model.savedResponses(to: try entry(model))
        #expect(list.map(\.itemID) == [Fixtures.reply])
        #expect(list.first?.blygTitle == model.blyg(Fixtures.repliesOrigin)?.title)
        #expect(list.first?.author == "Rae Reply")
        #expect(list.first?.excerpt == "And you can see where it ends.")
        #expect(list.first?.link.absoluteString == "https://replies.example/t/\(Fixtures.reply)/")
        #expect(fetcher.requestCount == before)
    }

    @Test func noReplyIsListedWhenItsBlygIsNotFollowed() async throws {
        let model = try await model(following: ["https://elsewhere.example/blyg/"])
        #expect(await model.savedResponses(to: try entry(model)).isEmpty)
    }

    @Test func repliesAreOldestFirstAndWithdrawnOnesAreLeftOut() throws {
        let replies = try savedReplies()
        var blyg = replies
        let first = try #require(blyg.items[Fixtures.reply])
        func copy(_ id: String, created: String, withdrawn: Bool = false) -> SavedItem {
            var item = first
            item.id = id
            var document = item.document!
            document.id = id
            document.created = created
            item.document = document
            if withdrawn { item.kind = ItemKind.withdrawn.rawValue; item.document = nil }
            return item
        }
        blyg.items["a-earlier"] = copy("a-earlier", created: "2026-11-18T08:00:00Z")
        blyg.items["z-later"] = copy("z-later", created: "2026-11-25T08:00:00Z")
        blyg.items["gone"] = copy("gone", created: "2026-11-19T00:00:00Z", withdrawn: true)
        let list = Responses.saved(toOrigin: post.origin, id: post.id, in: [blyg])
        #expect(list.map(\.itemID) == ["a-earlier", Fixtures.reply, "z-later"])
    }

    @Test func theOriginIsMatchedAsTheAppSpellsAddresses() throws {
        let blyg = try savedReplies()
        let spelled = URL(string: "https://Elsewhere.example/blyg")!
        #expect(Responses.saved(toOrigin: spelled, id: post.id, in: [blyg]).count == 1)
        #expect(Responses.saved(toOrigin: post.origin, id: "another-post", in: [blyg]).isEmpty)
        #expect(Responses.saved(toOrigin: URL(string: "https://elsewhere.example/other/")!, id: post.id, in: [blyg]).isEmpty)
    }

    @Test func thePageListsResponsesAboveTheVersionsAsEscapedText() throws {
        let reply = Response(origin: Fixtures.repliesOrigin, itemID: "r1", link: URL(string: "https://replies.example/t/r1/")!,
                             blygTitle: "Reply Notes", author: "Rae <b>", created: Fixtures.now, excerpt: "<script>x</script> yes")
        let html = PostPage.responseList([reply])
        #expect(html.contains("Responses"))
        #expect(html.contains("href=\"#\(PostPage.responseAnchor)0\""))
        #expect(html.contains("Rae &lt;b&gt;") && html.contains("&lt;script&gt;x&lt;/script&gt; yes"))
        #expect(!html.contains("<script>"))
        #expect(PostPage.responseList([]).isEmpty)
    }

    @Test func withNeitherASavedNorAFetchedPostOnlyTheReplyingToLineShows() throws {
        let reply = try decode(ItemDocument.self, Fixtures.replyDocument)
        let page = PostPage.html(for: TimelineEntry(origin: Fixtures.repliesOrigin, blygTitle: "Reply Notes", document: reply,
                                                   sortDate: Fixtures.now, excerpt: "", imageURL: nil),
                                 pageURL: nil, theme: Theme(appearance: .system))
        #expect(page.contains("Replying to"))
        #expect(!page.contains("class=\"cited\""))
    }

    // MARK: Studio's checked replies (thread_source "studio-and-followed")

    /// `GET /mentions?direction=inbound` as Studio 5.14's openapi.json describes it (members trimmed to the ones named
    /// there; not recorded from the sandbox). Four receipts: a verified reply, a hidden one, a failed one, and a link.
    private func mentions(source: String = "https://replies.example/", id: String = Fixtures.reply, leading: [(String, String)] = [], next: String? = nil) -> String {
        func receipt(_ n: Int, relation: String, status: String, hidden: Bool, source: String, id: String) -> String {
            """
            {"id":"m\(n)","source":"\(source)items/\(id).json","target":"https://elsewhere.example/blyg/f/\(Fixtures.elsewherePost)/",\
            "targetItemId":"\(Fixtures.elsewherePost)","status":"\(status)","relation":"\(relation)","sourceOrigin":"\(source)",\
            "sourceId":"\(id)","sourceKind":"thread","sourceVersion":1,"sourcePage":"\(source)t/\(id)/","firstSeen":"2026-11-19T12:01:00Z",\
            "lastSeen":"2026-11-19T12:01:00Z","verifiedAt":"2026-11-19T12:01:05Z","attempts":1,"error":null,"hidden":\(hidden),\
            "sourceAuthor":{"name":"Rae Reply"}}
            """
        }
        let earlier = leading.enumerated().map { receipt(10 + $0.offset, relation: "stub", status: "verified", hidden: false, source: $0.element.0, id: $0.element.1) }
        let items = earlier + [receipt(1, relation: "stub", status: "verified", hidden: false, source: source, id: id),
                     receipt(2, relation: "stub", status: "verified", hidden: true, source: "https://hidden.example/", id: "h1"),
                     receipt(3, relation: "stub", status: "failed", hidden: false, source: "https://failed.example/", id: "f1"),
                     receipt(4, relation: "link", status: "verified", hidden: false, source: "https://links.example/", id: "l1")]
        return #"{"items":[\#(items.joined(separator: ","))],"page":{"limit":100,"nextCursor":\#(next.map { "\"\($0)\"" } ?? "null")},"direction":"inbound"}"#
    }

    private var mentionsKey: String {
        "GET https://elsewhere.example/blyg/api/mentions?direction=inbound&targetItemId=\(Fixtures.elsewherePost)&limit=100"
    }

    private func connectedElsewhere(mentions answer: (Int, String), fetcher: FakeFetcher = .sample()) async throws -> (LibraryModel, FakeTransport) {
        let transport = FakeTransport([
            "GET https://elsewhere.example/blyg/api/capabilities": (200, SandboxResponses.capabilities.replacingOccurrences(of: "blyg-sandbox.exe.xyz", with: "elsewhere.example/blyg")),
            mentionsKey: answer,
        ])
        let model = LibraryModel(store: nil, fetcher: fetcher, tokens: MemoryTokenStore(), transport: transport)
        try await model.add("https://elsewhere.example/blyg/")
        try await model.connect(Fixtures.elsewhereOrigin, token: "secret")
        return (model, transport)
    }

    @Test func aReplyFromABlygYouDoNotFollowComesFromYourStudioAndOpensInTheApp() async throws {
        let fetcher = FakeFetcher.sample()
        let (model, transport) = try await connectedElsewhere(mentions: (200, mentions()), fetcher: fetcher)
        let entry = try entry(model)
        let list = await model.responses(to: entry).replies
        #expect(list.map(\.itemID) == [Fixtures.reply], "hidden, failed and link receipts are not replies")
        #expect(list.first?.excerpt == "And you can see where it ends.")
        let request = try #require(transport.sent.last)
        #expect(request.url?.absoluteString == String(mentionsKey.dropFirst(4)))
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer secret")
        #expect(fetcher.requested.contains("https://replies.example/items/\(Fixtures.reply).json"))
        #expect(!fetcher.requested.contains { ["hidden.example", "failed.example", "links.example"].contains(where: $0.contains) },
                "a hidden, unverified or link receipt costs no fetch")

        let link = try #require(list.first?.link)
        let row = try #require(list.first)
        let opened = try #require(model.entry(for: row, of: entry))
        #expect(opened.document.id == Fixtures.reply && opened.origin == Fixtures.repliesOrigin)
        #expect(link.absoluteString == "https://replies.example/t/\(Fixtures.reply)/")
    }

    @Test func aFollowedRepliersSavedCopyIsUsedAndFetchesNothingMore() async throws {
        let fetcher = FakeFetcher.sample()
        let (model, _) = try await connectedElsewhere(mentions: (200, mentions()), fetcher: fetcher)
        try await model.add("https://replies.example/")
        let before = fetcher.requestCount
        let entry = try entry(model)
        let list = await model.responses(to: entry).replies
        #expect(list.map(\.itemID) == [Fixtures.reply], "listed once, not twice")
        #expect(fetcher.requestCount == before)
        let row = try #require(list.first)
        #expect(model.entry(for: row, of: entry)?.origin == Fixtures.repliesOrigin, "opens the saved copy")
    }

    @Test func aReceiptWhoseItemDoesNotNameThePostIsNotShown() async throws {
        // Studio says "replies.example/<id>" replied, but that item answers another post: believe the item, not the receipt.
        let (model, _) = try await connectedElsewhere(mentions: (200, mentions(id: Fixtures.fragmentPlain)))
        #expect(await model.responses(to: try entry(model)).replies.isEmpty)
    }

    @Test func whenYourStudioCannotBeReadTheSavedRepliesStandAlone() async throws {
        let (model, _) = try await connectedElsewhere(mentions: (500, #"{"code":"boom","message":"boom"}"#))
        try await model.add("https://replies.example/")
        let result = await model.responses(to: try entry(model))
        #expect(result.replies.map(\.itemID) == [Fixtures.reply])
        #expect(!result.hasMore)
    }

    @Test func aPostOnABlygYouAreNotConnectedToAsksNoStudio() async throws {
        let transport = FakeTransport([:])
        let model = LibraryModel(store: nil, fetcher: FakeFetcher.sample(), tokens: MemoryTokenStore(), transport: transport)
        try await model.add("https://elsewhere.example/blyg/")
        #expect(await model.responses(to: try entry(model)).replies.isEmpty)
        #expect(transport.sent.isEmpty)
    }

    @Test func checkedRepliesBeyondTheFirstBatchWaitForShowMore() async throws {
        // One unreadable receipt ahead of the real reply, with a batch of one: the reply is the second candidate.
        let (model, _) = try await connectedElsewhere(mentions: (200, mentions(leading: [("https://gone.example/", "g1")])))
        let entry = try entry(model)
        let first = await model.responses(to: entry, limit: 1)
        #expect(first.replies.isEmpty && first.hasMore)
        let control = PostPage.responseList(first.replies, more: first.hasMore)
        #expect(control.contains("href=\"#\(PostPage.showMoreAnchor)\"") && !control.contains("class=\"card\""), "an empty batch still offers Show more")
        let all = await model.responses(to: entry, limit: 2)
        #expect(all.replies.map(\.itemID) == [Fixtures.reply] && !all.hasMore)
    }

    @Test func aCursorThatRepeatsEndsTheWalkAfterTwoRequests() async throws {
        let (model, transport) = try await connectedElsewhere(mentions: (200, mentions(next: "c1")))
        transport.set(mentionsKey + "&cursor=c1", (200, mentions(next: "c1")))
        let replies = await model.responses(to: try entry(model)).replies
        #expect(replies.map(\.itemID) == [Fixtures.reply], "the same receipt on both pages shows once")
        #expect(transport.keys.filter { $0.contains("/mentions") }.count == 2)
    }

    @Test func theResponsesComeAboveTheVersionsAndThePermalink() throws {
        var reply = try decode(ItemDocument.self, Fixtures.replyDocument)
        reply.version = 2
        let row = Response(origin: Fixtures.repliesOrigin, itemID: "r1", link: URL(string: "https://replies.example/t/r1/")!,
                           blygTitle: "Reply Notes", author: nil, created: Fixtures.now, excerpt: "kept")
        let page = PostPage.html(for: TimelineEntry(origin: Fixtures.elsewhereOrigin, blygTitle: "Notes", document: reply,
                                                   sortDate: Fixtures.now, excerpt: "", imageURL: nil),
                                 pageURL: URL(string: "https://elsewhere.example/blyg/t/x/"), theme: Theme(appearance: .system), responses: [row])
        let responses = try #require(page.range(of: "aria-label=\"Responses\"")?.lowerBound)
        let versions = try #require(page.range(of: "aria-label=\"Versions\"")?.lowerBound)
        let address = try #require(page.range(of: "class=\"permalink\"")?.lowerBound)
        #expect(responses < versions && versions < address)
    }

    @Test func theAnsweredPostsOwnWordsSitDirectlyUnderTheReplyingToLink() async throws {
        let model = try await model(following: ["https://elsewhere.example/blyg/"])
        let reply = try decode(ItemDocument.self, Fixtures.replyDocument)
        let page = PostPage.html(for: TimelineEntry(origin: Fixtures.repliesOrigin, blygTitle: "Reply Notes", document: reply,
                                                   sortDate: Fixtures.now, excerpt: "", imageURL: nil),
                                 pageURL: nil, theme: Theme(appearance: .system), answered: model.answeredPost(for: reply))
        #expect(page.contains("</a></p><p class=\"cited\">Slow is a feature. A feed you can finish is a feed you can trust.</p>"))
    }

    @Test func twoRowsWithOneAddressHaveTheirOwnLinks() {
        let link = URL(string: "https://replies.example/t/same/")!
        func row(_ id: String) -> Response {
            Response(origin: Fixtures.repliesOrigin, itemID: id, link: link, blygTitle: "Reply Notes", author: nil, created: Fixtures.now, excerpt: id)
        }
        let html = PostPage.responseList([row("a"), row("b")])
        #expect(html.contains("href=\"#\(PostPage.responseAnchor)0\"") && html.contains("href=\"#\(PostPage.responseAnchor)1\""))
        #expect(!html.contains("replies.example/t/same"))
        #expect(PostPage.responseRow("\(PostPage.responseAnchor)1") == 1 && PostPage.responseRow("elsewhere") == nil)
    }

    @Test func aReplyIsOnlyOpenedUnderThePostItAnswers() async throws {
        let (model, _) = try await connectedElsewhere(mentions: (200, mentions()))
        try await model.add("https://replies.example/")
        let entry = try entry(model)
        let row = try #require(await model.responses(to: entry).replies.first)
        var otherDocument = entry.document
        otherDocument.id = "another-post"
        let other = TimelineEntry(origin: entry.origin, blygTitle: entry.blygTitle, document: otherDocument, sortDate: Fixtures.now, excerpt: "", imageURL: nil)
        #expect(model.entry(for: row, of: entry) != nil)
        #expect(model.entry(for: row, of: other) == nil, "its latest copy no longer names that post")
    }

    @Test func aReplyReadForOnePostIsNotOpenedUnderAnother() async throws {
        let (model, _) = try await connectedElsewhere(mentions: (200, mentions()))
        let entry = try entry(model)
        let row = try #require(await model.responses(to: entry).replies.first)
        var otherDocument = entry.document
        otherDocument.id = "another-post"
        let other = TimelineEntry(origin: entry.origin, blygTitle: entry.blygTitle, document: otherDocument, sortDate: Fixtures.now, excerpt: "", imageURL: nil)
        #expect(model.entry(for: row, of: entry) != nil)
        #expect(model.entry(for: row, of: other) == nil)
    }

    @Test func idsThatDifferOnlyInCaseAreDifferentReplies() async throws {
        let fetcher = FakeFetcher.sample()
        let (model, _) = try await connectedElsewhere(mentions: (200, mentions(leading: [("https://replies.example/", "Ab"), ("https://replies.example/", "aB")])), fetcher: fetcher)
        _ = await model.responses(to: try entry(model), limit: 5)
        #expect(fetcher.requested.contains("https://replies.example/items/Ab.json") && fetcher.requested.contains("https://replies.example/items/aB.json"))
    }

    @Test func showMoreResumesTheCursorWhereTheBudgetStopped() async throws {
        let (model, transport) = try await connectedElsewhere(mentions: (200, mentions(next: "c1")))
        for page in 1...20 {
            transport.set(mentionsKey + "&cursor=c\(page)", (200, mentions(next: page < 20 ? "c\(page + 1)" : nil)))
        }
        let entry = try entry(model)
        let first = await model.responses(to: entry)
        #expect(transport.keys.filter { $0.contains("/mentions") }.count == StudioClient.maxMentionPages)
        #expect(first.hasMore, "Studio has more pages than one load reads")
        let more = await model.responses(to: entry, limit: Responses.batch * 2)
        #expect(transport.keys.filter { $0.contains("/mentions") }.count == StudioClient.maxMentionPages + 1)
        #expect(transport.keys.filter { $0.hasSuffix("limit=100") }.count == 1, "the first page isn't read again")
        #expect(!more.hasMore)
    }

    private func savedReplies() throws -> SavedBlyg {
        let manifest = try decode(Manifest.self, Fixtures.repliesManifest)
        let document = try decode(ItemDocument.self, Fixtures.replyDocument)
        var blyg = SavedBlyg(origin: Fixtures.repliesOrigin, manifest: manifest, addedAt: Fixtures.now)
        blyg.items[Fixtures.reply] = SavedItem(id: Fixtures.reply, kind: "thread", version: 1, versionSeenAt: Fixtures.now, document: document)
        return blyg
    }
}
