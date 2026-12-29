import Foundation
import Testing
@testable import Blyg

/// While blygs arrive one by one the main feed is built many times over. A post is read (its HTML gone through for its
/// words and first picture) once, and again only when its HTML has changed; the rows are always the ones a build from
/// nothing would give.
@Suite("Rebuilding the feed reads only posts that changed") @MainActor
struct FeedReuseTests {
    static let now = FeedWindowTests.now
    static let first = URL(string: "https://first.example/")!, second = URL(string: "https://second.example/")!

    /// A post with what a row takes from its HTML: a link and styles, a quoted post and a picture.
    static func html(_ words: String, picture: String = "media/a.jpg") -> String {
        "<p>\(words) <em>and</em> <a href=\"https://example.com/x\">a link</a></p>"
            + "<blockquote class=\"blyg-transclusion\"><p>Someone else's</p></blockquote><p><img src=\"\(picture)\"></p>"
    }

    static func item(_ id: String, _ html: String, version: Int = 1, daysAgo: Double, before now: Date = now) throws -> SavedItem {
        var item = try FeedWindowTests.post(id, updated: now.addingTimeInterval(-daysAgo * 86_400))
        item.version = version
        item.document?.version = version
        item.document?.contentHTML = html
        return item
    }

    /// Two blygs of three posts each, half a day apart. The post ids are the same in both: they belong to their blyg.
    static func library(now: Date = now) throws -> Library {
        Library(blygs: try [first, second].enumerated().map { index, origin in
            FeedWindowTests.blyg(try (0..<3).map {
                try item("p\($0)", html("Post \($0) of blyg \(index)", picture: "media/\(index)-\($0).jpg"), daysAgo: 1 + Double($0) + Double(index) / 2, before: now)
            }, origin: origin)
        })
    }

    static func theme(_ pencil: UInt32) -> PublicTheme { PublicTheme(pencilLight: pencil, pencilDark: nil, checkedAt: now) }

    /// The feed built from the rows showing, and how many posts were read for it.
    static func rebuilt(_ library: Library, showing shown: [TimelineEntry], now: Date = now) -> (rows: [TimelineEntry], read: Int) {
        var read = 0
        let rows = library.timeline(now: now, reusing: shown) { blyg, document, sortDate in
            read += 1
            return TimelineEntry(blyg: blyg, document: document, sortDate: sortDate, styled: true)
        }
        return (rows, read)
    }

    /// What's different between two feeds, to the byte: `==` takes two spellings of an accented letter as equal.
    static func differences(_ a: [TimelineEntry], _ b: [TimelineEntry]) -> [String] {
        guard a.map(\.id) == b.map(\.id) else { return ["posts \(a.map(\.id)) / \(b.map(\.id))"] }
        return zip(a, b).filter { a, b in
            a != b || a.styledExcerpt != b.styledExcerpt || !a.document.contentHTML.utf8.elementsEqual(b.document.contentHTML.utf8) || !a.excerpt.utf8.elementsEqual(b.excerpt.utf8)
        }.map(\.0.id)
    }

    // 1. After each kind of change the rows are the ones made afresh, and only posts whose HTML changed are read.
    @Test func afterAnyChangeTheRowsAreTheOnesMadeAfresh() throws {
        /// `read`: how many posts have to be read again; `left`: how many are in the feed.
        func check(_ name: String, read: Int, left: Int = 6, now: Date = Self.now, from start: Library? = nil,
                   _ change: (inout Library) throws -> Void) throws {
            var library = try start ?? Self.library()
            let shown = Self.rebuilt(library, showing: []).rows
            try change(&library)
            let built = Self.rebuilt(library, showing: shown, now: now)
            #expect(Self.differences(built.rows, library.timeline(now: now)) == [], "\(name)")
            #expect(built.read == read, "\(name)")
            #expect(built.rows.count == left, "\(name)")
        }
        try check("nothing", read: 0) { _ in }
        try check("a new post", read: 1, left: 7) { $0.blygs[0].items["new"] = try Self.item("new", Self.html("New"), daysAgo: 0.1) }
        try check("an edited post", read: 1) {
            $0.blygs[0].items["p1"] = try Self.item("p1", Self.html("Edited", picture: "media/b.jpg"), version: 2, daysAgo: 0.1)
        }
        try check("a new version of the same words", read: 0) { $0.blygs[0].items["p1"] = try Self.item("p1", Self.html("Post 1 of blyg 0", picture: "media/0-1.jpg"), version: 2, daysAgo: 0.1) }
        try check("other words in the same version", read: 1) { $0.blygs[0].items["p1"]?.document?.contentHTML = Self.html("Corrected") }
        try check("a withdrawn post", read: 0, left: 5) {
            $0.blygs[0].items["p1"]?.document = nil
            $0.blygs[0].items["p1"]?.kind = "withdrawn"
        }
        try check("only the date moved", read: 0) { $0.blygs[0].items["p2"]?.document?.updated = Self.now.addingTimeInterval(-86_400 * 4).formatted(.iso8601) }
        try check("a renamed blyg", read: 0) { $0.blygs[0].manifest.title = "Another name" }
        try check("a color found", read: 0) { $0.blygs[0].publicTheme = Self.theme(0xAA3300) }
        var colored = try Self.library()
        colored.blygs[0].publicTheme = Self.theme(0xAA3300)
        try check("a changed color", read: 0, from: colored) { $0.blygs[0].publicTheme = Self.theme(0x00AA33) }
        try check("a removed color", read: 0, from: colored) { $0.blygs[0].publicTheme = nil }
        // A plain feed's rows have no styles, so its posts are read again.
        try check("a blyg that became a plain feed", read: 3) { $0.blygs[0].feed = FeedSource() }
        try check("an unfollowed blyg", read: 0, left: 3) { $0.blygs.removeFirst() }
        // The six posts are from 1 to 3.5 days old: 12.2 days on, only the two newest are inside the 14.
        try check("the window moved", read: 0, left: 2, now: Self.now.addingTimeInterval(86_400 * 12.2)) { _ in }
    }

    // A plain feed: an entry with new words under the same id, as `FeedEntries` saves it, and one whose version didn't move.
    @Test func aPlainFeedsChangedEntryIsReadAgain() throws {
        var library = try Self.library()
        library.blygs[0].feed = FeedSource()
        let shown = Self.rebuilt(library, showing: []).rows
        library.blygs[0].items["p0"]?.document?.contentHTML = "<p>Corrected without a new version</p>"
        library.blygs[0].items["p1"] = try Self.item("p1", "<p>Edited</p>", version: 2, daysAgo: 0.1)
        let built = Self.rebuilt(library, showing: shown)
        #expect(built.read == 2)
        #expect(built.rows.contains { $0.excerpt == "Corrected without a new version" })
        #expect(built.rows.first { $0.isFeed }?.excerpt == "Edited")
        #expect(Self.differences(built.rows, library.timeline(now: Self.now)) == [])
    }

    // The two spellings of é are equal as text, and are two different picture addresses.
    @Test func aPictureAddressSpelledAnotherWayIsReadAgain() throws {
        var library = try Self.library()
        library.blygs[0].items["p0"]?.document?.contentHTML = Self.html("Same", picture: "media/caf\u{E9}.jpg")
        let shown = Self.rebuilt(library, showing: []).rows
        let respelled = Self.html("Same", picture: "media/cafe\u{301}.jpg")
        #expect(library.blygs[0].items["p0"]?.document?.contentHTML == respelled)
        library.blygs[0].items["p0"]?.document?.contentHTML = respelled
        let built = Self.rebuilt(library, showing: shown)
        #expect(built.read == 1)
        #expect(built.rows[0].imageURL != shown[0].imageURL)
        #expect(Self.differences(built.rows, library.timeline(now: Self.now)) == [])
    }

    // Only the rows showing are known: a post that left the window and came back is read again, as is a blyg unfollowed
    // and followed again. Nothing older is kept.
    @Test func onlyTheRowsShowingAreKept() throws {
        let library = try Self.library()
        let all = Self.rebuilt(library, showing: []).rows
        let later = Self.rebuilt(library, showing: all, now: Self.now.addingTimeInterval(86_400 * 12.2)).rows
        #expect(Self.rebuilt(library, showing: later).read == 4)

        var without = library
        without.blygs.removeFirst()
        let left = Self.rebuilt(without, showing: all).rows
        let back = Self.rebuilt(library, showing: left)
        #expect(back.read == 3)
        #expect(Self.differences(back.rows, all) == [])
    }

    // When a full feed gains a post, the one new row is made and the oldest goes; unfollowing brings in the ones below.
    @Test func aFullFeedMakesOnlyTheRowsThatComeIn() throws {
        var library = try FeedWindowTests.twoBlygs(a: 190, b: 100, bStartsMinutesAgo: 24 * 60)
        let shown = Self.rebuilt(library, showing: [])
        #expect(shown.read == 200)
        library.blygs[1].items["new"] = try FeedWindowTests.post("new", updated: Self.now)
        let more = Self.rebuilt(library, showing: shown.rows)
        #expect(more.read == 1)
        #expect(more.rows.count == 200)
        #expect(Self.differences(more.rows, library.timeline(now: Self.now)) == [])
        library.blygs.removeFirst()
        let fewer = Self.rebuilt(library, showing: more.rows)
        #expect(fewer.read == 91) // 101 posts, of which 10 were showing
        #expect(Self.differences(fewer.rows, library.timeline(now: Self.now)) == [])
    }

    // 2. A long run of mixed changes, each build made from the one before: nothing stale builds up.
    @Test func aLongRunOfChangesNeverLeavesAStaleRow() throws {
        struct Numbers: RandomNumberGenerator { // the same run every time
            var state: UInt64
            mutating func next() -> UInt64 { state ^= state << 13; state ^= state >> 7; state ^= state << 17; return state }
        }
        var numbers = Numbers(state: 20_261_227), library = try Self.library(), rows: [TimelineEntry] = [], read = 0, now = Self.now
        for step in 0..<400 {
            let origin = Bool.random(using: &numbers) ? Self.first : Self.second
            let id = "p\(Int.random(in: 0..<6, using: &numbers))"
            if let index = library.blygs.firstIndex(where: { $0.origin == origin }) {
                switch Int.random(in: 0..<9, using: &numbers) {
                case 0...2:
                    let version = (library.blygs[index].items[id]?.version ?? 0) + 1
                    library.blygs[index].items[id] = try Self.item(id, Self.html("Step \(step % 7)"), version: version, daysAgo: .random(in: 0..<16, using: &numbers))
                case 3: library.blygs[index].items[id]?.document?.contentHTML = Self.html("Same version \(step)", picture: "media/\(step).jpg")
                case 4: library.blygs[index].items[id]?.document = nil
                case 5: library.blygs[index].manifest.title = "Name \(step)"
                case 6: library.blygs[index].publicTheme = Bool.random(using: &numbers) ? Self.theme(UInt32(step)) : nil
                case 7: library.blygs[index].feed = library.blygs[index].feed == nil ? FeedSource() : nil
                default: library.blygs.remove(at: index)
                }
            } else {
                library.blygs.append(try #require(try Self.library().blygs.first { $0.origin == origin }))
            }
            now = Self.now.addingTimeInterval(.random(in: -2..<2, using: &numbers) * 86_400)
            let built = Self.rebuilt(library, showing: rows, now: now)
            let afresh = library.timeline(now: now)
            #expect(Self.differences(built.rows, afresh) == [], "step \(step)")
            rows = built.rows
            read += built.read
        }
        #expect(read > 0)
    }

    // 3. In the model: opening reads every post, and a refresh that brings one reads that one.
    @Test func aRefreshReadsOnlyThePostItBrought() async throws {
        final class Reads: @unchecked Sendable { // builds run one at a time, off the main actor
            private let lock = NSLock()
            private var count = 0
            func add() { lock.withLock { count += 1 } }
            func take() -> Int { lock.withLock { defer { count = 0 }; return count } }
        }
        // The real date, as the model notes when it first sees a version, and a post sorts no later than that.
        let reads = Reads(), now = Date.now, fetcher = FakeFetcher(), store = CountingStore()
        defer { store.removeFiles() }
        try store.store.save(try Self.library(now: now))
        for host in ["first", "second"] {
            fetcher.set("https://\(host).example/blyg.json", .init(body: #"{"blyg":"0.4","title":"Window"}"#))
            fetcher.set("https://\(host).example/items/index.json", .init(body: #"{"items":[]}"#))
        }
        let model = LibraryModel(store: store, fetcher: fetcher, buildTimeline: { library, shown in
            library.timeline(now: now, reusing: shown) { blyg, document, sortDate in
                reads.add()
                return TimelineEntry(blyg: blyg, document: document, sortDate: sortDate, styled: true)
            }
        })
        #expect(reads.take() == 6)

        await model.refreshAll()
        #expect(reads.take() == 0)

        // p1 is edited: its row changes, and no other post is read.
        let stamp = now.addingTimeInterval(-60).formatted(.iso8601)
        fetcher.set("https://first.example/items/index.json", .init(body: #"{"items":[{"id":"p1","kind":"fragment","updated":"\#(stamp)","version":2}]}"#))
        fetcher.set("https://first.example/items/p1.json", .init(body: #"{"id":"p1","kind":"fragment","version":2,"page":"f/p1/","created":"\#(stamp)","updated":"\#(stamp)","content_html":"<p>Edited.</p>"}"#))
        await model.refreshAll()
        #expect(reads.take() == 1)
        #expect(model.timeline.first?.excerpt == "Edited.")
        #expect(Self.differences(model.timeline, model.library.timeline(now: now)) == [])

        // Unfollowed: its rows go, and a blyg followed again starts from nothing.
        model.remove(Self.first)
        await model.refreshAll()
        #expect(reads.take() == 0)
        #expect(Self.differences(model.timeline, model.library.timeline(now: now)) == [])
        try await model.add("first.example")
        #expect(reads.take() == 1)
        #expect(Self.differences(model.timeline, model.library.timeline(now: now)) == [])
        await model.saveFinished()
    }
}
