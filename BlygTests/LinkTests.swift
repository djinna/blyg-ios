import Foundation
import Testing
@testable import Blyg

/// Where the links out of a post go. Intent: the TestFlight reports of 2026-12-01 (Edit in Studio opened Studio's
/// home; "Replying to" opened a post's data as raw text).
@Suite("Links out of a post") @MainActor
struct LinkTests {
    @Test func studiosEditorIsThePostsOwnUnderTheBlygsMount() {
        let url = BlygURL.studioEditor(id: "3t3t3t3t3t3t3t3t3t3t3t3t3t", origin: URL(string: "https://host.example/blyg/")!)
        #expect(url.absoluteString == "https://host.example/blyg/studio/edit/3t3t3t3t3t3t3t3t3t3t3t3t3t")
    }

    @Test func aReplyCitingThePostsDataGoesToThePostsPage() async throws {
        let fetcher = FakeFetcher.sample()
        let model = LibraryModel(inMemoryWith: fetcher)
        let reply = try decode(ItemDocument.self, Fixtures.replyDocument)
        #expect(model.knownReplyPage(for: reply) == nil, "only the answered post's data can say")
        let page = await model.replyPage(for: reply)
        #expect(page?.absoluteString == "https://elsewhere.example/blyg/f/7e7e7e7e7e7e7e7e7e7e7e7e7e/")
        #expect(fetcher.requestCount == 2)
        #expect(model.knownReplyPage(for: reply) == page, "kept for the session")

        let entry = TimelineEntry(origin: Fixtures.repliesOrigin, blygTitle: "Reply Notes", document: reply,
                                  sortDate: Fixtures.now, excerpt: "", imageURL: nil)
        let html = PostPage.html(for: entry, pageURL: nil, theme: Theme(appearance: .system), replyPage: page)
        #expect(html.contains("Replying to <a href=\"https://elsewhere.example/blyg/f/7e7e7e7e7e7e7e7e7e7e7e7e7e/\">Elsewhere Journal</a>"))
    }

    /// A thread's page is `t/…`, which can't be told from its id.
    @Test func aReplyToAThreadGoesToTheThreadsPage() async throws {
        let model = LibraryModel(inMemoryWith: FakeFetcher.sample())
        let reply = try reply(#"{"origin":"https://sample.example/","id":"3t3t3t3t3t3t3t3t3t3t3t3t3t","version":1,"cited":{"source":"Sample Notes","url":"https://sample.example/items/3t3t3t3t3t3t3t3t3t3t3t3t3t.json","retrieved":"2026-11-19T12:00:00Z"}}"#)
        #expect(await model.replyPage(for: reply)?.absoluteString == "https://sample.example/t/3t3t3t3t3t3t3t3t3t3t3t3t3t/")
    }

    @Test func aReplyToASavedPostUsesItsPageWithoutFetching() async throws {
        let fetcher = FakeFetcher.sample()
        let model = LibraryModel(inMemoryWith: fetcher)
        try await model.add("https://elsewhere.example/blyg/")
        let before = fetcher.requestCount
        let reply = try decode(ItemDocument.self, Fixtures.replyDocument)
        #expect(model.knownReplyPage(for: reply)?.absoluteString == "https://elsewhere.example/blyg/f/7e7e7e7e7e7e7e7e7e7e7e7e7e/")
        _ = await model.replyPage(for: reply)
        #expect(fetcher.requestCount == before)
    }

    @Test func aCitedPageIsUsedAsItIs() async throws {
        let fetcher = FakeFetcher.sample()
        let model = LibraryModel(inMemoryWith: fetcher)
        let reply = try reply(#"{"origin":"https://elsewhere.example/blyg/","id":"7e7e7e7e7e7e7e7e7e7e7e7e7e","version":1,"cited":{"source":"Elsewhere Journal","url":"https://elsewhere.example/blyg/f/7e7e7e7e7e7e7e7e7e7e7e7e7e/","retrieved":"2026-11-19T12:00:00Z"}}"#)
        #expect(await model.replyPage(for: reply)?.absoluteString == "https://elsewhere.example/blyg/f/7e7e7e7e7e7e7e7e7e7e7e7e7e/")
        #expect(fetcher.requestCount == 0)
    }

    @Test(arguments: [
        #"{"origin":"https://nothing.example/blyg/","id":"7e7e7e7e7e7e7e7e7e7e7e7e7e","version":1,"cited":{"source":"Gone","url":"https://nothing.example/blyg/items/7e7e7e7e7e7e7e7e7e7e7e7e7e.json","retrieved":"2026-11-19T12:00:00Z"}}"#,
        #"{"origin":"https://nothing.example/blyg/","id":"7e7e7e7e7e7e7e7e7e7e7e7e7e","version":1}"#,
    ])
    func aReplyWhosePostCannotBeReadGoesToTheBlygsFrontPage(stub: String) async throws {
        let model = LibraryModel(inMemoryWith: FakeFetcher.sample())
        #expect(await model.replyPage(for: try reply(stub))?.absoluteString == "https://nothing.example/blyg/")
    }

    // A quote's "From" link guessed `f/{id}/` for a post this phone doesn't hold, which is nothing for a thread:
    // Studio serves a thread at `t/{id}/` (found while fixing those reports; checked on the sandbox blyg).

    private let quoted = LinkedPosts.Candidate(origin: Fixtures.elsewhereOrigin, id: Fixtures.elsewhereThread, href: nil)
    private let threadPage = "https://elsewhere.example/blyg/t/9t9t9t9t9t9t9t9t9t9t9t9t9t/"

    @Test func aQuoteFromABlygYouDontFollowGoesToThePageItsCitationNames() async throws {
        let fetcher = FakeFetcher.sample()
        let model = LibraryModel(inMemoryWith: fetcher)
        let quoting = try decode(ItemDocument.self, Fixtures.quotingDocument)
        let source = model.quoteSource(quoted, in: quoting, origin: Fixtures.repliesOrigin)
        #expect(source == .init(title: "elsewhere.example", page: URL(string: threadPage)))
        #expect(await model.quotePages(for: quoting, origin: Fixtures.repliesOrigin) == [quoted: URL(string: threadPage)!])
        #expect(fetcher.requestCount == 0)

        let entry = TimelineEntry(origin: Fixtures.repliesOrigin, blygTitle: "Reply Notes", document: quoting,
                                  sortDate: Fixtures.now, excerpt: "", imageURL: nil)
        let html = PostPage.html(for: entry, pageURL: nil, theme: Theme(appearance: .system),
                                 quoteSource: { model.quoteSource(.init(origin: $0, id: $1, href: nil), in: quoting, origin: Fixtures.repliesOrigin) })
        #expect(html.contains("<p class=\"quote-source\">From <a href=\"\(threadPage)\">elsewhere.example</a></p>"))
    }

    /// A post saved by a build that kept no citations, or a quote inside a quote, which has none of its own.
    @Test func aQuoteWithoutACitationGoesToThePageItsPostNames() async throws {
        let fetcher = FakeFetcher.sample()
        let model = LibraryModel(inMemoryWith: fetcher)
        var quoting = try decode(ItemDocument.self, Fixtures.quotingDocument)
        quoting.transclusions = []
        #expect(model.knownQuotePage(quoted, in: quoting, origin: Fixtures.repliesOrigin) == nil, "only the quoted post's data can say")
        let pages = await model.quotePages(for: quoting, origin: Fixtures.repliesOrigin)
        #expect(pages[quoted]?.absoluteString == threadPage)
        #expect(fetcher.requestCount == 2)
        #expect(model.quoteSource(quoted, in: quoting, origin: Fixtures.repliesOrigin, pages: pages).page?.absoluteString == threadPage)
        #expect(model.knownQuotePage(quoted, in: quoting, origin: Fixtures.repliesOrigin)?.absoluteString == threadPage,
                "kept for the session")
    }

    @Test func aQuoteOfAFollowedBlygsPostUsesItsSavedPageWithoutFetching() async throws {
        let fetcher = FakeFetcher.sample()
        let model = LibraryModel(inMemoryWith: fetcher)
        try await model.add("https://elsewhere.example/blyg/")
        let before = fetcher.requestCount
        var quoting = try decode(ItemDocument.self, Fixtures.quotingDocument)
        quoting.transclusions = []
        #expect(await model.quotePages(for: quoting, origin: Fixtures.repliesOrigin)[quoted]?.absoluteString == threadPage)
        #expect(model.quoteSource(quoted, in: quoting, origin: Fixtures.repliesOrigin) == .init(title: "Elsewhere Journal", page: URL(string: threadPage)))
        #expect(fetcher.requestCount == before)
    }

    @Test(arguments: [
        #"[{"id":"9t9t9t9t9t9t9t9t9t9t9t9t9t","version":1,"origin":"https://nothing.example/blyg/","cited":{"source":"Gone","url":"https://nothing.example/blyg/items/9t9t9t9t9t9t9t9t9t9t9t9t9t.json","retrieved":"2026-11-19T13:00:00Z"}}]"#,
        "[]",
    ])
    func aQuoteWhosePostCannotBeReadGoesToItsBlygsFrontPage(transclusions: String) async throws {
        let model = LibraryModel(inMemoryWith: FakeFetcher.sample())
        let quoting = try decode(ItemDocument.self, #"{"id":"q1","kind":"thread","version":1,"created":"2026-11-19T13:00:00Z","updated":"2026-11-19T13:00:00Z","content_html":"<blockquote class=\"blyg-transclusion\" data-blyg-id=\"9t9t9t9t9t9t9t9t9t9t9t9t9t\" data-blyg-version=\"1\" data-blyg-origin=\"https://nothing.example/blyg/\"><p>Gone.</p></blockquote>","transclusions":\#(transclusions)}"#)
        let quote = LinkedPosts.Candidate(origin: URL(string: "https://nothing.example/blyg/")!, id: Fixtures.elsewhereThread, href: nil)
        let pages = await model.quotePages(for: quoting, origin: Fixtures.repliesOrigin)
        #expect(pages.isEmpty)
        #expect(model.quoteSource(quote, in: quoting, origin: Fixtures.repliesOrigin, pages: pages).page?.absoluteString == "https://nothing.example/blyg/")
    }

    /// A card for a withdrawn post of a followed blyg, named by `[[id]]`, guessed `f/{id}/` too. Studio keeps a withdrawn
    /// thread's page at `t/{id}/` (§13.4; the sandbox blyg's withdrawn thread answers there and 404s at `f/`).
    @Test func aCardForAWithdrawnThreadGoesToTheThreadsPage() async throws {
        let fetcher = FakeFetcher.sample()
        // Sample Notes' withdrawn post, as a withdrawn thread is published: its page is still `t/…`, its quotes emptied.
        fetcher.set("https://sample.example/items/\(Fixtures.withdrawn).json", .init(body: Fixtures.withdrawnDocument
            .replacingOccurrences(of: #""page":"f/"#, with: #""page":"t/"#)
            .replacingOccurrences(of: #""media":[]"#, with: #""media":[],"transclusions":[]"#)))
        let model = LibraryModel(inMemoryWith: fetcher)
        try await model.add("https://sample.example/")
        let linking = try decode(ItemDocument.self, #"{"id":"l1","kind":"fragment","version":1,"created":"2026-11-19T13:00:00Z","updated":"2026-11-19T13:00:00Z","content_html":"<p>I took that back.</p>","links":[{"id":"\#(Fixtures.withdrawn)"}]}"#)
        #expect(model.savedLinkedPosts(for: linking, origin: Fixtures.origin).isEmpty, "only the post's own data names its page")
        let cards = await model.linkedPosts(for: linking, origin: Fixtures.origin)
        #expect(cards.map(\.link.absoluteString) == ["https://sample.example/t/\(Fixtures.withdrawn)/"])
        #expect(cards.first?.withdrawn == true)
    }

    /// A reply thread answering `stub`, a `stub_of` object as a blyg publishes it.
    private func reply(_ stub: String) throws -> ItemDocument {
        try decode(ItemDocument.self, #"{"id":"r1","kind":"thread","version":1,"created":"2026-11-19T12:00:00Z","updated":"2026-11-19T12:00:00Z","content_html":"<p>Yes.</p>","stub_of":\#(stub)}"#)
    }
}
