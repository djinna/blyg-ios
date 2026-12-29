import Foundation
import SwiftUI
import Testing
@testable import Blyg

/// Intent, for every test here: "Comparing the feed's rows skips the words of the styled text, which was nearly all of
/// what it cost, and still notices every change a person could see."
@Suite("Comparing feed rows")
struct RowEqualityTests {
    static let origin = URL(string: "https://sample.example/")!

    private func document(_ html: String, version: Int = 1) -> ItemDocument {
        ItemDocument(id: "p1", kind: "fragment", version: version, created: "2026-11-19T07:30:00Z", updated: "2026-11-19T07:30:00Z",
                     contentHTML: html)
    }

    private func row(_ html: String, isFeed: Bool = false, styled: Bool = true) -> TimelineEntry {
        TimelineEntry(origin: Self.origin, title: "Sample", isFeed: isFeed, tint: nil, document: document(html), sortDate: feedNow, styled: styled)
    }

    /// One change for each property of a row but `styledExcerpt`, which only making a row sets.
    private static let changes: [(property: String, make: @Sendable (inout TimelineEntry) -> Void)] = [
        ("origin", { $0.origin = URL(string: "https://other.example/")! }),
        ("blygTitle", { $0.blygTitle = "Renamed" }),
        ("document", { $0.document.contentHTML += " " }),
        ("sortDate", { $0.sortDate += 1 }),
        ("excerpt", { $0.excerpt += "." }),
        ("imageURL", { $0.imageURL = URL(string: "https://sample.example/a.png") }),
        ("quoteCount", { $0.quoteCount += 1 }),
        ("hasClip", { $0.hasClip.toggle() }),
        ("isFeed", { $0.isFeed.toggle() }),
        ("tint", { $0.tint = BlygTint(light: 1, dark: 2) }),
        ("partLabels", { $0.partLabels = ["One"] }),
        ("studioItem", { $0.studioItem = .init(studio: RowEqualityTests.origin, subscription: "s", id: "p1") }),
        ("notPublic", { $0.notPublic = .draft }),
    ]

    // `==` is written by hand, so the compiler doesn't add a new property to it. This fails until someone does, and
    // lists a change to it above.
    @Test func everyPropertyOfARowIsCompared() {
        let row = row("<p>one <em>two</em></p>")
        let properties = Mirror(reflecting: row).children.compactMap(\.label)
        #expect(properties.sorted() == (Self.changes.map(\.property) + ["styledExcerpt"]).sorted(),
                "Compare the new property in TimelineEntry's ==, and add a change to it to this test")
        for change in Self.changes {
            var changed = row
            change.make(&changed)
            #expect(changed != row, "\(change.property) isn't compared")
        }
        // A blyg's own page has the same post unstyled: all that differs is that there's no styled text.
        let plain = self.row("<p>one <em>two</em></p>", styled: false)
        #expect(plain.excerpt == row.excerpt && plain.styledExcerpt == nil && row.styledExcerpt != nil)
        #expect(plain != row)
    }

    // Two rows no code makes, alike but for the words of the styled text: that they're equal shows those aren't read.
    @Test func theWordsOfTheStyledTextAreNotCompared() {
        func made(_ words: String) -> TimelineEntry {
            TimelineEntry(origin: Self.origin, blygTitle: "Sample", document: document("<p><em>a</em></p>"), sortDate: feedNow,
                          excerpt: "a", styledExcerpt: AttributedString(words), imageURL: nil)
        }
        #expect(made("a") == made("b"))
        #expect(made("a").hashValue == made("b").hashValue)
    }

    // MARK: What leaving it out counts on

    /// Posts whose rows read the same, or nearly, and differ in their markup; and shapes the reader of a post's HTML treats specially.
    private static let posts = [
        "<p>one two</p>", "<p>one <em>two</em></p>", "<p>one <strong>two</strong></p>", "<p><em>one</em> two</p>",
        "<p>one <a href=\"/a\">two</a></p>", "<p>one <a href=\"/b\">two</a></p>", "<p>one <a>two</a></p>",
        "<blockquote><p>one two</p></blockquote>", "<p>one</p><blockquote><p>two</p></blockquote>",
        "<ul><li>one <s>two</s></li></ul>", "<p><code>one</code> &amp; <b><i>two</i></b></p>",
        "<p>caf\u{e9} <em>d\u{e9}j\u{e0}</em></p>", "<p>cafe\u{301} <em>de\u{301}ja\u{300}</em></p>", // the same words, spelled two ways
        "<p>👩‍👩‍👧 <em>us</em></p>", "<p><img src=\"/a.png\">one <em>two</em></p>", "<p>one <em>two", "",
        "<p>" + String(repeating: "word <em>and</em> ", count: 200) + "</p>",
        "<p>" + String(repeating: "e\u{301} <em>a\u{300}</em> ", count: 400) + "</p>",
    ]

    private static func entries(_ html: String) -> [ReadingEntry] {
        let at = "2026-11-19T07:30:00Z"
        func imported(_ version: Int) -> ReadingEntry.Imported {
            .init(subscriptionId: "s1", subscriptionTitle: "Sample", remoteId: "p1", sourceUrl: "https://sample.example/f/p1/", version: version)
        }
        return [ReadingEntry(key: "a", source: "imported", contentHtml: html, displayAt: at, imported: imported(1)),
                ReadingEntry(key: "a", source: "imported", contentHtml: html, displayAt: at, imported: imported(2)),
                ReadingEntry(key: "a", source: "imported", l0: true, contentHtml: html, displayAt: at, imported: imported(1)),
                ReadingEntry(key: "a", source: "own", contentHtml: html, displayAt: at, own: .init(id: "p1", private: false)),
                ReadingEntry(key: "a", source: "own", contentHtml: html, displayAt: at, own: .init(id: "p1", private: false, draft: true))]
    }

    private static let names = StudioRows.Names(own: .init(address: URL(string: "https://studio.example/")!, title: "Mine"),
                                                blygs: ["s1": .init(address: origin, title: "Sample")])

    /// A row for each post, made each way the app makes one.
    private func everyRow() -> [TimelineEntry] {
        Self.posts.flatMap { html in
            [row(html), row(html, styled: false), row(html, isFeed: true)]
                + Self.entries(html).compactMap { StudioRows.row($0, names: Self.names) }
        }
    }

    @Test func rowsThatAreEqualHaveTheSameStyledTextHoweverTheyWereMade() {
        let rows = everyRow(), again = everyRow()
        #expect(rows.count == Self.posts.count * 8)
        #expect(rows.count { $0.styledExcerpt != nil } > 40)
        #expect(rows == again)
        var alike = 0
        for (i, a) in rows.enumerated() {
            for (j, b) in again.enumerated() where a == b {
                #expect(a.hashValue == b.hashValue)
                #expect(a.styledExcerpt.map { String($0.characters) } == b.styledExcerpt.map { String($0.characters) })
                #expect(marks(a) == marks(b), "rows \(i) and \(j)")
                if i != j { alike += 1 }
            }
        }
        #expect(alike > 0) // the word spelled two ways, at least
    }

    /// Each run of a row's styled text, by the characters it covers and how it's marked.
    private func marks(_ row: TimelineEntry) -> [String]? {
        row.styledExcerpt.map { text in
            text.runs.map { run in
                "\(String(text[run.range].characters))|\(run.inlinePresentationIntent?.rawValue ?? 0)|\(run.underlineStyle == .single)"
                    + "|\(run[FeedLinkAttribute.self] ?? false)|\(run[FeedQuoteAttribute.self] ?? -1)"
            }
        }
    }

    // MARK: What decides that the feed is shown again

    @Test func aStudioFeedIsShownAgainWhenOnlyAPostsMarkupChanged() async throws {
        let before = Self.entries("<p>one <em>two</em></p>")[0], after = Self.entries("<p>one <strong>two</strong></p>")[0]
        let first = await StudioRows.make([before], names: Self.names, tints: [:], reusing: .init(), showing: [])
        let shown = try #require(first.rows)
        #expect(await StudioRows.make([before], names: Self.names, tints: [:], reusing: .init(), showing: shown).rows == nil)
        let changed = try #require(await StudioRows.make([after], names: Self.names, tints: [:], reusing: first.built, showing: shown).rows)
        #expect(changed[0].excerpt == shown[0].excerpt && changed[0].styledExcerpt != shown[0].styledExcerpt)
        let tinted = await StudioRows.make([before], names: Self.names, tints: [Self.origin: BlygTint(light: 1, dark: 2)],
                                           reusing: first.built, showing: shown)
        #expect(tinted.rows?.first?.tint == BlygTint(light: 1, dark: 2))
    }

    @Test @MainActor func theFeedIsShownAgainWhenOnlyAPostsMarkupChanged() async throws {
        let page = "https://sample.example/", id = "8a8a8a8a8a8a8a8a8a8a8a8a8a"
        func publish(_ html: String, version: Int, on fetcher: FakeFetcher) {
            let head = #""id":"\#(id)","kind":"fragment","version":\#(version),"updated":"2026-11-19T07:30:00Z""#
            fetcher.set(page + "items/index.json", .init(body: "{\"items\":[{\(head)}]}"))
            fetcher.set(page + "items/\(id).json", .init(body: "{\(head),\"created\":\"2026-11-19T07:30:00Z\",\"content_html\":\"\(html)\"}"))
        }
        let fetcher = FakeFetcher()
        fetcher.set(page + "blyg.json", .init(body: #"{"blyg":"0.4","title":"Sample"}"#))
        publish("<p>one <em>two</em></p>", version: 1, on: fetcher)
        let model = LibraryModel(store: nil, fetcher: fetcher, tokens: MemoryTokenStore(), transport: FakeTransport([:]),
                                 buildTimeline: { $0.timeline(now: feedNow, reusing: $1) })
        try await model.add("sample.example")
        await model.refreshAll()
        let shown = try #require(model.timeline.first)
        publish("<p>one <strong>two</strong></p>", version: 2, on: fetcher)
        await model.refreshAll()
        let changed = try #require(model.timeline.first)
        #expect(changed.excerpt == shown.excerpt && changed.sortDate == shown.sortDate)
        #expect(changed.styledExcerpt?.runs.contains { $0.inlinePresentationIntent == .stronglyEmphasized } == true)
        #expect(changed != shown)
    }
}
