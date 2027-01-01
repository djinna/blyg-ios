#if DEBUG
import Foundation
import Synchronization

/// A fictional blyg for tests and screenshots: https://sample.example/ (a reserved domain).
/// It reproduces the shapes met on live blygs, not their content: URLs with a leading space,
/// several versions of one item, a thread with a baked quote, a withdrawn item, an unknown kind,
/// and an index entry that doesn't parse. A second, unfollowed blyg at https://elsewhere.example/blyg/ (path-mounted)
/// holds one post the thread links to, for quote cards, and a thread. A third, at https://replies.example/, holds one
/// reply to that post and one thread quoting that thread. A plain RSS feed at https://feeds.example/feed.xml (not a
/// blyg, spec §13.6) is on Sample Notes' blogroll, for following plain feeds.
nonisolated enum Fixtures {
    static let origin = URL(string: "https://sample.example/")!
    /// "Now" for the fixture blyg, a day after its newest post: what the main feed's window is measured from
    /// when the app runs on fixtures, so every post here stays inside it whatever the real date.
    static let now = BlygDate.parse("2026-11-20T12:00:00Z")!

    static let fragmentEdited = "1f1f1f1f1f1f1f1f1f1f1f1f1f"
    static let fragmentPlain = "2f2f2f2f2f2f2f2f2f2f2f2f2f"
    static let thread = "3t3t3t3t3t3t3t3t3t3t3t3t3t"
    static let withdrawn = "4w4w4w4w4w4w4w4w4w4w4w4w4w"
    static let unknownKind = "5p5p5p5p5p5p5p5p5p5p5p5p5p"
    static let elsewhereOrigin = URL(string: "https://elsewhere.example/blyg/")!
    static let elsewherePost = "7e7e7e7e7e7e7e7e7e7e7e7e7e"
    static let elsewhereThread = "9t9t9t9t9t9t9t9t9t9t9t9t9t"
    static let stylesOrigin = URL(string: "https://styles.example/")!
    static let plainFeedURL = URL(string: "https://feeds.example/feed.xml")!
    static let repliesOrigin = URL(string: "https://replies.example/")!
    static let reply = "8r8r8r8r8r8r8r8r8r8r8r8r8r"
    static let quoting = "6q6q6q6q6q6q6q6q6q6q6q6q6q"
    static let hosts: Set<String> = ["sample.example", "elsewhere.example", "replies.example", "styles.example", "blygger.com", "feeds.example"]

    struct Response: Sendable {
        var status: Int
        var contentType: String
        var body: String
    }

    static let manifest = """
    {"blyg":"0.4","level":2,"generator":"sample-client/1.0","site":" https://sample.example/","title":"Sample Notes",\
    "author":{"name":"Sam Sample","bio":"A fictional blyg for tests.","links":[]},"feed":"feed.xml",\
    "items":"items/index.json","updated":"2026-11-19T10:00:00Z","webmention":"webmention","blogroll":"blogroll.opml"}
    """

    /// Sample Notes' blogroll (§11): the second fixture blyg, listed twice (once in a folder), the blyg itself,
    /// a plain RSS feed that answers, and one on a host nobody answers for.
    static let blogroll = """
    <?xml version="1.0" encoding="UTF-8"?>
    <opml version="2.0"><head><title>Sample Notes — blogroll</title></head><body>
    <outline type="rss" text="Elsewhere Journal" title="Elsewhere Journal" xmlUrl="https://elsewhere.example/blyg/feed.xml" htmlUrl="https://elsewhere.example/blyg/"/>
    <outline type="rss" text="Sample Notes" xmlUrl="https://sample.example/feed.xml" htmlUrl="https://sample.example/"/>
    <outline text="Friends"><outline type="rss" text="Elsewhere again" xmlUrl="https://elsewhere.example/blyg/feed.xml"/>
    <outline type="rss" text="A plain feed" xmlUrl="https://plain.example/feed" htmlUrl="https://plain.example/feed"/></outline>
    <outline type="rss" text="Field Notes" xmlUrl="https://feeds.example/feed.xml" htmlUrl="https://feeds.example/"/>
    <outline text="No feed here"/>
    </body></opml>
    """

    static let index = """
    {"updated":"2026-11-19T10:00:00Z","items":[
    {"id":"\(thread)","kind":"thread","created":"2026-11-19T09:58:00Z","updated":"2026-11-19T10:00:00Z","version":1},
    {"id":"\(fragmentEdited)","kind":"fragment","created":"2026-11-18T08:00:00Z","updated":"2026-11-18T09:00:00Z","version":2},
    {"id":"\(withdrawn)","kind":"withdrawn","created":"2026-11-10T08:00:00Z","updated":"2026-11-17T12:00:00Z","version":3},
    {"id":"\(unknownKind)","kind":"poll","created":"2026-11-16T08:00:00Z","updated":"2026-11-16T08:00:00Z","version":1},
    {"id":5,"kind":"fragment"},
    {"id":"\(fragmentPlain)","kind":"fragment","created":"2026-11-15T07:30:00Z","updated":"2026-11-15T07:30:00Z","version":1}
    ]}
    """

    static let fragmentEditedDocument = """
    {"blyg":"0.4","id":"\(fragmentEdited)","kind":"fragment","origin":" https://sample.example/","page":"f/\(fragmentEdited)/",\
    "author":{"name":"Sam Sample","url":" https://sample.example/","sig":{"alg":"none"}},\
    "created":"2026-11-18T08:00:00Z","updated":"2026-11-18T09:00:00Z","version":2,\
    "content_md":"Reading about [print on demand](https://example.org/print) again. Margins matter more than fonts.",\
    "content_html":"<p>Reading about <a href=\\"https://example.org/print\\">print on demand</a> again. Margins matter more than fonts.</p>\\n<p><img src=\\"https://sample.example/media/spread.png\\" alt=\\"a page spread\\"></p>\\n",\
    "content_hash":"sha256:0000000000000000000000000000000000000000000000000000000000000000",\
    "media":[{"url":"media/spread.png","mime":"image/png","alt":"a page spread"}],\
    "changelog":[{"version":1,"at":"2026-11-18T08:00:00Z","note":null,"pinned":true},{"version":2,"at":"2026-11-18T09:00:00Z","note":"added the link"}]}
    """

    static let fragmentPlainDocument = """
    {"blyg":"0.4","id":"\(fragmentPlain)","kind":"fragment","origin":"https://sample.example/","page":"f/\(fragmentPlain)/",\
    "created":"2026-11-15T07:30:00Z","updated":"2026-11-15T07:30:00Z","version":1,\
    "content_md":"First post. Does anyone still read RSS & does it matter?",\
    "content_html":"<p>First post. Does anyone still read RSS &amp; does it matter?</p>\\n",\
    "content_hash":"sha256:0000000000000000000000000000000000000000000000000000000000000000","media":[],\
    "changelog":[{"version":1,"at":"2026-11-15T07:30:00Z","note":null}]}
    """

    static let threadDocument = """
    {"blyg":"0.4","id":"\(thread)","kind":"thread","origin":"https://sample.example/","page":"t/\(thread)/",\
    "author":{"name":"Sam Sample"},"created":"2026-11-19T09:58:00Z","updated":"2026-11-19T10:00:00Z","version":1,\
    "content_md":"Two notes, one thought.\\n\\n![[\(fragmentEdited)]]\\n\\nBoth are about pace.",\
    "content_html":"<p>Two notes, one thought.</p>\\n<blockquote class=\\"blyg-transclusion\\" data-blyg-id=\\"\(fragmentEdited)\\"><p>Reading about print on demand again. Margins matter more than fonts.</p></blockquote>\\n<p>Both are about pace.</p>\\n<p>Elsewhere <a href=\\"https://elsewhere.example/blyg/f/\(elsewherePost)/\\">someone</a> said so too, and <a href=\\"https://sample.example/f/\(withdrawn)/\\">I took back</a> what I said <a href=\\"https://example.org/pace\\">here</a>.</p>\\n",\
    "content_hash":"sha256:0000000000000000000000000000000000000000000000000000000000000000","media":[],\
    "transclusions":[{"id":"\(fragmentEdited)","version":2}],\
    "stub_of":{"origin":"https://sample.example/","id":"\(fragmentPlain)","version":1,"cited":{"source":"Sample Notes","excerpt":"First post. Does anyone still read RSS & does it matter?","retrieved":"2026-11-19T09:58:00Z"}},\
    "changelog":[{"version":1,"at":"2026-11-19T10:00:00Z","note":null}]}
    """

    static let withdrawnDocument = """
    {"blyg":"0.4","id":"\(withdrawn)","kind":"withdrawn","origin":"https://sample.example/","page":"f/\(withdrawn)/",\
    "created":"2026-11-10T08:00:00Z","updated":"2026-11-17T12:00:00Z","version":3,"content_md":"","content_html":"",\
    "content_hash":"sha256:e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855","media":[],\
    "changelog":[{"version":1,"at":"2026-11-10T08:00:00Z","note":null},{"version":2,"at":"2026-11-11T08:00:00Z","note":null},{"version":3,"at":"2026-11-17T12:00:00Z","note":"taking this back"}]}
    """

    static let unknownKindDocument = """
    {"blyg":"0.4","id":"\(unknownKind)","kind":"poll","origin":"https://sample.example/","created":"2026-11-16T08:00:00Z",\
    "updated":"2026-11-16T08:00:00Z","version":1,"content_md":"?","content_html":"<p>?</p>","media":[],"changelog":[]}
    """

    static let feed = """
    <?xml version="1.0" encoding="UTF-8"?>
    <rss version="2.0" xmlns:blyg="https://blygger.org/ns/0.1"><channel><title>Sample Notes</title>
    <link> https://sample.example/</link><description>A fictional blyg for tests.</description>
    <blyg:manifest> https://sample.example/blyg.json</blyg:manifest></channel></rss>
    """

    /// A plain RSS 2.0 feed, not a blyg: an HTML description, a CDATA one, an `<atom:link rel="self">` that isn't the
    /// entry's page, and an RFC 822 date in each of two spellings.
    static let plainFeed = """
    <?xml version="1.0" encoding="UTF-8"?>
    <rss version="2.0" xmlns:atom="http://www.w3.org/2005/Atom"><channel><title>Field Notes</title>
    <link>https://feeds.example/</link><description>A fictional blog with a plain feed.</description>
    <atom:link href="https://feeds.example/feed.xml" rel="self" type="application/rss+xml"/>
    <item><title>Notes on pressing flowers</title><link>https://feeds.example/2026/11/pressing-flowers</link>
    <guid isPermaLink="false">fieldnotes-102</guid><pubDate>Thu, 19 Nov 2026 15:30:00 GMT</pubDate>
    <description>&lt;p&gt;Two weeks under a dictionary is &lt;em&gt;about right&lt;/em&gt; for most petals.&lt;/p&gt;&lt;p&gt;Ferns take longer.&lt;/p&gt;</description></item>
    <item><title>A walk along the canal</title><link>https://feeds.example/2026/11/canal-walk</link>
    <guid>https://feeds.example/2026/11/canal-walk</guid><pubDate>Tue, 17 Nov 2026 08:05:00 +0000</pubDate>
    <description><![CDATA[<p>Herons, two of them, and a lock keeper who knew their names.</p>]]></description></item>
    </channel></rss>
    """

    static let elsewhereManifest = """
    {"blyg":"0.4","title":"Elsewhere Journal","author":{"name":"Eli Elsewhere"},"items":"items/index.json"}
    """

    static let elsewhereDocument = """
    {"blyg":"0.4","id":"\(elsewherePost)","kind":"fragment","origin":"https://elsewhere.example/blyg/","page":"f/\(elsewherePost)/",\
    "author":{"name":"Eli Elsewhere"},"created":"2026-11-17T14:00:00Z","updated":"2026-11-17T14:00:00Z","version":1,\
    "content_md":"Slow is a feature.","content_html":"<p>Slow is a feature. A feed you can finish is a feed you can trust.</p><p><img src=\\"media/x.png\\"></p>",\
    "media":[],"changelog":[{"version":1,"at":"2026-11-17T14:00:00Z","note":null}]}
    """

    static let elsewhereIndex = """
    {"items":[{"id":"\(elsewhereThread)","kind":"thread","created":"2026-11-18T16:00:00Z","updated":"2026-11-18T16:00:00Z","version":1},
    {"id":"\(elsewherePost)","kind":"fragment","created":"2026-11-17T14:00:00Z","updated":"2026-11-17T14:00:00Z","version":1}]}
    """

    /// A thread: its page is `t/…`, and the `f/…` address of the same id is nobody's.
    static let elsewhereThreadDocument = """
    {"blyg":"0.4","id":"\(elsewhereThread)","kind":"thread","origin":"https://elsewhere.example/blyg/","page":"t/\(elsewhereThread)/",\
    "author":{"name":"Eli Elsewhere"},"created":"2026-11-18T16:00:00Z","updated":"2026-11-18T16:00:00Z","version":1,\
    "content_md":"A feed can end. Mine does, every evening.","content_html":"<p>A feed can end. Mine does, every evening.</p>\\n",\
    "media":[],"transclusions":[],"changelog":[{"version":1,"at":"2026-11-18T16:00:00Z","note":null}]}
    """

    static let repliesManifest = """
    {"blyg":"0.4","title":"Reply Notes","author":{"name":"Rae Reply"},"items":"items/index.json"}
    """

    static let repliesIndex = """
    {"items":[{"id":"\(quoting)","kind":"thread","created":"2026-11-19T13:00:00Z","updated":"2026-11-19T13:00:00Z","version":1},
    {"id":"\(reply)","kind":"thread","created":"2026-11-19T12:00:00Z","updated":"2026-11-19T12:00:00Z","version":1}]}
    """

    /// A reply as Studio publishes one when it doesn't hold the post it answers: `cited.url` is that post's data
    /// document, not its page, and there's no excerpt. Shape read from a reply on the sandbox blyg.
    static let replyDocument = """
    {"blyg":"0.4","id":"\(reply)","kind":"thread","origin":"https://replies.example/","page":"t/\(reply)/",\
    "author":{"name":"Rae Reply"},"created":"2026-11-19T12:00:00Z","updated":"2026-11-19T12:00:00Z","version":1,\
    "content_md":"And you can see where it ends.","content_html":"<p>And you can see where it ends.</p>\\n","media":[],\
    "stub_of":{"origin":"https://elsewhere.example/blyg/","id":"\(elsewherePost)","version":1,\
    "cited":{"source":"Elsewhere Journal","url":"https://elsewhere.example/blyg/items/\(elsewherePost).json","retrieved":"2026-11-19T12:00:00Z"}},\
    "changelog":[{"version":1,"at":"2026-11-19T12:00:00Z","note":null}]}
    """

    /// A thread quoting a thread on a blyg that Reply Notes' reader may not follow. Shapes from Studio 0.65's own code:
    /// the baked quote names its id, version and origin (`transclusion.ts`), and `transclusions[]` carries the
    /// citation frozen at publish, whose `url` is the quoted post's page as Studio held it (`stub.ts`, spec §5.9, §10.3).
    static let quotingDocument = """
    {"blyg":"0.4","id":"\(quoting)","kind":"thread","origin":"https://replies.example/","page":"t/\(quoting)/",\
    "author":{"name":"Rae Reply"},"created":"2026-11-19T13:00:00Z","updated":"2026-11-19T13:00:00Z","version":1,\
    "content_md":"Eli on endings:\\n\\n![[\(elsewhereThread)]]\\n\\nMine ends at noon.",\
    "content_html":"<p>Eli on endings:</p>\\n<blockquote class=\\"blyg-transclusion\\" data-blyg-id=\\"\(elsewhereThread)\\" data-blyg-version=\\"1\\" data-blyg-origin=\\"https://elsewhere.example/blyg/\\">\\n<p>A feed can end. Mine does, every evening.</p>\\n</blockquote>\\n<p>Mine ends at noon.</p>\\n",\
    "media":[],"transclusions":[{"id":"\(elsewhereThread)","version":1,"origin":"https://elsewhere.example/blyg/",\
    "cited":{"source":"Elsewhere Journal","author":"Eli Elsewhere","excerpt":"A feed can end. Mine does, every evening.",\
    "url":"https://elsewhere.example/blyg/t/\(elsewhereThread)/","retrieved":"2026-11-19T13:00:00Z"}}],\
    "changelog":[{"version":1,"at":"2026-11-19T13:00:00Z","note":null}]}
    """

    /// A blyg whose posts carry inline styling and markdown quotes, in the HTML Studio bakes for them: italics over a
    /// line break, a struck word after a quoted post, a quoted passage with words around it, and nested bold, code
    /// and italics. Its own blyg, so the other fixtures' feeds stay as they are.
    static let stylesManifest = """
    {"blyg":"0.4","title":"Margin Notes","author":{"name":"Mo Margin"},"items":"items/index.json"}
    """

    /// Id, kind, hour of 2026-11-19 it was posted, and its `content_html` as a JSON string body. Newest first.
    static let styledPosts: [(id: String, kind: String, hour: Int, html: String)] = [
        ("1a1a1a1a1a1a1a1a1a1a1a1a1a", "fragment", 18,
         #"<p>Stormy, so more time inside.<br>\n<em>Cross-posted from the sandbox.</em></p>\n"#),
        ("2b2b2b2b2b2b2b2b2b2b2b2b2b", "thread", 17,
         #"<blockquote class=\"blyg-transclusion\" data-blyg-id=\"7e7e7e7e7e7e7e7e7e7e7e7e7e\">\n<p>Someone else's <em>words</em>.</p>\n</blockquote>\n<p>Specs are for <s>insects</s> agents.</p>\n"#),
        ("3c3c3c3c3c3c3c3c3c3c3c3c3c", "fragment", 16,
         #"<p>On harnesses:</p>\n<blockquote>\n<p>Get behind a simple open standard, and put the energy into the <em>models</em>.</p>\n</blockquote>\n<p>I agree.</p>\n"#),
        ("4d4d4d4d4d4d4d4d4d4d4d4d4d", "fragment", 15,
         #"<p><strong>Ship it</strong> with <code>make release</code>, <del>not</del> and <strong>read <em>every</em> line</strong> first.</p>\n"#),
        ("7a7a7a7a7a7a7a7a7a7a7a7a7a", "fragment", 17,
         #"<p>Read <em><a href=\"https://example.org/margins\">the margins essay</a></em> first.</p>\n"#),
        ("8b8b8b8b8b8b8b8b8b8b8b8b8b", "fragment", 16,
         #"<blockquote>\n<p>Nothing here but the quoted line.</p>\n</blockquote>\n"#),
        // Two posts longer than a row shows, the same but for the quote: the rows should end up about as tall.
        ("5e5e5e5e5e5e5e5e5e5e5e5e5e", "fragment", 14,
         #"<p>A long quoted one.</p>\n<blockquote>\n<p>\#(longWords)</p>\n</blockquote>\n<p>\#(longWords)</p>\n"#),
        ("6f6f6f6f6f6f6f6f6f6f6f6f6f", "fragment", 13,
         #"<p>A long plain one.</p>\n<p>\#(longWords)</p>\n<p>\#(longWords)</p>\n"#),
        // More one-line blocks than a row holds, so whole blocks are left out and the row needs its own ellipsis.
        ("9c9c9c9c9c9c9c9c9c9c9c9c9c", "fragment", 12,
         #"<p>Many short ones.</p>\n\#(shortBlocks)"#),
        // Lists as Studio writes them (a digest that goes on from 6, a loose item, a nested list, a task), and a clip.
        ("a2a2a2a2a2a2a2a2a2a2a2a2a2", "fragment", 11,
         #"<p>For the walk:</p>\n<ul>\n<li>Ferns, <em>pressed</em></li>\n<li>\n<p>A lens</p>\n<ul>\n<li>and its cloth</li>\n</ul>\n</li>\n</ul>\n<ol start=\"6\">\n<li>Up the lane</li>\n<li><a href=\"https://example.org/lock\">Past the lock</a></li>\n</ol>\n<ul>\n<li class=\"task\"><span class=\"task-box\">☐</span> Boots</li>\n</ul>\n"#),
        ("b3b3b3b3b3b3b3b3b3b3b3b3b3", "fragment", 10,
         #"<p>Herons at the lock\n<video src=\"media/h/1.p.mp4\" poster=\"media/h/1.p.jpg\" controls preload=\"metadata\" playsinline><a href=\"media/h/1.p.mp4\">video</a></video></p>\n"#),
        // The same words with a photo and without: the photo must not take the words' room.
        ("c4c4c4c4c4c4c4c4c4c4c4c4c4", "fragment", 9,
         #"<p>With a photo. \#(longWords)</p>\n<p><img src=\"media/h/2.p.jpg\" alt=\"\"></p>\n"#),
        ("d5d5d5d5d5d5d5d5d5d5d5d5d5", "fragment", 8, #"<p>Only words, no. \#(longWords)</p>\n"#),
    ]

    private static let shortBlocks = String(repeating: #"<blockquote>\n<p>Quoted.</p>\n</blockquote>\n<p>Said.</p>\n"#, count: 10)

    private static let longWords = String(repeating: "A feed you can finish is a feed you can trust. ", count: 6)

    private static var styledResponses: [String: Response] {
        func at(_ hour: Int) -> String { "2026-11-19T\(hour):00:00Z" }
        let base = stylesOrigin.absoluteString
        let entries = styledPosts.map {
            #"{"id":"\#($0.id)","kind":"\#($0.kind)","created":"\#(at($0.hour))","updated":"\#(at($0.hour))","version":1}"#
        }
        var responses = [
            base + "blyg.json": Response(status: 200, contentType: "application/json", body: stylesManifest),
            base + "items/index.json": Response(status: 200, contentType: "application/json",
                                                body: #"{"items":[\#(entries.joined(separator: ","))]}"#),
        ]
        for post in styledPosts {
            let body = #"{"blyg":"0.4","id":"\#(post.id)","kind":"\#(post.kind)","origin":"\#(base)","created":"\#(at(post.hour))","updated":"\#(at(post.hour))","version":1,"content_md":"x","content_html":"\#(post.html)","media":[],"changelog":[]}"#
            responses[base + "items/\(post.id).json"] = Response(status: 200, contentType: "application/json", body: body)
        }
        return responses
    }

    /// blygger.com's directory (`Directory`), in its real shape: the two fixture blygs, and one whose author is null.
    static let directory = """
    {"version":1,"directory":"https://blygger.com/","generated":"2026-11-20T12:00:00.000Z","blygs":[\
    {"origin":"https://elsewhere.example/blyg/","title":"Elsewhere Journal","home":"https://elsewhere.example/blyg/",\
    "author":{"name":"Eli Elsewhere","url":"https://elsewhere.example/"},"activity":{"level":"medium","lastPost":"2026-11-17T14:00:00.000Z"}},\
    {"origin":"https://sample.example/","title":"Sample Notes","author":{"name":"Sam Sample"},\
    "activity":{"level":"high","lastPost":"2026-11-19T09:00:00.000Z"}},\
    {"origin":"https://quiet.example/blyg/","title":"Quiet Field","author":null,"activity":{"level":null,"lastPost":null}}]}
    """

    static let responses: [String: Response] = [
        "https://blygger.com/blygs.json": Response(status: 200, contentType: "application/json", body: directory),
        "https://elsewhere.example/blyg/blyg.json": Response(status: 200, contentType: "application/json", body: elsewhereManifest),
        "https://elsewhere.example/blyg/items/index.json": Response(status: 200, contentType: "application/json", body: elsewhereIndex),
        "https://elsewhere.example/blyg/items/\(elsewherePost).json": Response(status: 200, contentType: "application/json", body: elsewhereDocument),
        "https://elsewhere.example/blyg/items/\(elsewhereThread).json": Response(status: 200, contentType: "application/json", body: elsewhereThreadDocument),
        "https://feeds.example/feed.xml": Response(status: 200, contentType: "application/rss+xml", body: plainFeed),
        "https://replies.example/blyg.json": Response(status: 200, contentType: "application/json", body: repliesManifest),
        "https://replies.example/items/index.json": Response(status: 200, contentType: "application/json", body: repliesIndex),
        "https://replies.example/items/\(reply).json": Response(status: 200, contentType: "application/json", body: replyDocument),
        "https://replies.example/items/\(quoting).json": Response(status: 200, contentType: "application/json", body: quotingDocument),
        "https://sample.example/blyg.json": Response(status: 200, contentType: "application/json", body: manifest),
        "https://sample.example/blogroll.opml": Response(status: 200, contentType: "text/x-opml", body: blogroll),
        "https://sample.example/feed.xml": Response(status: 200, contentType: "application/rss+xml", body: feed),
        "https://sample.example/items/index.json": Response(status: 200, contentType: "application/json", body: index),
        "https://sample.example/items/\(fragmentEdited).json": Response(status: 200, contentType: "application/json", body: fragmentEditedDocument),
        "https://sample.example/items/\(fragmentPlain).json": Response(status: 200, contentType: "application/json", body: fragmentPlainDocument),
        "https://sample.example/items/\(thread).json": Response(status: 200, contentType: "application/json", body: threadDocument),
        "https://sample.example/items/\(withdrawn).json": Response(status: 200, contentType: "application/json", body: withdrawnDocument),
        "https://sample.example/items/\(unknownKind).json": Response(status: 200, contentType: "application/json", body: unknownKindDocument),
    ]

    /// A pretend Studio owner API for sample.example, answering the calls the composer makes.
    /// Bodies follow the shapes the real API returned on the sandbox blyg (Studio 0.65.0).
    static let fixtureToken = "fixture-token"
    /// What `GET /capabilities` lists for a token with the read, draft and publish permissions, cut to the operations
    /// Blyglet calls (each route's required permission in Studio 0.80.0's `routes.ts`).
    static let postingOperations = #"["createItem","getCapabilities","listContacts","listSubscriptions","preview","publishItem","updateItem","uploadMedia"]"#
    /// The same for a token with only the read permission (`-readOnlyToken`).
    static let readOperations = #"["getCapabilities","listContacts","listSubscriptions"]"#
    /// With `-studioFeeds`: the operations of a token that can also read Studio's feeds, and with manage, change them.
    static let readingOperations = #"["createItem","getCapabilities","listContacts","listHoppers","listReading","listSubscriptions","preview","publishItem","updateItem","uploadMedia"]"#
    static let manageOperations = #"["createItem","createSubscription","deleteSubscription","getCapabilities","listContacts","listHoppers","listReading","listSubscriptions","pollAllSubscriptions","preview","publishItem","updateItem","uploadMedia"]"#
    static let draftId = "6d6d6d6d6d6d6d6d6d6d6d6d6d"
    /// The owner's own public post in the fixture Studio's hopper. Studio's first answer for it whole fails, as one over a
    /// dropped connection would, and the next one doesn't, so a UI test can try again.
    static let ownPostId = "7e7e7e7e7e7e7e7e7e7e7e7e7e"
    private static let ownPostAsked = Mutex(0)
    static let apiResponses: [String: Response] = [
        "GET https://sample.example/api/capabilities": Response(status: 200, contentType: "application/json", body: """
            {"contractVersion":"5.14.0","endpoints":{"publicBase":"https://sample.example","studio":"https://sample.example/studio","api":"https://sample.example/api"},"operations":\(postingOperations)}
            """),
        // The Studio follows the second fixture blyg, for the launch retry's UI test.
        "GET https://sample.example/api/subscriptions": Response(status: 200, contentType: "application/json", body: """
            {"items":[{"id":"sub-elsewhere","kind":"blyg","origin":"https://elsewhere.example/blyg/","title":"Elsewhere Journal"}],"page":{"limit":100,"nextCursor":null}}
            """),
        // Fictional people, in the shape Studio's `listContacts` answers, sorted by handle.
        "GET https://sample.example/api/contacts": Response(status: 200, contentType: "application/json", body: """
            {"contacts":[\
            {"id":"c1c1c1c1c1c1c1c1c1c1c1c1c1","handle":"ada","name":"Ada Example","url":"https://ada.example/","ids":[],"created":"2026-11-19T10:00:00Z","updated":"2026-11-19T10:00:00Z"},\
            {"id":"c2c2c2c2c2c2c2c2c2c2c2c2c2","handle":"alan","name":"Alan Placeholder","url":"https://alan.example/","ids":[],"created":"2026-11-19T10:00:00Z","updated":"2026-11-19T10:00:00Z"},\
            {"id":"c3c3c3c3c3c3c3c3c3c3c3c3c3","handle":"grace","name":"Grace Sample","url":"https://grace.example/","ids":[],"created":"2026-11-19T10:00:00Z","updated":"2026-11-19T10:00:00Z"}]}
            """),
        // Two more blygs to post from (`-alsoConnect`): one with a book of its own, and one whose Studio has no
        // contacts route, like those before 0.55.0.
        "GET https://replies.example/api/capabilities": Response(status: 200, contentType: "application/json", body: """
            {"contractVersion":"7.7.0","endpoints":{"publicBase":"https://replies.example","studio":"https://replies.example/studio","api":"https://replies.example/api"},"operations":\(postingOperations)}
            """),
        "GET https://replies.example/api/contacts": Response(status: 200, contentType: "application/json", body: """
            {"contacts":[{"id":"c4c4c4c4c4c4c4c4c4c4c4c4c4","handle":"abe","name":"Abe Replies","url":"https://abe.example/","ids":[],"created":"2026-11-19T10:00:00Z","updated":"2026-11-19T10:00:00Z"}]}
            """),
        "GET https://elsewhere.example/blyg/api/capabilities": Response(status: 200, contentType: "application/json", body: """
            {"contractVersion":"5.14.0","endpoints":{"publicBase":"https://elsewhere.example/blyg","studio":"https://elsewhere.example/blyg/studio","api":"https://elsewhere.example/blyg/api"},"operations":\(postingOperations)}
            """),
        "POST https://sample.example/api/items": Response(status: 201, contentType: "application/json", body: """
            {"id":"\(draftId)","revision":1,"kind":"fragment","status":"draft","created":"2026-11-20T21:37:10Z","updated":"2026-11-20T21:37:10Z","version":0,"contentMd":"Hello","dirty":true,"stubOf":null,"forkedFrom":null,"forkCite":null,"provenance":[],"responses":"default","highlight":"default"}
            """),
        "POST https://sample.example/api/media": Response(status: 201, contentType: "application/json", body: """
            {"id":"m1m1m1m1","url":"https://sample.example/media/m1m1m1m1/0000.jpg","mime":"image/jpeg","revision":2}
            """),
        "PATCH https://sample.example/api/items/\(draftId)": Response(status: 200, contentType: "application/json", body: """
            {"id":"\(draftId)","revision":3,"kind":"fragment","status":"draft","created":"2026-11-20T21:37:10Z","updated":"2026-11-20T21:37:12Z","version":0,"contentMd":"Hello","dirty":true,"stubOf":null,"forkedFrom":null,"forkCite":null,"provenance":[],"responses":"default","highlight":"default"}
            """),
        "POST https://sample.example/api/items/\(draftId)/publish": Response(status: 200, contentType: "application/json", body: """
            {"ok":true,"version":1,"revision":4}
            """),
    ]

    /// Two of the fixture blygs as Blygger Studios with a theme of their own. The files are shaped as Studio writes them:
    /// its base rules, then the author's theme block (src/pages.ts `themeCss`).
    private static func studioColorResponse(for url: URL) -> Response? {
        func styleSheet(_ name: String, light: String, dark: String) -> Response {
            Response(status: 200, contentType: "text/css", body: """
                :root { color-scheme: light dark; --pencil: #23608c; }
                @media (prefers-color-scheme: dark) { :root { --pencil: #8cc0e4; } }
                /* theme: \(name) */
                :root {
                  color-scheme: light;
                  --pencil: \(light);
                }
                @media (prefers-color-scheme: dark) {
                  :root {
                  color-scheme: dark;
                  --pencil: \(dark);
                  }
                }
                """)
        }
        switch url.absoluteString {
        case "https://elsewhere.example/blyg/blyg.json", "https://replies.example/blyg.json":
            guard let manifest = responses[url.absoluteString] else { return nil }
            var studio = manifest
            studio.body = manifest.body.replacingOccurrences(of: #"{"blyg":"0.4","#, with: #"{"blyg":"0.4","generator":"blygger-studio/0.80.0","#)
            return studio
        case "https://elsewhere.example/blyg/style.css": return styleSheet("Custom (light and dark)", light: "#c71585", dark: "#f06bb8")
        case "https://replies.example/style.css": return styleSheet("Solarized Light", light: "#268bd2", dark: "#268bd2")
        default: return nil
        }
    }

    /// Studio's reading feed and subscription calls for the fixture Studio (shapes as Studio 0.80.0 answered, recorded in BlygTests).
    static func studioFeedResponse(_ url: URL, method: String, body: String, manage: Bool) -> Response? {
        let json = "application/json"
        let api = "https://sample.example/api/"
        guard url.absoluteString.hasPrefix(api) else { return nil }
        let path = String(url.path().dropFirst("/api/".count))
        func entry(_ sub: String, _ title: String, _ remote: String, _ at: String, _ page: String, _ words: String, l0: Bool, version: Int = 1) -> String {
            #"{"source":"imported","kind":"fragment","withdrawn":false,"l0":\#(l0),"contentHtml":"<p>\#(words)</p>","displayAt":"\#(at)","imported":{"subscriptionId":"\#(sub)","subscriptionTitle":"\#(title)","remoteId":"\#(remote)","sourceUrl":"\#(page)","version":\#(version)},"key":"imported:\#(remote)"}"#
        }
        let elsewhereWords = "A post Studio holds from Elsewhere"
        let all = [
            entry("sub-radio", "Small Radio", "radio-2", "2026-11-22T10:00:00Z", "https://smallradio.example/2", "Radio two from the Studio's feed", l0: true),
            entry("sub-elsewhere", "Elsewhere Journal", elsewherePost, "2026-11-21T10:00:00Z", "https://elsewhere.example/blyg/f/\(elsewherePost)/", elsewhereWords, l0: false, version: 2),
            entry("sub-radio", "Small Radio", "radio-1", "2026-11-20T10:00:00Z", "https://smallradio.example/1", "Radio one", l0: true),
        ]
        let ownPost = #"{"source":"own","kind":"fragment","withdrawn":false,"l0":false,"contentHtml":"<p>My own post in Picks</p>","displayAt":"2026-11-18T10:00:00Z","own":{"id":"\#(ownPostId)","kind":"fragment","withdrawn":false,"updated":"2026-11-18T10:00:00Z"},"key":"own:\#(ownPostId)"}"#
        let draft = #"{"source":"own","kind":"fragment","withdrawn":false,"l0":false,"contentHtml":"<p>Not published yet</p>","displayAt":"2026-11-19T10:00:00Z","own":{"id":"\#(draftId)","kind":"fragment","withdrawn":false,"updated":"2026-11-19T10:00:00Z","draft":true},"key":"own:\#(draftId)"}"#
        func page(_ items: [String]) -> Response { Response(status: 200, contentType: json, body: #"{"items":[\#(items.joined(separator: ","))],"page":{"limit":50,"nextCursor":null},"readState":true,"readStateClear":true}"#) }
        let denied = Response(status: 403, contentType: json, body: #"{"code":"forbidden","message":"insufficient scope"}"#)
        switch (method, path) {
        case ("GET", "reading"):
            let query = url.query() ?? ""
            if query.contains("sub=sub-radio") { return page([all[0], all[2]]) }
            if query.contains("sub=") { return page([all[1]]) }
            if query.contains("hopper=") { return page([all[1], draft, ownPost]) }
            if query.contains("mentions=true") || query.contains("shelf=true") || query.contains("background=true") { return page([]) }
            return page(all)
        case ("GET", "items/\(ownPostId)"):
            if ownPostAsked.withLock({ asked in asked += 1; return asked == 1 }) {
                return Response(status: 503, contentType: json, body: #"{"code":"unavailable","message":"unavailable"}"#)
            }
            return Response(status: 200, contentType: json, body: #"{"id":"\#(ownPostId)","revision":1,"kind":"fragment","status":"public","created":"2026-11-18T10:00:00Z","updated":"2026-11-18T10:00:00Z","version":1,"contentMd":"My own post in Picks","dirty":false,"stubOf":null,"media":[],"publishedMedia":[],"published":{"kind":"fragment","itemId":"\#(ownPostId)","version":1,"contentMd":"My own post in Picks","contentHtml":"<p>My own post in Picks</p>","publishedAt":"2026-11-18T10:00:00Z","note":null,"transclusions":[],"pinned":false,"pinnedAt":null,"stubOf":null,"stubCite":null,"noteGenerated":false}}"#)
        case ("GET", "imports/sub-elsewhere/\(elsewherePost)"):
            return Response(status: 200, contentType: json, body: #"{"subscriptionId":"sub-elsewhere","remoteId":"\#(elsewherePost)","kind":"fragment","state":"current","version":2,"created":"2026-11-17T14:00:00Z","updated":"2026-11-21T10:00:00Z","contentHtml":"<p>\#(elsewhereWords)</p>","page":"f/\#(elsewherePost)/","author":{"name":"Eli Elsewhere"},"media":[],"transclusions":null,"stubOf":null}"#)
        case ("GET", "imports/sub-elsewhere/\(elsewherePost)/history"):
            return Response(status: 200, contentType: json, body: #"{"current":2,"withdrawn":false,"changelog":[{"version":1,"at":"2026-11-17T14:00:00Z","note":null,"pinned":false,"generated":false},{"version":2,"at":"2026-11-21T10:00:00Z","note":"a clearer ending","pinned":false,"generated":false}]}"#)
        case ("GET", "hoppers"):
            return Response(status: 200, contentType: json, body: #"{"items":[{"id":"hop1","name":"Picks","slug":"picks","public":false}],"page":{"limit":100,"nextCursor":null}}"#)
        case ("GET", "subscriptions"):
            return Response(status: 200, contentType: json, body: #"{"items":[{"id":"sub-elsewhere","kind":"blyg","origin":"https://elsewhere.example/blyg/","title":"Elsewhere Journal","hopperFeedUrl":null},{"id":"sub-radio","kind":"rss","origin":"https://smallradio.example/feed.xml","feedUrl":"https://smallradio.example/feed.xml","title":"Small Radio","hopperFeedUrl":null}],"page":{"limit":100,"nextCursor":null}}"#)
        case ("POST", "subscriptions"):
            guard manage else { return denied }
            if body.contains("\"confirm\"") {
                // The plain feed is followed at its own address. Any other address is followed as Oak Notes, which Add a blyg's
                // lookup shows for oaknotes.example; for the rest that is another address than the one asked for.
                if body.contains("feeds.example") {
                    return Response(status: 201, contentType: json, body: #"{"id":"sub-feeds","kind":"rss","origin":"https://feeds.example/feed.xml","feedUrl":"https://feeds.example/feed.xml","title":"Field Notes","hopperFeedUrl":null}"#)
                }
                return Response(status: 201, contentType: json, body: #"{"id":"sub-new","kind":"rss","origin":"https://oaknotes.example/feed.xml","feedUrl":"https://oaknotes.example/feed.xml","title":"Oak Notes","hopperFeedUrl":null}"#)
            }
            return Response(status: 200, contentType: json, body: #"{"needsConfirm":true,"kind":"rss","feedUrl":"https://oaknotes.example/feed.xml","title":"Oak Notes"}"#)
        case ("POST", "subscriptions/poll"):
            return manage ? Response(status: 200, contentType: json, body: #"{"polling":2}"#) : denied
        case ("DELETE", _) where path.hasPrefix("subscriptions/"):
            return manage ? Response(status: 200, contentType: json, body: #"{"ok":true}"#) : denied
        case ("GET", "capabilities"):
            let operations = manage ? manageOperations : readingOperations
            return Response(status: 200, contentType: json, body: #"{"contractVersion":"7.7.0","endpoints":{"publicBase":"https://sample.example","studio":"https://sample.example/studio","api":"https://sample.example/api"},"scopes":["owner:read","owner:draft","owner:publish"\#(manage ? #","owner:manage""# : "")],"operations":\#(operations)}"#)
        default: return nil
        }
    }

    /// `-signIn`: the fixture Studio's sign-in, in the shapes Studio 0.88.0 answered on the sandbox.
    private static func signInResponse(_ url: URL) -> Response? {
        guard LaunchFlags.has(LaunchFlags.signIn) else { return nil }
        let auth = "https://sample.example/studio/auth"
        func json(_ status: Int, _ body: String) -> Response { Response(status: status, contentType: "application/json", body: body) }
        switch url.absoluteString {
        case "\(auth)/.well-known/oauth-authorization-server":
            return json(200, #"{"issuer":"\#(auth)","authorization_endpoint":"\#(auth)/oauth2/authorize","token_endpoint":"\#(auth)/oauth2/token","registration_endpoint":"\#(auth)/oauth2/register","revocation_endpoint":"\#(auth)/oauth2/revoke","scopes_supported":["openid","offline_access","owner:read","owner:private","owner:draft","owner:publish","owner:manage","reading:state","owner:editorial"]}"#)
        case "\(auth)/oauth2/register": return json(201, #"{"client_id":"fixture-client"}"#)
        case "\(auth)/oauth2/revoke": return json(200, "{}")
        case "\(auth)/oauth2/token":
            let claims = Data(#"{"exp":\#(Int(Date.now.timeIntervalSince1970) + 3600),"grantExpires":\#(Int(Date.now.timeIntervalSince1970) + 90 * 86_400)}"#.utf8)
                .base64EncodedString().replacingOccurrences(of: "=", with: "")
            return json(200, #"{"access_token":"fixture.\#(claims).signature","refresh_token":"fixture-refresh","expires_in":3600,"token_type":"Bearer"}"#)
        default: return nil
        }
    }

    /// Where the fixture Studio's page ends, in place of the system's sheet. Nil without `-signIn`.
    static func signInAnswer(to page: URL) -> URL? {
        guard let act = LaunchFlags.value(after: LaunchFlags.signIn), page.host() == "sample.example",
              let state = URLComponents(url: page, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "state" })?.value else { return nil }
        return URL(string: "\(StudioSignIn.callback)?\(act == "deny" ? "error=access_denied" : "code=fixture-code")&state=\(state)")
    }

    private static let askedOnce = Mutex(Set<String>())

    /// `-failOnePublish`: nil leaves the request to the usual answers.
    private static func failOnePublishResponse(_ request: String) -> Response? {
        let items = "https://sample.example/api/items"
        if request == "GET \(items)/\(draftId)" { return apiResponses["PATCH \(items)/\(draftId)"] }
        let isFirst = askedOnce.withLock { $0.insert(request).inserted }
        switch request {
        case "POST \(items)" where !isFirst: return Response(status: 500, contentType: "application/json", body: #"{"code":"internal","message":"That made a second draft."}"#)
        case "POST \(items)/\(draftId)/publish" where isFirst: return Response(status: 500, contentType: "application/json", body: #"{"code":"internal","message":"Studio is restarting."}"#)
        default: return nil
        }
    }

    static func response(for url: URL, method: String = "GET", authorization: String? = nil, body: String = "") -> Response {
        if url.path().contains("/api/") { // a path-mounted blyg's API sits under its mount
            // A token that ends is a JWT (`fixture.<claims>.signature`), so the UI tests can make one that ends soon.
            guard authorization == "Bearer \(fixtureToken)" || authorization?.hasPrefix("Bearer fixture.") == true else {
                return Response(status: 401, contentType: "application/json", body: #"{"code":"unauthorized","message":"unauthorized"}"#)
            }
            if authorization == "Bearer \(fixtureToken)", let origin = LaunchFlags.value(after: LaunchFlags.readOnlyToken), url.absoluteString.hasPrefix(origin + "api/") {
                if method != "GET" {
                    return Response(status: 403, contentType: "application/json", body: #"{"code":"forbidden","message":"forbidden"}"#)
                }
                if url.lastPathComponent == "capabilities", let granted = apiResponses["GET \(url.absoluteString)"] {
                    return Response(status: 200, contentType: granted.contentType,
                                    body: granted.body.replacingOccurrences(of: postingOperations, with: readOperations))
                }
            }
            if let feeds = LaunchFlags.value(after: LaunchFlags.studioFeeds), let answer = studioFeedResponse(url, method: method, body: body, manage: feeds == "manage") {
                return answer
            }
            if LaunchFlags.has(LaunchFlags.failOnePublish), let answer = failOnePublishResponse("\(method) \(url.absoluteString)") { return answer }
            if method == "GET", url.absoluteString == "https://sample.example/api/settings" {
                // Cut to the settings the app reads, as Studio 0.86.0 answered on the sandbox.
                let body = switch LaunchFlags.value(after: LaunchFlags.clipLimit) {
                case "none": #"{"siteTitle":"Sample Notes"}"#
                case "off": #"{"videoClipMb":7,"videoClipsMax":0,"videoClipMbCeiling":49}"#
                case let size: #"{"videoClipMb":\#(size.flatMap(Int.init) ?? 7),"videoClipsMax":100,"videoClipMbCeiling":49}"#
                }
                return Response(status: 200, contentType: "application/json", body: body)
            }
            if method == "POST", url.absoluteString == "https://sample.example/api/preview" {
                // Studio 0.78.1 bakes the width; 0.65.0 prints the braces. `-noPhotoWidth` plays the older one.
                let probe = LaunchFlags.has(LaunchFlags.noPhotoWidth)
                    ? #"<p><img src="/media/probe.jpg" alt="">{width=33%}</p>"# : #"<p><img src="/media/probe.jpg" alt="" width="33%"></p>"#
                let html = try? String(data: JSONEncoder().encode(["html": probe + "\n"]), encoding: .utf8)
                return Response(status: 200, contentType: "application/json", body: html ?? "{}")
            }
            return apiResponses["\(method) \(url.absoluteString)"]
                ?? Response(status: 404, contentType: "application/json", body: #"{"code":"not-found","message":"not found"}"#)
        }
        if let signIn = signInResponse(url) { return signIn }
        if LaunchFlags.has(LaunchFlags.studioColors), let studio = studioColorResponse(for: url) { return studio }
        return responses[url.absoluteString] ?? styledResponses[url.absoluteString] ?? Response(status: 404, contentType: "text/plain", body: "Not Found")
    }
}

/// Serves `Fixtures` to URLSession when the app runs with `-useFixtures`.
nonisolated final class FixtureURLProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { return }
        // Any other host behaves as if the phone were offline, for the offline-state screenshot.
        guard let host = url.host(), Fixtures.hosts.contains(host) else {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        var sent = Data()
        if let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let count = stream.read(&buffer, maxLength: buffer.count)
                if count <= 0 { break }
                sent.append(buffer, count: count)
            }
            stream.close()
        } else if let body = request.httpBody {
            sent = body
        }
        // An address Studio takes a while to look up, so a UI test can change the field meanwhile.
        if String(decoding: sent, as: UTF8.self).contains("slow.example") { Thread.sleep(forTimeInterval: 4) }
        let fixture = Fixtures.response(for: url, method: request.httpMethod ?? "GET",
                                        authorization: request.value(forHTTPHeaderField: "Authorization"),
                                        body: String(decoding: sent, as: UTF8.self))
        let response = HTTPURLResponse(url: url, statusCode: fixture.status, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": fixture.contentType])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(fixture.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
#endif
