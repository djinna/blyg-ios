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

    /// `names`: ids, or `origin|id` for another blyg's.
    static func thread(_ id: String = "thread", created: Double = 10, updated: Double = 6, names: [String], showable: Bool = true) throws -> SavedItem {
        let quotes = names.map { name -> String in
            let pair = name.split(separator: "|").map(String.init)
            return pair.count == 2 ? #"{"id":"\#(pair[1])","origin":"\#(pair[0])"}"# : #"{"id":"\#(name)"}"#
        }.joined(separator: ",")
        let document = try decode(ItemDocument.self, """
            {"id":"\(id)","kind":"thread","version":2,"page":"t/\(id)/","created":"\(stamp(created))","updated":"\(stamp(updated))",\
            "content_html":"<p>The thread.</p>","transclusions":[\(quotes)]}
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
        items.append(try Self.thread(names: (0..<35).map { "p\($0)" }))
        let library = Self.library(items)
        let feed = library.timeline(now: Self.now)
        #expect(Set(feed.map(\.document.id)) == ["thread", "p35"])
        let row = try #require(feed.first { $0.document.id == "thread" })
        #expect(row.burstCount == 35)
        #expect(row.quoteCount == 0) // no baked quotes in this fixture's html: the count comes from transclusions[]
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
        var library = Self.library(try [Self.fragment("mine", created: 10), Self.thread(names: ["mine", "https://elsewhere.example/|theirs"])])
        let theirs = Self.library(try [Self.fragment("theirs", created: 10)], origin: other).blygs[0]
        library.blygs.append(theirs)
        let feed = library.timeline(now: Self.now)
        #expect(Set(feed.map(\.document.id)) == ["thread", "theirs"])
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
        let items = try [Self.thread("a", names: ["b"]), Self.thread("b", names: ["a"])]
        #expect(Set(Self.library(items).timeline(now: Self.now).map(\.document.id)) == ["a", "b"])
    }

    @Test func aPartThatHeadsABurstOfItsOwnKeepsItsRow() throws {
        let items = try [Self.fragment("x", created: 10), Self.thread("inner", created: 10, updated: 8, names: ["x"]),
                         Self.thread("outer", names: ["inner"])]
        let feed = Self.library(items).timeline(now: Self.now)
        #expect(Set(feed.map(\.document.id)) == ["outer", "inner"])
        #expect(feed.first { $0.document.id == "inner" }?.burstCount == 1)
        #expect(feed.first { $0.document.id == "outer" }?.burstCount == 0)
    }
}
