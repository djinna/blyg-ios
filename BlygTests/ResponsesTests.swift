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

    private func savedReplies() throws -> SavedBlyg {
        let manifest = try decode(Manifest.self, Fixtures.repliesManifest)
        let document = try decode(ItemDocument.self, Fixtures.replyDocument)
        var blyg = SavedBlyg(origin: Fixtures.repliesOrigin, manifest: manifest, addedAt: Fixtures.now)
        blyg.items[Fixtures.reply] = SavedItem(id: Fixtures.reply, kind: "thread", version: 1, versionSeenAt: Fixtures.now, document: document)
        return blyg
    }
}
