import Foundation
import Testing
@testable import Blyg

/// Quoting a passage in a reply. Studio's side (response mode, the check, the bake) was tried on the sandbox with
/// Studio's SDK on 2026-11-29: an own-origin quoting reply was published there, and one quoting an imported post
/// was made, previewed and deleted unpublished, so no mention went to that blyg.
enum QuoteResponses {
    static let id = "5qx1c8a0b3d7e9f2g4h6j8k0m2"
    static let target = "718jeb8kc1d41g4jw8mzks6b88"
    static let block = "![[\(target)]]\n> The second paragraph says something worth quoting\n\n"
    /// The shape `createItem` returned in response mode on the sandbox (Studio 0.65.0).
    static let draft = #"{"id":"\#(id)","revision":1,"kind":"thread","status":"draft","created":"2026-11-29T16:17:04Z","updated":"2026-11-29T16:17:04Z","version":0,"contentMd":"![[\#(target)]]\n> The second paragraph says something worth quoting\n\n","dirty":true,"stubOf":{"origin":"https://blyg-sandbox.exe.xyz/","id":"\#(target)","version":1},"forkedFrom":null,"forkCite":null,"provenance":[],"responses":"default","highlight":"default"}"#
    static let updated = draft.replacingOccurrences(of: #""revision":1"#, with: #""revision":3"#)
    static let notThere = #"{"code":"invalid-input","message":"that passage is not in the version we hold of this item"}"#

    static func transport() -> FakeTransport {
        FakeTransport([
            "POST https://blyg-sandbox.exe.xyz/api/items": (201, draft),
            "POST https://blyg-sandbox.exe.xyz/api/media": (201, SandboxResponses.media),
            "PATCH https://blyg-sandbox.exe.xyz/api/items/\(id)": (200, updated),
            "POST https://blyg-sandbox.exe.xyz/api/items/\(id)/publish": (200, SandboxResponses.published),
        ])
    }
}

private func body(_ request: URLRequest) -> [String: Any] {
    (try? JSONSerialization.jsonObject(with: request.httpBody ?? Data())) as? [String: Any] ?? [:]
}

@Suite("Quoting in replies")
struct QuotingTests {
    func poster(_ transport: FakeTransport) -> Poster {
        Poster(client: StudioClient(api: SandboxResponses.api, token: "t", transport: transport), origin: SandboxResponses.origin)
    }
    let reply = ReplyTarget(origin: SandboxResponses.origin, id: QuoteResponses.target, version: 1, blygTitle: "Blyg sandbox",
                            excerpt: "Quote check source.", page: nil)

    @Test func responseModeNamesTheSubscriptionThePostAndThePassage() {
        let request = Requests.createResponse(api: SandboxResponses.api, token: "t", subscriptionId: "~own",
                                              remoteId: QuoteResponses.target, selection: "some words")
        #expect(request.httpMethod == "POST")
        #expect(request.url?.absoluteString == "https://blyg-sandbox.exe.xyz/api/items")
        let sent = body(request)
        #expect(sent["mode"] as? String == "response")
        #expect(sent["selection"] as? String == "some words")
        #expect(sent["source"] as? [String: String] == ["subscriptionId": "~own", "remoteId": QuoteResponses.target])
        #expect(sent["contentMd"] == nil && sent["stubOf"] == nil) // Studio sets both; it refuses extra keys
    }

    @Test func theQuoteHasABlankLineOnEachSide() {
        let block = QuoteResponses.block
        #expect(QuoteBody.join(own: "Mine.", quoteBlock: block, wordsAbove: true)
                == "Mine.\n\n![[\(QuoteResponses.target)]]\n> The second paragraph says something worth quoting")
        #expect(QuoteBody.join(own: "Mine.\\\nMore.", quoteBlock: block, wordsAbove: false)
                == "![[\(QuoteResponses.target)]]\n> The second paragraph says something worth quoting\n\nMine.\\\nMore.")
        #expect(QuoteBody.join(own: "  \n", quoteBlock: block, wordsAbove: true)
                == "![[\(QuoteResponses.target)]]\n> The second paragraph says something worth quoting")
    }

    /// Below the quote, the author's first line must not read as part of the passage (§10.1's lazy continuation).
    @Test func wordsBelowStayOutOfThePassage() {
        let joined = QuoteBody.join(own: LineBreaks.keep("first\nsecond"), quoteBlock: QuoteResponses.block, wordsAbove: false)
        let lines = joined.components(separatedBy: "\n")
        let quoteEnd = lines.firstIndex { !$0.hasPrefix(">") && !$0.hasPrefix("![[") }
        #expect(quoteEnd.map { lines[$0].isEmpty } == true)
        #expect(joined.hasSuffix("\n\nfirst\\\nsecond"))
    }

    @Test func aQuotingReplyIsMadeByStudioThenGetsYourWordsAbove() async throws {
        let transport = QuoteResponses.transport()
        let quote = ReplyQuote(subscriptionId: "~own", passage: "The second paragraph says something worth quoting", wordsAbove: true)
        let result = try await poster(transport).post(PostDraft(text: "Mine.", link: URL(string: "https://example.org/")!),
                                                      replyTo: reply, quote: quote)
        #expect(result == .init(id: QuoteResponses.id, version: 1))
        #expect(transport.keys == [
            "POST https://blyg-sandbox.exe.xyz/api/items",
            "PATCH https://blyg-sandbox.exe.xyz/api/items/\(QuoteResponses.id)",
            "POST https://blyg-sandbox.exe.xyz/api/items/\(QuoteResponses.id)/publish",
        ])
        #expect(body(transport.sent[0])["mode"] as? String == "response")
        let patch = body(transport.sent[1])
        #expect(patch["expectedRevision"] as? Int == 1)
        #expect(patch["contentMd"] as? String
                == "Mine.\n\n<https://example.org/>\n\n![[\(QuoteResponses.target)]]\n> The second paragraph says something worth quoting")
        #expect(body(transport.sent[2])["expectedRevision"] as? Int == 3)
    }

    @Test func thePhotosStayWithYourWordsBelowTheQuote() async throws {
        let transport = QuoteResponses.transport()
        // Studio 0.65.0 sandbox answers for two uploads to one draft: distinct media, successive revisions.
        transport.queue("POST https://blyg-sandbox.exe.xyz/api/media", [
            (201, #"{"id":"vnr2y62p","url":"https://blyg-sandbox.exe.xyz/media/vnr2y62p/3491234e0aa7d7c4302c1b39d01d29ad99b3f433e9486a215de5c561b5dc7163.png","mime":"image/png","revision":2}"#),
            (201, #"{"id":"47c5z72j","url":"https://blyg-sandbox.exe.xyz/media/47c5z72j/1737b5a544beaf1e7c7b91fa170f9b595a6520deb4a6a5723dd1922e1333f93e.png","mime":"image/png","revision":3}"#),
        ])
        transport.queue("PATCH https://blyg-sandbox.exe.xyz/api/items/\(QuoteResponses.id)",
                        [(200, QuoteResponses.draft.replacingOccurrences(of: #""revision":1"#, with: #""revision":6"#))])
        let photos = [MediaUpload(data: Data([1, 2, 3]), filename: "photo.jpg", mimeType: "image/jpeg", alt: "a dot"),
                      MediaUpload(data: Data([4]), filename: "photo.jpg", mimeType: "image/jpeg", alt: "a second dot")]
        let quote = ReplyQuote(subscriptionId: "sub1", passage: "words", wordsAbove: false)
        _ = try await poster(transport).post(PostDraft(text: "Mine.", photos: photos), replyTo: reply, quote: quote)
        try #require(transport.sent.count == 5)
        #expect(transport.keys.map { $0.split(separator: " ")[0] } == ["POST", "POST", "POST", "PATCH", "POST"]) // one update, after both uploads
        let patch = body(transport.sent[3])
        #expect(patch["expectedRevision"] as? Int == 3) // the second upload's revision
        let markdown = try #require(patch["contentMd"] as? String)
        #expect(markdown == QuoteResponses.block + "Mine.\n\n"
                + "![a dot](media/vnr2y62p/3491234e0aa7d7c4302c1b39d01d29ad99b3f433e9486a215de5c561b5dc7163.png)\n\n"
                + "![a second dot](media/47c5z72j/1737b5a544beaf1e7c7b91fa170f9b595a6520deb4a6a5723dd1922e1333f93e.png)")
        #expect(body(transport.sent[4])["expectedRevision"] as? Int == 6) // the update's answer
    }

    @Test func aPassageStudioCantFindPostsNothing() async {
        let transport = FakeTransport(["POST https://blyg-sandbox.exe.xyz/api/items": (400, QuoteResponses.notThere)])
        let quote = ReplyQuote(subscriptionId: "~own", passage: "not in it", wordsAbove: true)
        do {
            _ = try await poster(transport).post(PostDraft(text: "Mine."), replyTo: reply, quote: quote)
            Issue.record("expected a failure")
        } catch {
            guard case .notPosted(let studio) = error else { Issue.record("wrong failure \(error)"); return }
            #expect(studio.status == 400)
            #expect(ComposerView.describeQuoting(error)?.contains("Nothing was posted") == true)
        }
        #expect(transport.keys.count == 1)
    }

    @Test func aQuoteWithoutAReplyIsIgnored() async throws {
        let transport = SandboxResponses.happyPath()
        _ = try await poster(transport).post(PostDraft(text: "Hello"), quote: ReplyQuote(subscriptionId: "~own", passage: "x", wordsAbove: true))
        #expect(body(transport.sent[0])["mode"] as? String == "blank")
    }

    @Test func theStudiosSubscriptionIsFoundByTheBlygsAddress() throws {
        let page = try decode(StudioSubscriptionPage.self, """
            {"items":[{"id":"rss1","kind":"rss","origin":"https://elsewhere.example/blyg/"},
                      {"id":"s1","kind":"blyg","origin":"https://elsewhere.example/blyg"},
                      {"kind":"blyg","origin":"https://other.example/"}],"page":{"nextCursor":null}}
            """)
        #expect(LibraryModel.subscriptionId(for: URL(string: "https://elsewhere.example/blyg/")!, in: page.items) == "s1")
        #expect(LibraryModel.subscriptionId(for: URL(string: "https://other.example/")!, in: page.items) == nil) // no id
        #expect(LibraryModel.subscriptionId(for: URL(string: "https://nowhere.example/")!, in: page.items) == nil)
    }
}

@Suite("Quoting: what your Studio holds") @MainActor
struct QuoteAvailabilityTests {
    func connected(subscriptions: String) async throws -> LibraryModel {
        let transport = FakeTransport([
            "GET https://sample.example/api/capabilities": (200, SandboxResponses.capabilities.replacingOccurrences(of: "blyg-sandbox.exe.xyz", with: "sample.example")),
            "GET https://sample.example/api/subscriptions": (200, subscriptions),
        ])
        let model = LibraryModel(store: nil, fetcher: FakeFetcher.sample(), tokens: MemoryTokenStore(), transport: transport)
        try await model.add("sample.example")
        try await model.connect(Fixtures.origin, token: "secret")
        return model
    }

    @Test func aPostOnTheReplyingBlygIsAlwaysQuotable() async throws {
        let model = try await connected(subscriptions: #"{"items":[],"page":{"nextCursor":null}}"#)
        #expect(await model.quoteAvailability(postingFrom: Fixtures.origin, replyingTo: Fixtures.origin) == .available(subscriptionId: "~own"))
    }

    @Test func aBlygTheStudioFollowsIsQuotableByItsSubscription() async throws {
        let model = try await connected(subscriptions: #"{"items":[{"id":"s9","kind":"blyg","origin":"https://elsewhere.example/blyg/"}],"page":{"nextCursor":null}}"#)
        #expect(await model.quoteAvailability(postingFrom: Fixtures.origin, replyingTo: URL(string: "https://elsewhere.example/blyg/")!)
                == .available(subscriptionId: "s9"))
    }

    @Test func aBlygFollowedOnlyInBlygletIsNot() async throws {
        let model = try await connected(subscriptions: #"{"items":[],"page":{"nextCursor":null}}"#)
        #expect(await model.quoteAvailability(postingFrom: Fixtures.origin, replyingTo: URL(string: "https://elsewhere.example/blyg/")!)
                == .notFollowed)
    }
}

@Suite("Text content (§2)")
struct TextContentTests {
    @Test func blocksAreLinesAndInlineTagsAreStripped() {
        let html = "<h1>The Title</h1>\n<p>There is <em>the</em>\n well&nbsp;known <a href=\"x\">one</a>.</p><!-- a <p>comment</p> -->"
            + "<script>var p = '<p>';</script><ul><li>a<ul><li>b</li></ul></li></ul><p>line<br>break &amp; &lt;p&gt;</p><p> </p>"
        #expect(HTMLText.textContent(from: html) == "The Title\nThere is the well known one.\na\nb\nline\nbreak & <p>")
    }

    @Test func tablesAndMathFollowTheSpec() {
        #expect(HTMLText.textContent(from: "<table><tr><td>x</td><td>y</td></tr></table>") == "x\ny")
        // No exception for math: whatever stripping its tags leaves (§2), annotation included.
        #expect(HTMLText.textContent(from: "<p><math><mi>a</mi><annotation>a</annotation></math> b</p>") == "aa b")
    }
}
