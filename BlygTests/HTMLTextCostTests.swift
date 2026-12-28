import Foundation
import Testing
@testable import Blyg

/// Intent, for every test here: "Reading a post's HTML costs no more than its length, whatever its tags look like, and
/// reads exactly what it read before." A post of 64 KB that left its tags open used to block every launch for 20 seconds.
@Suite("Cost of reading a post's HTML")
struct HTMLTextCostTests {
    private static let origin = URL(string: "https://b.example/")!

    /// Posts whose tags are left open, or never were tags: each made reading quadratic, or could have.
    private static let odd: [(name: String, start: String, unit: String, end: String)] = [
        ("script", "", "<script>", ""), ("script with text", "", "<script>var a = 1;\n", ""),
        ("script, closing tag cut off", "", "<script>a", "</script"),
        ("style", "", "<style>", ""), ("template", "", "<template>é", ""), ("annotation", "", "<annotation>", ""),
        ("bare <", "", "<", ""), ("bare < before a tag", "", "<", "p>hi</p>"), ("raw a < b", "", "a < b, ", ""),
        ("x<y after a tag", "<p>hé</p>", "x<y ", ""), ("x<é", "", "x<é ", ""),
        ("<li ", "", "<li ", ""), ("<li><p ", "", "<li><p ", ""), ("<li><p with no words", "", "<li><p ", "></li>"),
        ("<ol><li><p with words", "<ol>", "<li><p ", ">word"),
        ("<blockquote ", "blyg-transclusion", "<blockquote ", ""), ("plain blockquotes", "<i class=blyg-transclusion>", "<blockquote>", ""),
        ("quotes in quotes", "", "<blockquote class=\"blyg-transclusion\" data-blyg-id=\"q\">", ""),
        ("quotes", "<p>me</p>", "<blockquote class=\"blyg-transclusion\" data-blyg-id=q>a</blockquote>", "<p>me</p>"),
        ("<video", "", "<video", ""), ("<video ", "", "<video ", ""), ("<video>", "", "<video>", ""),
        ("open comments", "", "<!--", ""), ("comments with >", "", "<!-- a> ", ""), ("comments", "", "<!-- a -->", ""),
        ("open quote", "", "<a href=\"x>", ""), ("open quote, no >", "", "<p title='", ""),
        ("title", "", "<title>", ""), ("</title ", "<title>", "</title ", ""), ("</titlex>", "<title>", "</titlex>", ""),
        ("<img", "", "<img", ""), ("<im", "", "<im", "<img src=a.png>"),
    ]

    /// Every way this app reads a post, now and before; what differs, or nil.
    private func difference(_ html: String) -> String? {
        func same(_ a: String, _ b: String) -> Bool { a.utf8.elementsEqual(b.utf8) } // `==` takes é and e + accent for the same
        if !same(HTMLText.plainText(from: html), OldHTMLText.plainText(from: html)) { return "plainText" }
        if !same(HTMLText.textContent(from: html), OldHTMLText.textContent(from: html)) { return "textContent" }
        let own = HTMLText.withoutTransclusions(html), oldOwn = OldHTMLText.withoutTransclusions(html)
        if !same(own.html, oldOwn.html) || own.quotes != oldOwn.quotes { return "withoutTransclusions" }
        let row = HTMLText.forRow(html), oldRow = OldHTMLText.forRow(html)
        if !same(row.html, oldRow.html) || row.hasClip != oldRow.hasClip { return "forRow" }
        if HTMLText.firstImageURL(in: html, origin: Self.origin) != OldHTMLText.firstImageURL(in: html, origin: Self.origin) { return "firstImageURL" }
        for length in [20, 600] {
            let new = HTMLText.excerpt(from: html, length: length), old = OldHTMLText.excerpt(from: html, length: length)
            if !same(new.text, old.text) || new.links.map(\.range) != old.links.map(\.range)
                || new.styles.map(\.range) != old.styles.map(\.range)
                || new.styles.map({ "\($0.style)" }) != old.styles.map({ "\($0.style)" }) { return "excerpt" }
        }
        let page = QuoteSources.annotate(html, ownOrigin: Self.origin) { .init(title: "\($0) \($1)", page: $0) }
        let oldPage = OldQuoteSources.annotate(html, ownOrigin: Self.origin) { .init(title: "\($0) \($1)", page: $0) }
        if !same(page, oldPage) { return "annotate" }
        if QuoteSources.quoted(in: html, ownOrigin: Self.origin) != OldQuoteSources.quoted(in: html, ownOrigin: Self.origin) { return "quoted" }
        return nil
    }

    @Test func oddPostsReadAsBefore() {
        for post in Self.odd {
            for count in [1, 2, 7, 60] {
                let html = post.start + String(repeating: post.unit, count: count) + post.end
                #expect(difference(html) == nil, "\(post.name), \(count) times")
            }
        }
        // Foundation takes neither for "<img": an accent on the "g", and a sign that joins the "<".
        #expect(difference("<p>é</p><img\u{301} src=a.png><img src=b.png>") == nil)
        #expect(difference("<p>\u{600}<img src=a.png></p><img src=b.png>") == nil)
    }

    /// The pattern that finds an item's first words gives up on hundreds of thousands of blanks, and the item gets no number.
    /// Of items started inside one another's blocks, the first near enough to the words gets one.
    @Test func anItemWithTooManyBlanksReadsAsBefore() {
        func same(_ html: String) -> Bool { HTMLText.forRow(html).html.utf8.elementsEqual(OldHTMLText.forRow(html).html.utf8) }
        let blanks = String(repeating: " ", count: 45_000)
        #expect(same("<ol><li>" + String(repeating: blanks, count: 10) + "word</li></ol>"))
        #expect(same("<ol><li>" + String(repeating: "<p <li>" + blanks, count: 10) + "word</li><li>next</li></ol>"))
        #expect(same("<ol><li>" + String(repeating: "<p <li>" + blanks, count: 10) + "</li><li>next</li></ol>"))
    }

    /// Random posts put together from tags, halves of tags, entities, blanks and letters that join.
    @Test(arguments: 1...4) func randomPostsReadAsBefore(seed: UInt64) {
        let pieces = Self.odd.flatMap { [$0.unit, $0.end] } + [
            ">", "</", "/", "=", "\"", "'", "<p>", "</p>", "<br/>", "<div>", "<h2 id=x>", "</h2>", "<LI class=\"task\">", "<li value=\"7\">", "</li>",
            "<ul>", "<ol start=3>", "</ul>", "</ol>", "</script>", "</SCRIPT >", "</style>", "</template>", "-->", "<!-->",
            "<video src=\"media/a/\(String(repeating: "a", count: 64)).p.mp4\">", "<VIDEO poster='p.jpg'>", "</video>", "<img src=\"/a.jpg\">",
            "<IMG src=b.png", "<img alt='>' src=c.png>", "</title>", "<blockquote data-blyg-origin=\"https://o.example/\">",
            "<blockquote class=\"x blyg-transclusion blyg-partial\" data-blyg-id=r data-blyg-origin=\"https://z.example/\">", "</blockquote>",
            "</blockquote >", "<bloc\u{212A}quote>", "<\u{FB01}gure>", "<a href=\"https://x.example/\">", "<a>", "</a>", "<em>", "</em>", "<strong>",
            "</strong>", "<code>", "</code>", "<pre>", "</pre>", "&amp;", "&", ";", "&#x1F600;", "&#769;", "&nbsp;", " ", "\n", "\t", "\r\n", "\u{A0}",
            "\u{2003}", "\u{B}", "\u{85}", "\u{200B}", "word", "é", "e\u{301}", "\u{301}", "\u{338}", "\u{200D}", "\u{600}", "👩‍👩‍👧", "🇺🇸", "🇺",
            "<![CDATA[", "]]>", "<!---->", "\u{0}", "<li\n>", "\r\n<li>\r\n", "title='a\"b'", "title=\"a>b\"", "\"'\"", ">\u{301}", "\"\u{301}", "&#0;", "&#xD;",
            "<li title=\"" + String(repeating: "ab > c' ", count: 100) + "\">", "<a href='" + String(repeating: "x/", count: 200),
        ]
        var random = MarkupRandom(state: seed)
        for _ in 0..<250 {
            // Every third draws on a few pieces only, so that the same ones meet often.
            let from = random.next() % 3 == 0 ? (0..<4).map { _ in pieces.randomElement(using: &random)! } : pieces
            let html = (0..<Int.random(in: 1...40, using: &random)).map { _ in from.randomElement(using: &random)! }.joined()
            #expect(difference(html) == nil, "\(html.debugDescription)")
        }
    }

    /// Without the fix, the searches that find nothing grow with the post, each of them as long as the rest of it.
    @Test func anOpenTagIsLookedForOnce() {
        for post in Self.odd {
            let html = post.start + String(repeating: post.unit, count: 500) + post.end
            let work = HTMLText.scanWork(in: html)
            #expect(work.fruitless <= 8, "\(post.name)")
            #expect(work.leads <= html.utf16.count, "\(post.name)")
        }
    }

    /// The patterns look for tags only where one can end.
    @Test func patternsStopAtTheLastTagEnd() {
        #expect(HTMLText.tagRange(of: "<li <li <li ") == NSRange(location: 0, length: 0))
        #expect(HTMLText.tagRange(of: "<p>é 😀</p> x<li <li ") == NSRange(location: 0, length: 11))
    }
}

/// The same numbers on every run, from a seed.
private struct MarkupRandom: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
