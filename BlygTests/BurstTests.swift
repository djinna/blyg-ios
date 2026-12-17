import Foundation
import Testing
@testable import Blyg

/// Spec 0.4 §13.7: a thread and the posts of its own blyg it names, first published within 15 minutes before it,
/// are one publication, and the main feed shows one row for them. Modelled on the AMMDI Blyg thread of Dec 13
/// (36 fragments created in the thread's second, 35 of them named, one of those with a v2 at the thread's v2).
@Suite("A thread's burst is one row") @MainActor
struct BurstTests {
    static let now = Date(timeIntervalSince1970: 1_800_000_000)
    static let origin = URL(string: "https://burst.example/")!
    static func stamp(_ minutesAgo: Double) -> String { now.addingTimeInterval(-minutesAgo * 60).formatted(.iso8601) }

    static func fragment(_ id: String, created: Double, updated: Double? = nil, version: Int = 1) throws -> SavedItem {
        let document = try decode(ItemDocument.self, """
            {"id":"\(id)","kind":"fragment","version":\(version),"page":"f/\(id)/","created":"\(stamp(created))",\
            "updated":"\(stamp(updated ?? created))","content_html":"<p>Part \(id).</p>"}
            """)
        return SavedItem(id: id, kind: "fragment", version: version, versionSeenAt: now.addingTimeInterval(-60), document: document)
    }

    /// `names`: ids (the quoted version is 1), `id@2` for a later version, `~id` for a quoted passage only, or
    /// `origin|id` for another blyg's. Each is listed in `transclusions[]` and baked into the HTML as Studio bakes it
    /// (§10.2); `baked: false` lists them without the blockquote, `entryVersions: false` is a save file written before
    /// the entry's version was kept.
    static func thread(_ id: String = "thread", created: Double = 10, updated: Double = 6, names: [String], showable: Bool = true,
                       baked: Bool = true, entryVersions: Bool = true) throws -> SavedItem {
        var quotes: [String] = [], html = ""
        for name in names {
            let pair = name.split(separator: "|").map(String.init)
            let partial = name.hasPrefix("~")
            let named = name.drop { $0 == "~" }.split(separator: "@").map(String.init)
            let (quoted, version) = pair.count == 2 ? (pair[1], 1) : (named[0], named.count == 2 ? Int(named[1])! : 1)
            let origin = pair.count == 2 ? pair[0] : nil
            let version_ = entryVersions ? #","version":\#(version)"# : ""
            let selector = partial ? #","selector":{"exact":"a passage"}"# : ""
            quotes.append(#"{"id":"\#(quoted)"\#(version_)\#(origin.map { #","origin":"\#($0)""# } ?? "")\#(selector)}"#)
            html += #"<blockquote class="blyg-transclusion\#(partial ? " blyg-partial" : "")" data-blyg-id="\#(quoted)" data-blyg-version="\#(version)"\#(origin.map { #" data-blyg-origin="\#($0)""# } ?? "")><p>Quoted.</p></blockquote>"#
        }
        let content = baked ? html + "<p>The thread.</p>" : "<p>The thread.</p>"
        let document = try decode(ItemDocument.self, """
            {"id":"\(id)","kind":"thread","version":2,"page":"t/\(id)/","created":"\(stamp(created))","updated":"\(stamp(updated))",\
            "content_html":"\(content.replacingOccurrences(of: "\"", with: "\\\""))","transclusions":[\(quotes.joined(separator: ","))]}
            """)
        return SavedItem(id: id, kind: "thread", version: showable ? 2 : 3, versionSeenAt: now.addingTimeInterval(-60), document: document)
    }

    static func library(_ items: [SavedItem], origin: URL = origin) -> Library {
        var blyg = SavedBlyg(origin: origin, manifest: Manifest(blyg: "0.4", title: "Burst"), addedAt: now.addingTimeInterval(-86_400 * 90))
        for item in items { blyg.items[item.id] = item }
        return Library(blygs: [blyg])
    }

    // The reported case: 37 rows become 2 (the thread, and the one fragment it doesn't name).
    @Test func aThreadAndTheThirtyFiveItNamesAreOneRow() throws {
        var items = try (0..<36).map { try Self.fragment("p\($0)", created: 10) }
        items[7] = try Self.fragment("p7", created: 10, updated: 6, version: 2) // v2 published with the thread's v2
        items.append(try Self.thread(names: (0..<35).map { $0 == 7 ? "p7@2" : "p\($0)" }))
        let library = Self.library(items)
        let feed = library.timeline(now: Self.now)
        #expect(Set(feed.map(\.document.id)) == ["thread", "p35"])
        let row = try #require(feed.first { $0.document.id == "thread" })
        #expect(row.burstCount == 35)
        // Folded, not omitted: the blyg's own page still has all 37.
        #expect(library.blygs[0].posts().count == 37)
        #expect(library.blygs[0].items.count == 37)
    }

    @Test func foldedPostsDoNotUseUpTheTwoHundredPostWindow() throws {
        var items = try (0..<300).map { try Self.fragment("p\($0)", created: 10) }
        items += try (0..<100).map { try Self.fragment("old\($0)", created: 30 + Double($0)) }
        items.append(try Self.thread(names: (0..<300).map { "p\($0)" }))
        let feed = Self.library(items).timeline(now: Self.now)
        #expect(feed.count == 101) // the thread, and the 100 older posts, not 200 of the burst
        #expect(feed.first?.document.id == "thread")
    }

    @Test func aPartPublishedMoreThanFifteenMinutesBeforeShowsAsToday() throws {
        let items = try [Self.fragment("with", created: 20), Self.fragment("early", created: 22),
                         Self.thread(updated: 6, names: ["with", "early"])]
        // Window is 6 + 15 = 21 minutes back: "with" (20) is in, "early" (22) is not.
        let feed = Self.library(items).timeline(now: Self.now)
        #expect(Set(feed.map(\.document.id)) == ["thread", "early"])
        #expect(feed.first { $0.document.id == "thread" }?.burstCount == 1)
    }

    @Test func aLaterVersionOfAPartIsAnOrdinaryUpdate() throws {
        let items = try [Self.fragment("edited", created: 10, updated: 2, version: 2), Self.fragment("same", created: 10),
                         Self.thread(updated: 6, names: ["edited", "same"])]
        let feed = Self.library(items).timeline(now: Self.now)
        #expect(Set(feed.map(\.document.id)) == ["thread", "edited"])
        #expect(feed.first { $0.document.id == "thread" }?.burstCount == 1)
    }

    @Test func aPartNamedFromAnotherBlygStaysInTheFeed() throws {
        let other = URL(string: "https://elsewhere.example/")!
        // The thread names another blyg's "local" and this blyg's own "mine"; this blyg also has a post called "local".
        var library = Self.library(try [Self.fragment("mine", created: 10), Self.fragment("local", created: 10),
                                        Self.thread(names: ["mine", "https://elsewhere.example/|local"])])
        let theirs = Self.library(try [Self.fragment("theirs", created: 10), Self.fragment("local", created: 10)], origin: other).blygs[0]
        library.blygs.append(theirs)
        let feed = library.timeline(now: Self.now)
        #expect(Set(feed.map(\.document.id)) == ["thread", "local", "theirs"])
        #expect(feed.first { $0.document.id == "thread" }?.burstCount == 1)
        // Same item id on both blygs: the thread folds only its own blyg's.
        library.blygs[1].items["mine"] = try Self.fragment("mine", created: 10)
        #expect(library.timeline(now: Self.now).count { $0.document.id == "mine" } == 1)
    }

    @Test func aThreadThatCannotBeShownLeavesItsPartsInTheFeed() throws {
        // Its latest document is version 2 but version 3 is known: not showable, as `isShowable` has it.
        let items = try [Self.fragment("a", created: 10), Self.fragment("b", created: 10), Self.thread(names: ["a", "b"], showable: false)]
        let feed = Self.library(items).timeline(now: Self.now)
        #expect(Set(feed.map(\.document.id)) == ["a", "b"])
    }

    @Test func aThreadWithoutQuotesOrWithUnknownPartsFoldsNothing() throws {
        let items = try [Self.fragment("a", created: 10), Self.thread(names: ["missing"]), Self.thread("empty", names: [])]
        let feed = Self.library(items).timeline(now: Self.now)
        #expect(Set(feed.map(\.document.id)) == ["a", "thread", "empty"])
        #expect(feed.allSatisfy { $0.burstCount == 0 })
    }

    @Test func buildingTheFoldMakesNoRowsForFoldedPosts() throws {
        let items = try (0..<36).map { try Self.fragment("p\($0)", created: 10) } + [Self.thread(names: (0..<36).map { "p\($0)" })]
        var built = 0
        let feed = Self.library(items).timeline(now: Self.now) { blyg, document, sortDate in
            built += 1
            return TimelineEntry(blyg: blyg, document: document, sortDate: sortDate)
        }
        #expect(feed.count == 1)
        #expect(built == 1)
    }

    // The documents Studio 0.80.0 published for a thread of five `![[+ text]]` spans: the spans are threads, not fragments.
    @Test func aStudioBurstOfInlineSpansIsOneRow() throws {
        var blyg = SavedBlyg(origin: BurstFixtures.origin, manifest: Manifest(blyg: "0.4", title: "Burst Notes"), addedAt: Self.now)
        for (url, response) in BurstFixtures.responses where url.hasPrefix("https://burst.example/items/") && !url.hasSuffix("index.json") {
            let document = try JSONDecoder().decode(ItemDocument.self, from: Data(response.body.utf8))
            blyg.items[document.id] = SavedItem(id: document.id, kind: document.kind, version: document.version,
                                                versionSeenAt: BlygDate.parse("2026-12-17T18:30:00Z")!, document: document)
        }
        #expect(blyg.items.count == 6)
        let library = Library(blygs: [blyg])
        let feed = library.timeline(now: BlygDate.parse(BurstFixtures.now)!)
        #expect(feed.map(\.document.id) == [BurstFixtures.thread])
        #expect(feed[0].burstCount == 5)
        #expect(feed[0].quoteCount == 5)
        #expect(library.blygs[0].posts().count == 6)
    }

    @Test func threadsNamingEachOtherDoNotHideEachOther() throws {
        let items = try [Self.thread("a", names: ["b@2"]), Self.thread("b", names: ["a@2"])]
        #expect(Set(Self.library(items).timeline(now: Self.now).map(\.document.id)) == ["a", "b"])
    }

    @Test func aPartThatHeadsABurstOfItsOwnKeepsItsRow() throws {
        let items = try [Self.fragment("x", created: 10), Self.thread("inner", created: 10, updated: 8, names: ["x"]),
                         Self.thread("outer", names: ["inner@2"])]
        let feed = Self.library(items).timeline(now: Self.now)
        #expect(Set(feed.map(\.document.id)) == ["outer", "inner"])
        #expect(feed.first { $0.document.id == "inner" }?.burstCount == 1)
        #expect(feed.first { $0.document.id == "outer" }?.burstCount == 0)
    }

    @Test func aPostQuotedOnlyInPartOrInAnOlderVersionStaysInTheFeed() throws {
        let items = try [Self.fragment("whole", created: 10), Self.fragment("passage", created: 10),
                         Self.fragment("edited", created: 10, updated: 6, version: 2), Self.fragment("older", created: 10, updated: 6, version: 2),
                         Self.thread(names: ["whole", "~passage", "edited@2", "older"])]
        let feed = Self.library(items).timeline(now: Self.now)
        // "passage" is quoted in part and "older" in its version 1 while version 2 is current: the thread shows neither in full.
        #expect(Set(feed.map(\.document.id)) == ["thread", "passage", "older"])
        #expect(feed.first { $0.document.id == "thread" }?.burstCount == 2)
    }

    // A thread the 200-row cut drops shows nothing, so its parts must not vanish with it.
    @Test func partsStayWhenTheCutDropsTheirThread() throws {
        var items = try (0..<199).map { try Self.fragment("new\($0)", created: 5) }
        items += try [Self.fragment("a-part", created: 6), Self.fragment("b-other", created: 6),
                      Self.thread("c-thread", created: 6, updated: 6, names: ["a-part"])]
        let feed = Self.library(items).timeline(now: Self.now)
        #expect(feed.count == 200)
        #expect(feed.contains { $0.document.id == "a-part" })
        #expect(!feed.contains { $0.document.id == "c-thread" })
        // With room for the thread the part folds into it, as before.
        let roomy = Self.library(Array(items.dropFirst(5))).timeline(now: Self.now)
        #expect(roomy.contains { $0.document.id == "c-thread" })
        #expect(!roomy.contains { $0.document.id == "a-part" })
    }

    // A thread edited after the window must not release the posts it was published with (the captain chose to keep
    // a confirmed burst together), but a phone that only ever saw the late edit can't tell, so those posts stay apart.
    @Test func aConfirmedBurstStaysTogetherWhenTheThreadIsEditedLater() throws {
        var library = Self.library(try [Self.fragment("a", created: 40), Self.fragment("b", created: 40), Self.thread(created: 40, updated: 38, names: ["a", "b"])])
        library.blygs[0].confirmBursts()
        #expect(library.blygs[0].items["a"]?.burstOwner == "thread")
        library.blygs[0].items["thread"] = try Self.thread(created: 40, updated: 1, names: ["a", "b"]) // edited 37 minutes on
        let feed = library.timeline(now: Self.now)
        #expect(feed.map(\.document.id) == ["thread"])
        #expect(feed[0].burstCount == 2)

        var coldStart = Self.library(try [Self.fragment("a", created: 40), Self.fragment("b", created: 40), Self.thread(created: 40, updated: 1, names: ["a", "b"])])
        coldStart.blygs[0].confirmBursts()
        #expect(coldStart.blygs[0].items["a"]?.burstOwner == nil)
        #expect(Set(coldStart.timeline(now: Self.now).map(\.document.id)) == ["thread", "a", "b"])
    }

    @Test func aPostTwoNearbyThreadsBothClaimStaysInTheFeed() throws {
        var library = Self.library(try [Self.fragment("shared", created: 10), Self.fragment("only1", created: 10), Self.fragment("only2", created: 10),
                                        Self.thread("t1", created: 10, updated: 7, names: ["shared", "only1"]),
                                        Self.thread("t2", created: 10, updated: 6, names: ["shared", "only2"])])
        library.blygs[0].confirmBursts()
        #expect(library.blygs[0].items["shared"]?.burstOwner == nil)
        #expect(library.blygs[0].items["only1"]?.burstOwner == "t1")
        let feed = library.timeline(now: Self.now)
        #expect(Set(feed.map(\.document.id)) == ["t1", "t2", "shared"])
        #expect(feed.first { $0.document.id == "t1" }?.burstCount == 1)
        #expect(feed.first { $0.document.id == "t2" }?.burstCount == 1)
    }

    @Test func theOwnerIsSavedAndAFileFromBeforeItHasNone() throws {
        var item = try Self.fragment("a", created: 10)
        item.burstOwner = "thread"
        #expect(try JSONDecoder().decode(SavedItem.self, from: JSONEncoder().encode(item)).burstOwner == "thread")
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(item)) as? [String: Any])
        json["burstOwner"] = nil
        #expect(try JSONDecoder().decode(SavedItem.self, from: JSONSerialization.data(withJSONObject: json)).burstOwner == nil)
    }

    // The refresh itself confirms the burst, so an edit of the thread that arrives in a later refresh keeps it together.
    @Test func aRefreshConfirmsABurstAndALaterEditOfTheThreadKeepsIt() async throws {
        let fetcher = FakeFetcher(BurstFixtures.responses.mapValues { FakeFetcher.Answer(status: $0.status, body: $0.body) })
        let blyg = SavedBlyg(origin: BurstFixtures.origin, manifest: Manifest(blyg: "0.4", title: "Burst Notes"), addedAt: Self.now)
        let seen = BlygDate.parse("2026-12-17T18:30:00Z")!
        let first = try await Syncer(fetcher: fetcher).refresh(blyg, now: seen)
        #expect(first.items.values.count { $0.burstOwner == BurstFixtures.thread } == 5)

        // 28 minutes after its parts were created, the thread's text is edited (version 2).
        let url = "https://burst.example/items/\(BurstFixtures.thread).json"
        let original = try #require(BurstFixtures.responses[url])
        var document = try #require(JSONSerialization.jsonObject(with: Data(original.body.utf8)) as? [String: Any])
        document["version"] = 2
        document["updated"] = "2026-12-17T18:50:00Z"
        fetcher.set(url, .init(body: String(decoding: try JSONSerialization.data(withJSONObject: document), as: UTF8.self)))
        let indexURL = "https://burst.example/items/index.json"
        let index = try #require(BurstFixtures.responses[indexURL])
        fetcher.set(indexURL, .init(body: index.body
            .replacingOccurrences(of: #""id":"\#(BurstFixtures.thread)","kind":"thread","created":"2026-12-17T18:22:03Z","updated":"2026-12-17T18:22:32Z","version":1"#,
                                  with: #""id":"\#(BurstFixtures.thread)","kind":"thread","created":"2026-12-17T18:22:03Z","updated":"2026-12-17T18:50:00Z","version":2"#)))
        let second = try await Syncer(fetcher: fetcher).refresh(first, now: BlygDate.parse("2026-12-17T18:55:00Z")!)
        #expect(second.items[BurstFixtures.thread]?.version == 2)
        let feed = Library(blygs: [second]).timeline(now: BlygDate.parse(BurstFixtures.now)!)
        #expect(feed.map(\.document.id) == [BurstFixtures.thread])
        #expect(feed[0].burstCount == 5)

        // Seen first only at that edit, the same posts can't be told from unrelated ones and are left in the feed.
        let late = try await Syncer(fetcher: fetcher).refresh(blyg, now: BlygDate.parse("2026-12-17T18:55:00Z")!)
        #expect(Library(blygs: [late]).timeline(now: BlygDate.parse(BurstFixtures.now)!).count == 6)
    }

    // Review: the HTML is what readers see, so a thread that only lists a post in transclusions[] hasn't shown it.
    @Test func aPostListedButNotBakedIntoTheThreadStaysInTheFeed() throws {
        let items = try [Self.fragment("a", created: 10), Self.thread(names: ["a"], baked: false)]
        #expect(Set(Self.library(items).timeline(now: Self.now).map(\.document.id)) == ["thread", "a"])
    }

    // Review: a save file from before the entry kept its version still holds the baked quote's, so it needs no re-download.
    @Test func aSavedThreadWithoutEntryVersionsFoldsOnItsBakedQuotes() throws {
        let items = try [Self.fragment("a", created: 10), Self.fragment("b", created: 10, updated: 6, version: 2),
                         Self.thread(names: ["a", "b@1"], entryVersions: false)]
        // "b" is baked at version 1 but is at version 2 now: an update, so it stays.
        let feed = Self.library(items).timeline(now: Self.now)
        #expect(Set(feed.map(\.document.id)) == ["thread", "b"])
        #expect(feed.first { $0.document.id == "thread" }?.burstCount == 1)
    }

    // Review: an older version's or a passage's quote of a post, listed first, must not hide a later full quote of it.
    @Test func aPostIsFoldedWhicheverOrderItsQuotesComeIn() throws {
        let part = try Self.fragment("a", created: 10, updated: 6, version: 2)
        for names in [["a", "~a", "a@2"], ["~a", "a", "a@2"], ["a@2", "~a", "a"]] {
            let feed = Self.library([part, try Self.thread(names: names)]).timeline(now: Self.now)
            #expect(feed.map(\.document.id) == ["thread"], "\(names)")
        }
    }

    // Review: a confirmed part that is later edited is an update; the thread quoting it again within the window of
    // its first version must not take it back.
    @Test func aConfirmedPartsLaterVersionStaysVisibleEvenIfTheThreadQuotesItAgain() throws {
        var library = Self.library(try [Self.fragment("a", created: 10), Self.thread(updated: 6, names: ["a"])])
        library.blygs[0].confirmBursts()
        #expect(library.blygs[0].items["a"]?.burstVersion == 1)
        let entry = ItemIndex.Entry(id: "a", kind: "fragment", updated: Self.stamp(5), version: 2)
        let edited = try Self.fragment("a", created: 10, updated: 5, version: 2).document!
        Syncer(fetcher: FakeFetcher()).apply(edited, entry: entry, to: &library.blygs[0], now: Self.now)
        #expect(library.blygs[0].items["a"]?.burstOwner == "thread") // kept, bound to version 1
        library.blygs[0].items["thread"] = try Self.thread(updated: 5, names: ["a@2"])
        library.blygs[0].confirmBursts()
        #expect(library.blygs[0].items["a"]?.burstVersion == 1)
        #expect(Set(library.timeline(now: Self.now).map(\.document.id)) == ["thread", "a"])
    }

    // Review: a refresh that saved nothing leaves the owners as they were.
    @Test func aRefreshThatSavesNothingChangesNoBurstOwner() async throws {
        let fetcher = FakeFetcher(BurstFixtures.responses.mapValues { FakeFetcher.Answer(status: $0.status, body: $0.body) })
        let blyg = SavedBlyg(origin: BurstFixtures.origin, manifest: Manifest(blyg: "0.4", title: "Burst Notes"), addedAt: Self.now)
        var first = try await Syncer(fetcher: fetcher).refresh(blyg, now: BlygDate.parse("2026-12-17T18:30:00Z")!)
        let part = try #require(first.items.values.first { $0.burstOwner != nil })
        first.items[part.id]?.burstOwner = nil // would be re-claimed by any confirmation pass
        let again = try await Syncer(fetcher: fetcher).refresh(first, now: BlygDate.parse("2026-12-17T18:40:00Z")!)
        #expect(again.items[part.id]?.burstOwner == nil)
    }

    // Review: the page shows a blockquote only where it is markup, so one inside a comment or a literal-text element
    // is no evidence the thread displays the post.
    @Test func aQuoteThatIsOnlyInsideACommentOrLiteralTextDoesNotFoldThePost() throws {
        for wrap in [("<!-- ", " -->"), ("<textarea>", "</textarea>"), ("<script>", "</script>"), ("<template>", "</template>"),
                     ("<template><template></template>", "</template>"),
                     // A final unquoted value ending in a slash doesn't make the tag self-closing: it still opens a template.
                     ("<template class=x/>", "</template>"),
                     // Template-like text inside a comment or a textarea doesn't close or open the real template.
                     ("<template><!-- </template> --><textarea></template></textarea>", "</template>")] {
            var thread = try Self.thread(names: ["a"])
            let html = try #require(thread.document?.contentHTML)
            thread.document?.contentHTML = wrap.0 + html + wrap.1 + "<p>The thread.</p>"
            let feed = Self.library([try Self.fragment("a", created: 10), thread]).timeline(now: Self.now)
            #expect(Set(feed.map(\.document.id)) == ["thread", "a"], "\(wrap.0)")
        }
    }

    @Test func aQuotesAttributeHoldingAnAngleBracketStillCountsAsTheQuote() throws {
        var thread = try Self.thread(names: ["a"])
        let html = try #require(thread.document?.contentHTML)
        thread.document?.contentHTML = html.replacingOccurrences(of: "<blockquote ", with: #"<blockquote title="a > b" "#)
        let feed = Self.library([try Self.fragment("a", created: 10), thread]).timeline(now: Self.now)
        #expect(feed.map(\.document.id) == ["thread"])
        // The row reads the same quote: it counts it and leaves its words out of the excerpt.
        #expect(feed[0].quoteCount == 1)
        #expect(feed[0].burstCount == 1)
        #expect(feed[0].excerpt == "The thread.")
    }

    // Words inside one attribute's quoted value are not attributes of the quote.
    @Test func aQuoteWhoseTitleMentionsAnotherPostIdQuotesOnlyItsOwn() throws {
        var thread = try Self.thread(names: ["a"])
        let html = try #require(thread.document?.contentHTML)
        thread.document?.contentHTML = html.replacingOccurrences(of: "<blockquote ", with: #"<blockquote title='x data-blyg-id="b" data-blyg-version="1"' "#)
        let feed = Self.library([try Self.fragment("a", created: 10), try Self.fragment("b", created: 10), thread]).timeline(now: Self.now)
        #expect(Set(feed.map(\.document.id)) == ["thread", "b"])
    }

    // The reported burst: the thread quotes 36 posts and 35 of them were published with it, so the row says both.
    @Test func aThreadQuotingThirtySixPostsWithThirtyFiveFoldedShowsBothCounts() throws {
        var items = try (0..<35).map { try Self.fragment("p\($0)", created: 10) }
        items.append(try Self.fragment("p35", created: 10, updated: 2, version: 2)) // edited since the thread quoted it
        items.append(try Self.thread(names: (0..<36).map { "p\($0)" }))
        let feed = Self.library(items).timeline(now: Self.now)
        #expect(Set(feed.map(\.document.id)) == ["thread", "p35"])
        let row = try #require(feed.first { $0.document.id == "thread" })
        #expect(row.quoteCount == 36)
        #expect(row.burstCount == 35)
        #expect(row.quotesLine == "Quotes 36 posts · 35 published with it")
        #expect(row.excerpt == "The thread.")
    }

    // Review: a TestFlight library saved before owners were kept folds its burst from the thread version it holds;
    // the refresh that brings a text-only edit of the thread must not lose that.
    @Test func aLibrarySavedBeforeOwnersWereKeptStaysFoldedAfterTheThreadIsEdited() async throws {
        let fetcher = FakeFetcher(BurstFixtures.responses.mapValues { FakeFetcher.Answer(status: $0.status, body: $0.body) })
        let blyg = SavedBlyg(origin: BurstFixtures.origin, manifest: Manifest(blyg: "0.4", title: "Burst Notes"), addedAt: Self.now)
        var legacy = try await Syncer(fetcher: fetcher).refresh(blyg, now: BlygDate.parse("2026-12-17T18:30:00Z")!)
        for id in Array(legacy.items.keys) { legacy.items[id]?.burstOwner = nil; legacy.items[id]?.burstVersion = nil }
        let url = "https://burst.example/items/\(BurstFixtures.thread).json"
        let original = try #require(BurstFixtures.responses[url])
        var document = try #require(JSONSerialization.jsonObject(with: Data(original.body.utf8)) as? [String: Any])
        document["version"] = 2
        document["updated"] = "2026-12-17T18:50:00Z"
        fetcher.set(url, .init(body: String(decoding: try JSONSerialization.data(withJSONObject: document), as: UTF8.self)))
        let indexURL = "https://burst.example/items/index.json"
        let index = try #require(BurstFixtures.responses[indexURL])
        fetcher.set(indexURL, .init(body: index.body
            .replacingOccurrences(of: #""id":"\#(BurstFixtures.thread)","kind":"thread","created":"2026-12-17T18:22:03Z","updated":"2026-12-17T18:22:32Z","version":1"#,
                                  with: #""id":"\#(BurstFixtures.thread)","kind":"thread","created":"2026-12-17T18:22:03Z","updated":"2026-12-17T18:50:00Z","version":2"#)))
        let edited = try await Syncer(fetcher: fetcher).refresh(legacy, now: BlygDate.parse("2026-12-17T18:55:00Z")!)
        #expect(edited.items[BurstFixtures.thread]?.version == 2)
        let feed = Library(blygs: [edited]).timeline(now: BlygDate.parse(BurstFixtures.now)!)
        #expect(feed.map(\.document.id) == [BurstFixtures.thread])
    }

    // Review: a post withdrawn and brought back at a later version is an update, not part of the old burst.
    @Test func aFoldedPostRestoredAfterWithdrawalStaysVisibleEvenIfTheThreadQuotesItAgain() throws {
        var library = Self.library(try [Self.fragment("a", created: 10), Self.thread(updated: 6, names: ["a"])])
        library.blygs[0].confirmBursts()
        let syncer = Syncer(fetcher: FakeFetcher())
        let withdrawn = try decode(ItemDocument.self, #"{"id":"a","kind":"withdrawn","version":2,"created":"\#(Self.stamp(10))","updated":"\#(Self.stamp(5))"}"#)
        syncer.apply(withdrawn, entry: .init(id: "a", kind: "withdrawn", updated: Self.stamp(5), version: 2), to: &library.blygs[0], now: Self.now)
        #expect(library.blygs[0].items["a"]?.isShowable == false)
        let restored = try Self.fragment("a", created: 10, updated: 4, version: 3).document!
        syncer.apply(restored, entry: .init(id: "a", kind: "fragment", updated: Self.stamp(4), version: 3), to: &library.blygs[0], now: Self.now)
        library.blygs[0].items["thread"] = try Self.thread(updated: 4, names: ["a@3"])
        library.blygs[0].confirmBursts()
        #expect(Set(library.timeline(now: Self.now).map(\.document.id)) == ["thread", "a"])
    }

    // The list and the bake must agree: a baked whole quote that the list gives only as a passage, or at another version, isn't folded.
    @Test func aBakedQuoteTheListGivesOnlyAsAPassageOrAtAnotherVersionStaysInTheFeed() throws {
        let part = try Self.fragment("a", created: 10, updated: 6, version: 2)
        var passage = try Self.thread(names: ["a@2"])
        passage.document?.transclusions = try Self.thread(names: ["~a@2"]).document!.transclusions
        var older = try Self.thread(names: ["a@2"])
        older.document?.transclusions = try Self.thread(names: ["a"]).document!.transclusions
        for thread in [passage, older] {
            #expect(Set(Self.library([part, thread]).timeline(now: Self.now).map(\.document.id)) == ["thread", "a"])
        }
    }

    // Review: a higher-version document that `apply` rejects replaces nothing, so it records no owners either.
    @Test func aRejectedDocumentOfUnknownKindRecordsNoBurstOwners() async throws {
        let fetcher = FakeFetcher(BurstFixtures.responses.mapValues { FakeFetcher.Answer(status: $0.status, body: $0.body) })
        let blyg = SavedBlyg(origin: BurstFixtures.origin, manifest: Manifest(blyg: "0.4", title: "Burst Notes"), addedAt: Self.now)
        var legacy = try await Syncer(fetcher: fetcher).refresh(blyg, now: BlygDate.parse("2026-12-17T18:30:00Z")!)
        for id in Array(legacy.items.keys) { legacy.items[id]?.burstOwner = nil; legacy.items[id]?.burstVersion = nil }
        let url = "https://burst.example/items/\(BurstFixtures.thread).json"
        let original = try #require(BurstFixtures.responses[url])
        var document = try #require(JSONSerialization.jsonObject(with: Data(original.body.utf8)) as? [String: Any])
        document["version"] = 2
        document["kind"] = "unheard-of"
        fetcher.set(url, .init(body: String(decoding: try JSONSerialization.data(withJSONObject: document), as: UTF8.self)))
        let indexURL = "https://burst.example/items/index.json"
        let index = try #require(BurstFixtures.responses[indexURL])
        fetcher.set(indexURL, .init(body: index.body.replacingOccurrences(
            of: #""id":"\#(BurstFixtures.thread)","kind":"thread","created":"2026-12-17T18:22:03Z","updated":"2026-12-17T18:22:32Z","version":1"#,
            with: #""id":"\#(BurstFixtures.thread)","kind":"thread","created":"2026-12-17T18:22:03Z","updated":"2026-12-17T18:50:00Z","version":2"#)))
        let after = try await Syncer(fetcher: fetcher).refresh(legacy, now: BlygDate.parse("2026-12-17T18:55:00Z")!)
        #expect(after.items[BurstFixtures.thread]?.version == 1) // rejected: the saved version stands
        #expect(after.items.values.allSatisfy { $0.burstOwner == nil })
    }
}
