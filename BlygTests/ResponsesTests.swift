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
        #expect(html.contains("href=\"https://replies.example/t/r1/\""))
        #expect(html.contains("Rae &lt;b&gt;") && html.contains("&lt;script&gt;x&lt;/script&gt; yes"))
        #expect(!html.contains("<script>"))
        #expect(PostPage.responseList([]).isEmpty)
    }

    @Test func aReplyShowsTheAnsweredPostsOpeningWordsUnderReplyingTo() async throws {
        let model = try await model(following: ["https://elsewhere.example/blyg/"])
        let reply = try decode(ItemDocument.self, Fixtures.replyDocument)
        let answered = try #require(model.answeredPost(for: reply))
        let page = PostPage.html(for: TimelineEntry(origin: Fixtures.repliesOrigin, blygTitle: "Reply Notes", document: reply,
                                                   sortDate: Fixtures.now, excerpt: "", imageURL: nil),
                                 pageURL: nil, theme: Theme(appearance: .system), answered: answered)
        #expect(page.contains("<p class=\"cited\">\(HTMLText.escape(String(answered.excerpt.prefix(240))))</p>"))
        #expect(!answered.excerpt.isEmpty)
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
    private func mentions(source: String = "https://replies.example/", id: String = Fixtures.reply) -> String {
        func receipt(_ n: Int, relation: String, status: String, hidden: Bool, source: String, id: String) -> String {
            """
            {"id":"m\(n)","source":"\(source)items/\(id).json","target":"https://elsewhere.example/blyg/f/\(Fixtures.elsewherePost)/",\
            "targetItemId":"\(Fixtures.elsewherePost)","status":"\(status)","relation":"\(relation)","sourceOrigin":"\(source)",\
            "sourceId":"\(id)","sourceKind":"thread","sourceVersion":1,"sourcePage":"\(source)t/\(id)/","firstSeen":"2026-11-19T12:01:00Z",\
            "lastSeen":"2026-11-19T12:01:00Z","verifiedAt":"2026-11-19T12:01:05Z","attempts":1,"error":null,"hidden":\(hidden),\
            "sourceAuthor":{"name":"Rae Reply"}}
            """
        }
        let items = [receipt(1, relation: "stub", status: "verified", hidden: false, source: source, id: id),
                     receipt(2, relation: "stub", status: "verified", hidden: true, source: "https://hidden.example/", id: "h1"),
                     receipt(3, relation: "stub", status: "failed", hidden: false, source: "https://failed.example/", id: "f1"),
                     receipt(4, relation: "link", status: "verified", hidden: false, source: "https://links.example/", id: "l1")]
        return #"{"items":[\#(items.joined(separator: ","))],"page":{"limit":100,"nextCursor":null},"direction":"inbound"}"#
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
        let list = await model.responses(to: entry, saved: await model.savedResponses(to: entry))
        #expect(list.map(\.itemID) == [Fixtures.reply], "hidden, failed and link receipts are not replies")
        #expect(list.first?.excerpt == "And you can see where it ends.")
        let request = try #require(transport.sent.last)
        #expect(request.url?.absoluteString == String(mentionsKey.dropFirst(4)))
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer secret")
        #expect(fetcher.requested.contains("https://replies.example/items/\(Fixtures.reply).json"))
        #expect(!fetcher.requested.contains { ["hidden.example", "failed.example", "links.example"].contains(where: $0.contains) },
                "a hidden, unverified or link receipt costs no fetch")

        let link = try #require(list.first?.link)
        let opened = try #require(model.entry(forPage: link))
        #expect(opened.document.id == Fixtures.reply && opened.origin == Fixtures.repliesOrigin)
    }

    @Test func aFollowedRepliersSavedCopyIsUsedAndFetchesNothingMore() async throws {
        let fetcher = FakeFetcher.sample()
        let (model, _) = try await connectedElsewhere(mentions: (200, mentions()), fetcher: fetcher)
        try await model.add("https://replies.example/")
        let before = fetcher.requestCount
        let entry = try entry(model)
        let list = await model.responses(to: entry, saved: await model.savedResponses(to: entry))
        #expect(list.map(\.itemID) == [Fixtures.reply], "listed once, not twice")
        #expect(fetcher.requestCount == before)
    }

    @Test func aReceiptWhoseItemDoesNotNameThePostIsNotShown() async throws {
        // Studio says "replies.example/<id>" replied, but that item answers another post: believe the item, not the receipt.
        let (model, _) = try await connectedElsewhere(mentions: (200, mentions(id: Fixtures.fragmentPlain)))
        let list = await model.responses(to: try entry(model), saved: [])
        #expect(list.isEmpty)
    }

    @Test func whenYourStudioCannotBeReadTheSavedRepliesStandAlone() async throws {
        let (model, _) = try await connectedElsewhere(mentions: (500, #"{"code":"boom","message":"boom"}"#))
        let saved = [Response(origin: Fixtures.repliesOrigin, itemID: "r", link: URL(string: "https://replies.example/t/r/")!,
                              blygTitle: "Reply Notes", author: nil, created: Fixtures.now, excerpt: "kept")]
        #expect(await model.responses(to: try entry(model), saved: saved) == saved)
    }

    @Test func aPostOnABlygYouAreNotConnectedToAsksNoStudio() async throws {
        let transport = FakeTransport([:])
        let model = LibraryModel(store: nil, fetcher: FakeFetcher.sample(), tokens: MemoryTokenStore(), transport: transport)
        try await model.add("https://elsewhere.example/blyg/")
        #expect(await model.responses(to: try entry(model), saved: []).isEmpty)
        #expect(transport.sent.isEmpty)
    }

    private func savedReplies() throws -> SavedBlyg {
        let manifest = try decode(Manifest.self, Fixtures.repliesManifest)
        let document = try decode(ItemDocument.self, Fixtures.replyDocument)
        var blyg = SavedBlyg(origin: Fixtures.repliesOrigin, manifest: manifest, addedAt: Fixtures.now)
        blyg.items[Fixtures.reply] = SavedItem(id: Fixtures.reply, kind: "thread", version: 1, versionSeenAt: Fixtures.now, document: document)
        return blyg
    }
}
