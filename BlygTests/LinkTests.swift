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

    /// A reply thread answering `stub`, a `stub_of` object as a blyg publishes it.
    private func reply(_ stub: String) throws -> ItemDocument {
        try decode(ItemDocument.self, #"{"id":"r1","kind":"thread","version":1,"created":"2026-11-19T12:00:00Z","updated":"2026-11-19T12:00:00Z","content_html":"<p>Yes.</p>","stub_of":\#(stub)}"#)
    }
}
