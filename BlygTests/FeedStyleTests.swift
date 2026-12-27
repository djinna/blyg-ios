import Foundation
import SwiftUI
import Testing
@testable import Blyg

/// Intent, for every test here: "Blyglet's main feed rows keep a post's inline markdown styling: italic, bold,
/// strikethrough and inline code. A quoted passage (markdown >, not a quoted post) shows as an indented quote."
@Suite("Feed row styling")
struct FeedStyleTests {
    /// The words of each span of `html`'s own text, by style, as the row would show them after the cut.
    private func styled(_ html: String, cut: Int = 600) -> [String] {
        let text = String(HTMLText.plainText(from: html).prefix(cut))
        return HTMLText.spans(in: html, text: text).styles
            .sorted { $0.range.lowerBound < $1.range.lowerBound }
            .map { "\($0.style): \(String(Array(text)[$0.range]))" }
    }

    @Test func eachElementStudioBakesIsItsStyle() {
        #expect(styled("<p>one <em>two</em> <i>three</i></p>") == ["italic: two", "italic: three"])
        #expect(styled("<p>one <strong>two</strong> <b>three</b></p>") == ["bold: two", "bold: three"])
        #expect(styled("<p>one <s>two</s> <del>three</del> <strike>four</strike></p>")
                == ["strikethrough: two", "strikethrough: three", "strikethrough: four"])
        #expect(styled("<p>run <code>make &lt;all&gt;</code> now</p>") == ["code: make <all>"])
        // A fenced block isn't inline code.
        #expect(styled("<pre><code class=\"language-sh\">make all</code></pre>\n<p>then <code>run</code></p>") == ["code: run"])
        #expect(styled("<p>On harnesses:</p>\n<blockquote>\n<p>Keep it simple.</p>\n<p>Twice.</p>\n</blockquote>\n<p>I agree.</p>\n")
                == ["quote: Keep it simple.\nTwice."])
    }

    // `<br>`, `<section>`, `<span>` and `<img>` share first letters with the styled elements and style nothing.
    @Test func otherElementsAndCommentedOrEmptyOnesStyleNothing() {
        let html = "<section><p>a<br>b <span>c</span> <img src=\"x.png\"> <!-- <em>d</em> --> <em></em><strong> </strong><code/> e</p></section>"
        #expect(styled(html) == [])
    }

    @Test func nestedStylesEachCoverTheirOwnWords() {
        #expect(styled("<p><strong>read <em>every</em> line</strong> first</p>") == ["bold: read every line", "italic: every"])
        #expect(styled("<blockquote><p>put it into the <em>models</em>.</p></blockquote>")
                == ["quote: put it into the models.", "italic: models"])
        // The same style twice over is one stretch, to the outer element's end.
        #expect(styled("<p><em>a <i>b</i> c</em> d</p>") == ["italic: a b c"])
        #expect(styled("<p><s><a href=\"/x\">old name</a></s> new</p>") == ["strikethrough: old name"])
    }

    @Test func aStyledLinkIsOneRunThatKeepsBoth() throws {
        let html = "<p><s><a href=\"/x\">old name</a></s> new</p>"
        let spans = HTMLText.spans(in: html, text: "old name new")
        let text = try #require(HTMLText.styled("old name new", links: spans.links, styles: spans.styles))
        let first = try #require(text.runs.first)
        #expect(String(text[first.range].characters) == "old name")
        #expect(first.underlineStyle == .single)
        #expect(first.inlinePresentationIntent == .strikethrough)
    }

    // Unfinished and crossed tags after an "&", before any more words: what waits on the entity stays small.
    @Test func tagsAfterAnAmpersandAreHeldInBoundedSpace() {
        for tags in ["<em>", "<em><b></em></b>", "<a href=\"/e\"><em></a></em>", "<a href=\"/e\"><s></a>"] {
            let html = "a &" + String(repeating: tags, count: 2000) + "x"
            let text = HTMLText.plainText(from: html)
            #expect(HTMLText.linkScanWork(in: html, text: text).peakEdges <= 6, "\(tags)")
        }
        #expect(styled("a &<em><b></em></b><s>x</s>") == ["strikethrough: x"])
        #expect(styled("<p>a <b>b &</b><i></i> c</p>") == ["bold: b &"])
        // Tags held together still end one stretch before they start the next, however deep the first one was.
        #expect(styled("<p><em><em>a &</em></em><em>b</em> c</p>") == ["italic: a &", "italic: b"])
        #expect(styled("<p><em><em>a &</em><em>b</em></em> c</p>") == ["italic: a &b"])
    }

    @Test func aStyleTheCutRunsThroughIsShortenedAndOnePastItIsDropped() {
        let html = "<p>" + String(repeating: "a", count: 590) + " <em>italic words</em> <strong>later</strong></p>"
        #expect(styled(html) == ["italic: italic wo"])
        let quote = "<blockquote><p>" + String(repeating: "word ", count: 200) + "</p></blockquote>"
        let text = String(HTMLText.plainText(from: quote).prefix(600))
        #expect(HTMLText.spans(in: quote, text: text).styles == [.init(style: .quote, range: 0..<599)])
    }

    @Test func aStyleLeftOpenRunsToTheEndAndAStrayCloseIsIgnored() {
        #expect(styled("<p></em>a <em>b c</p>") == ["italic: b c"])
    }

    @Test func stylesFollowEntitiesAccentsAndAmpersands() {
        #expect(styled("<p>e&#769; <em>&ldquo;so&rdquo;</em></p>") == ["italic: “so”"])
        #expect(styled("<p>Tom &amp; <s>Jerry</s></p>") == ["strikethrough: Jerry"])
        #expect(styled("<p>AT&<em>T</em> and Fish &<b>chips</b></p>") == ["italic: T", "bold: chips"])
    }

    // Intent: replies quote a row's words, so reading a post once for its words and styles gives the words the post
    // has, at the cut too: where characters of several scalars put it far past 600 of them, and around entities.
    @Test func aStyledRowsWordsAreThoseOfItsPost() {
        let accents = "<p>" + String(repeating: "e\u{0301} <em>x</em> ", count: 300) + "</p>"
        let long = HTMLText.excerpt(from: accents, length: 600)
        #expect(long.text == String(repeating: "é x ", count: 150))
        #expect(long.styles.count == 150)
        let entities = HTMLText.excerpt(from: "<p>  Tom &amp;<em> Jerry</em>\r\n</p><p>AT&<b>T</b></p>", length: 600)
        // A CRLF in the markup is one character and not a line break, as `plainText` has it.
        #expect(entities.text == "Tom & Jerry\r\n\nAT&T")
        #expect(entities.styles.map { String(Array(entities.text)[$0.range]) } == ["Jerry", "T"])
    }

    /// A blyg of one fragment with this `content_html`, and its row in the main feed.
    private func row(_ contentHTML: String) throws -> TimelineEntry {
        let id = Fixtures.fragmentPlain
        let html = String(decoding: try JSONEncoder().encode(contentHTML), as: UTF8.self)
        let json = """
        {"blyg":"0.4","id":"\(id)","kind":"fragment","origin":"https://sample.example/","created":"2026-11-19T07:30:00Z","updated":"2026-11-19T07:30:00Z","version":1,"content_md":"x","content_html":\(html),"media":[]}
        """
        let document = try JSONDecoder().decode(ItemDocument.self, from: Data(json.utf8))
        var blyg = SavedBlyg(origin: URL(string: "https://sample.example/")!, manifest: Manifest(blyg: "0.4"), addedAt: .now)
        blyg.items[id] = SavedItem(id: id, kind: document.kind, version: 1, versionSeenAt: feedNow, document: document)
        return try #require(Library(blygs: [blyg]).timeline(now: feedNow).first)
    }

    @Test func aFeedRowCarriesItsStylesAndReadsAsBefore() throws {
        let row = try row("<p><em>Big</em> <strong><s>old</s></strong> <code>x = 1</code> <a href=\"/a\">link</a></p>")
        #expect(row.excerpt == "Big old x = 1 link")
        let styled = try #require(row.styledExcerpt)
        let runs = styled.runs.map { "\(String(styled[$0.range].characters))|\($0.inlinePresentationIntent?.rawValue ?? 0)|\($0.underlineStyle == .single)" }
        let italic = InlinePresentationIntent.emphasized.rawValue
        let struckBold = InlinePresentationIntent([.stronglyEmphasized, .strikethrough]).rawValue
        let code = InlinePresentationIntent.code.rawValue
        #expect(runs == ["Big|\(italic)|false", " |0|false", "old|\(struckBold)|false", " |0|false", "x = 1|\(code)|false",
                         " |0|false", "link|0|true"])
    }

    // A tester's report: lists lost their formatting in the main feed. The shapes are Studio's own.
    @Test func listItemsKeepTheirBulletsAndNumbers() throws {
        #expect(try row("<p>Two:</p>\n<ul>\n<li>one</li>\n<li>two</li>\n</ul>\n<p>End.</p>").excerpt == "Two:\n• one\n• two\nEnd.")
        #expect(try row("<ol start=\"6\">\n<li>six</li>\n<li value=\"9\">nine</li>\n<li>ten</li>\n</ol>").excerpt == "6. six\n9. nine\n10. ten")
        // A loose item's words are in a paragraph; the marker stays on their line.
        #expect(try row("<ol>\n<li>\n<p>one</p>\n<p>more</p>\n</li>\n<li>\n<p>two</p>\n</li>\n</ol>").excerpt == "1. one\nmore\n2. two")
        #expect(try row("<ol><li>a<ul><li>b</li></ul></li><li>c</li></ol><ul><li>d</li></ul>").excerpt == "1. a\n◦ b\n2. c\n• d")
        #expect(try row("<ul>\n<li class=\"task\"><span class=\"task-box\">☐</span> Boots</li>\n</ul>").excerpt == "☐ Boots")
    }

    @Test func anItemWithNoWordsHasNoLoneMarkerAndCommentsAndOtherTagsHaveNone() throws {
        #expect(try row("<ol><li></li><li><p></p></li><li><img src=\"a.png\"></li><li>four</li></ol>").excerpt == "4. four")
        #expect(try !row("<p>a <!-- <ul><li>b</li></ul> --> c</p>").excerpt.contains("•"))
        #expect(try row("<p>a <link> &lt;li&gt; c</p>").excerpt == "a <li> c")
        #expect(try row("<ul><li>open").excerpt == "• open")
    }

    @Test func stylesLinksAndQuotesStayOnTheirWordsBesideMarkers() throws {
        let row = try row("<ul><li><strong>bold</strong> b</li><li><a href=\"/x\">link</a></li></ul><blockquote><ul><li>said</li></ul></blockquote>")
        #expect(row.excerpt == "• bold b\n• link\n• said")
        let styled = try #require(row.styledExcerpt)
        func words(_ keep: (AttributedString.Runs.Run) -> Bool) -> [String] {
            styled.runs.filter(keep).map { String(styled[$0.range].characters) }
        }
        #expect(words { $0.inlinePresentationIntent == .stronglyEmphasized } == ["bold"])
        #expect(words { $0.underlineStyle == .single } == ["link"])
        #expect(styled.feedBlocks.filter(\.isQuote).map { String($0.text.characters) } == ["• said"])
    }

    // Studio puts a link reading "video" inside each clip, for readers that can't play it; it isn't the author's word.
    @Test func aClipIsMarkedShowsItsStillAndAddsNoWords() throws {
        let clip = "<video src=\"/m/1.p.mp4\" poster=\"/m/1.p.jpg\" controls preload=\"metadata\" playsinline><a href=\"/m/1.p.mp4\">video</a></video>"
        let words = try row("<p>Third time\n\(clip)</p>\n<p>after</p>")
        #expect(words.excerpt == "Third time\nafter" && words.hasClip)
        #expect(words.imageURL?.absoluteString == "https://sample.example/m/1.p.jpg")
        #expect(words.styledExcerpt == nil)
        let alone = try row("<p>\(clip)</p>")
        #expect(alone.excerpt.isEmpty && alone.hasClip && alone.imageURL != nil)
        // The first picture wins, and an older clip has no still.
        #expect(try row("<p><img src=\"/a.png\">\(clip)</p>").imageURL?.lastPathComponent == "a.png")
        let old = try row("<p><video src=\"/m/1.mp4\" controls><a href=\"/m/1.mp4\">video</a></video> <img src=\"/b.png\"></p>")
        #expect(old.hasClip && old.imageURL?.lastPathComponent == "b.png")
        #expect(try !row("<p>a video</p>").hasClip)
        // Studio left out the still of a clip posted by its bare path, though the address says there is one.
        let name = "media/zszrnkj7/" + String(repeating: "0f", count: 32)
        #expect(try row("<p><video src=\"https://sample.example/\(name).p.mp4\" controls></video></p>").imageURL?.absoluteString == "https://sample.example/\(name).p.jpg")
        #expect(try row("<p><video src=\"https://sample.example/\(name).mp4\" controls></video></p>").imageURL == nil)
    }

    @Test func quotedPassagesAreTheirOwnBlocksAndQuotedPostsStayOut() throws {
        let row = try row("""
            <blockquote class="blyg-transclusion" data-blyg-id="a"><p>Theirs <em>entirely</em></p></blockquote>\
            <p>Before.</p>\n<blockquote>\n<p>First <em>quote</em>.</p>\n</blockquote>\n<blockquote>\n<p>Second.</p>\n</blockquote>\n<p>After.</p>
            """)
        #expect(row.quoteCount == 1)
        let blocks = try #require(row.styledExcerpt).feedBlocks
        #expect(blocks.map { "\($0.isQuote ? "> " : "")\(String($0.text.characters))" }
                == ["Before.", "> First quote.", "> Second.", "After."])
    }

    @Test func aPostWithNothingToStyleHasNoStyledText() throws {
        #expect(try row("<p>Just words.<br>And more.</p>").styledExcerpt == nil)
    }
}
