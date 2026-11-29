import Foundation
import Testing
@testable import Blyg

/// A blyg's blogroll (spec 0.4 §11): read from the manifest's key, followed once, by hand, with no token.
@MainActor struct BlogrollTests {
    @Test func theManifestSaysWhereItIs() throws {
        let manifest = try JSONDecoder().decode(Manifest.self, from: Data(Fixtures.manifest.utf8))
        #expect(manifest.blogroll == "blogroll.opml")
        #expect(Blogroll.url(of: manifest, origin: Fixtures.origin)?.absoluteString == "https://sample.example/blogroll.opml")
        // Path-mounted: origin-relative, so under the mount.
        #expect(Blogroll.url(of: manifest, origin: Fixtures.elsewhereOrigin)?.absoluteString == "https://elsewhere.example/blyg/blogroll.opml")
        // A blyg without one, and a key of the wrong type, which reads as absent rather than failing the manifest.
        let none = try JSONDecoder().decode(Manifest.self, from: Data(Fixtures.elsewhereManifest.utf8))
        #expect(none.blogroll == nil)
        #expect(Blogroll.url(of: none, origin: Fixtures.elsewhereOrigin) == nil)
        let odd = try JSONDecoder().decode(Manifest.self, from: Data(#"{"blyg":"0.4","blogroll":7}"#.utf8))
        #expect(odd.blogroll == nil)
    }

    @Test func entriesAreEveryFeedOnceNestedOnesIncluded() {
        let entries = Blogroll.entries(in: Data(Fixtures.blogroll.utf8))
        #expect(entries.map(\.feed.absoluteString) == [
            "https://elsewhere.example/blyg/feed.xml", "https://sample.example/feed.xml", "https://plain.example/feed",
            "https://feeds.example/feed.xml",
        ])
        #expect(entries.first?.title == "Elsewhere Journal")
    }

    @Test func entriesWithoutAWebAddressAreDroppedAndALongListIsCut() {
        let odd = """
        <opml version="2.0"><body><outline xmlUrl="javascript:alert(1)"/><outline xmlUrl="  "/>\
        <outline xmlUrl="ftp://files.example/feed"/><outline xmlUrl=" https://ok.example/feed.xml " text=""/></body></opml>
        """
        let entries = Blogroll.entries(in: Data(odd.utf8))
        #expect(entries == [Blogroll.Entry(title: nil, feed: URL(string: "https://ok.example/feed.xml")!)])
        let many = "<opml><body>" + (0..<300).map { #"<outline xmlUrl="https://b\#($0).example/feed.xml"/>"# }.joined() + "</body></opml>"
        #expect(Blogroll.entries(in: Data(many.utf8)).count == Blogroll.maxEntries)
        #expect(Blogroll.entries(in: Data("not xml".utf8)).isEmpty)
    }

    /// Plain feeds on it are followed too (§13.6); one that can't be reached is named, linked to its site.
    @Test func followingItAddsTheBlygsAndFeedsAndNamesWhatItCouldnt() async throws {
        let fetcher = FakeFetcher.sample()
        let model = LibraryModel(inMemoryWith: fetcher)
        try await model.add("sample.example")
        let plan = try await model.blogrollPlan(of: Fixtures.origin)
        // The blyg itself is left out; the duplicate was dropped when read.
        #expect(plan.toFollow.map { $0.feed.host() } == ["elsewhere.example", "plain.example", "feeds.example"])
        #expect(plan.alreadyFollowing == 0)

        let result = await model.followBlogroll(plan, of: Fixtures.origin)
        #expect(result == .init(added: 1, addedFeeds: 1, alreadyFollowing: 0,
                                notFollowed: [.init(name: "A plain feed", link: URL(string: "https://plain.example/feed")!)]))
        #expect(model.blyg(Fixtures.elsewhereOrigin) != nil)
        #expect(model.blyg(Fixtures.plainFeedURL)?.isFeed == true)
        #expect(model.timeline.contains { $0.isFeed && $0.excerpt.hasPrefix("Notes on pressing flowers") })
        #expect(model.timeline.contains { $0.document.id == Fixtures.elsewherePost })
        // Nothing about the blogroll is kept on the blyg: it isn't keeping in step with anything.
        #expect(model.blyg(Fixtures.origin)?.studioFollows == nil)

        // Asked again, what's followed is counted without being fetched.
        let before = fetcher.requestCount
        let again = try await model.blogrollPlan(of: Fixtures.origin)
        #expect(again.alreadyFollowing == 2) // the feed is known by its own address, also without a fetch
        #expect(again.toFollow.map { $0.feed.host() } == ["plain.example"])
        #expect(fetcher.requestCount == before + 1) // the blogroll itself
    }

    @Test func aBlygUnfollowedWhileItRunsIsntFollowedAgain() async throws {
        let fetcher = FakeFetcher.sample()
        let model = LibraryModel(inMemoryWith: fetcher)
        try await model.add("sample.example")
        let plan = try await model.blogrollPlan(of: Fixtures.origin)
        let result = await model.followBlogroll(plan, of: Fixtures.origin) { done, _ in
            if done == 0 { model.remove(Fixtures.elsewhereOrigin) }
        }
        // Unfollowed while the run was under way (here, before its first entry): it's left alone.
        #expect(model.blyg(Fixtures.elsewhereOrigin) == nil)
        #expect(result.added == 0)
    }

    /// Unfollowed while its own entry is being looked up: the answer, when it comes, doesn't follow it again. Here
    /// it's followed by hand and unfollowed during the lookup; a blyg the blogroll lists under an address the plan
    /// can't match to it, followed already and unfollowed then, is in the same place.
    @Test func aBlygUnfollowedWhileItsEntryIsLookedUpIsntFollowedAgain() async throws {
        let fetcher = FakeFetcher.sample()
        let model = LibraryModel(inMemoryWith: fetcher)
        try await model.add("sample.example")
        let plan = try await model.blogrollPlan(of: Fixtures.origin)
        #expect(plan.toFollow.first?.feed.host() == "elsewhere.example")
        // The lookup of the first entry, Elsewhere Journal, waits at its manifest. Only that request: the hand follow's goes through.
        let lookup = fetcher.delayNext("https://elsewhere.example/blyg/blyg.json")
        let run = Task { await model.followBlogroll(plan, of: Fixtures.origin) }
        await until { lookup.wasReached }
        try await model.add("https://elsewhere.example/blyg/")
        model.remove(Fixtures.elsewhereOrigin)
        lookup.release()
        let result = await run.value
        #expect(model.blyg(Fixtures.elsewhereOrigin) == nil)
        #expect(result.added == 0)
        #expect(followRuleBreaks(in: model.library).isEmpty)
    }

    @Test func noBlogrollOrAnUnreadableOneSaysSo() async throws {
        let fetcher = FakeFetcher.sample()
        let model = LibraryModel(inMemoryWith: fetcher)
        try await model.add("https://elsewhere.example/blyg/")
        await #expect(throws: LibraryModel.BlogrollFailure.none) { try await model.blogrollPlan(of: Fixtures.elsewhereOrigin) }
        try await model.add("sample.example")
        fetcher.set("https://sample.example/blogroll.opml", .init(status: 404, body: "Not Found"))
        await #expect(throws: LibraryModel.BlogrollFailure.unreadable(status: 404)) { try await model.blogrollPlan(of: Fixtures.origin) }
    }
}
