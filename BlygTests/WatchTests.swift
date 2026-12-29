import Foundation
import Testing
@testable import Blyg

/// The iPhone side of the Apple Watch app: it posts what the watch sends, with a token that never leaves the phone.
@Suite("Watch posts")
struct WatchPostTests {
    static let token = "sandbox-secret-token"

    func handler(_ transport: FakeTransport) throws -> WatchPostHandler {
        let tokens = MemoryTokenStore()
        try tokens.save(Self.token, for: SandboxResponses.origin, title: "Sandbox", api: SandboxResponses.api)
        return WatchPostHandler(tokens: tokens, transport: transport)
    }

    func post(_ id: String = "draft-1", origin: URL = SandboxResponses.origin, _ text: String = "Coffee by the harbor") -> WatchPost {
        WatchPost(id: id, origin: origin, text: text)
    }

    @Test func postsTheWordsToTheNamedBlygWithItsToken() async throws {
        let transport = SandboxResponses.happyPath()
        let reply = await try handler(transport).handle(post())
        #expect(reply == .posted)
        #expect(transport.keys == [
            "POST https://blyg-sandbox.exe.xyz/api/items",
            "POST https://blyg-sandbox.exe.xyz/api/items/\(SandboxResponses.id)/publish",
        ])
        let create = transport.sent[0]
        #expect(create.value(forHTTPHeaderField: "Authorization") == "Bearer \(Self.token)")
        let sent = try JSONSerialization.jsonObject(with: create.httpBody ?? Data()) as? [String: Any]
        #expect(sent?["contentMd"] as? String == "Coffee by the harbor")
        #expect(sent?["kind"] as? String == "fragment")
    }

    @Test func aBlygThatIsNotConnectedSendsNothing() async throws {
        let transport = SandboxResponses.happyPath()
        let reply = await try handler(transport).handle(post(origin: URL(string: "https://elsewhere.example/")!))
        #expect(reply == .failed(WatchWire.notConnected))
        #expect(transport.keys.isEmpty)
    }

    @Test func aRejectedTokenAnswersInPosterDescribesWords() async throws {
        let transport = FakeTransport(["POST https://blyg-sandbox.exe.xyz/api/items": (401, #"{"code":"unauthorized","message":"bad token"}"#)])
        let reply = await try handler(transport).handle(post())
        let words = Poster.describe(.notPosted(StudioError(status: 401, code: "unauthorized", message: "bad token")), blygTitle: "Sandbox")
        #expect(reply == .failed(words))
    }

    @Test func theSameDraftSentTwiceIsPostedOnce() async throws {
        let transport = SandboxResponses.happyPath()
        let handler = try handler(transport)
        #expect(await handler.handle(post()) == .posted)
        #expect(await handler.handle(post()) == .posted)
        #expect(transport.keys.filter { $0 == "POST https://blyg-sandbox.exe.xyz/api/items" }.count == 1)
    }

    @Test func aFailedDraftCanBeTriedAgain() async throws {
        let transport = FakeTransport(["POST https://blyg-sandbox.exe.xyz/api/items": (429, #"{"code":"rate-limited","message":"slow down"}"#)])
        let handler = try handler(transport)
        #expect(await handler.handle(post()) != .posted)
        transport.set("POST https://blyg-sandbox.exe.xyz/api/items", (201, SandboxResponses.created))
        transport.set("POST https://blyg-sandbox.exe.xyz/api/items/\(SandboxResponses.id)/publish", (200, SandboxResponses.published))
        #expect(await handler.handle(post()) == .posted)
    }

    @Test func theListSentToTheWatchHasOriginsAndTitlesButNoToken() throws {
        let handler = try handler(SandboxResponses.happyPath())
        let context = WatchBlyg.context(handler.blygs())
        #expect(WatchBlyg.read(context: context) == [WatchBlyg(origin: SandboxResponses.origin, title: "Sandbox")])
        let data = try JSONSerialization.data(withJSONObject: context)
        #expect(!String(decoding: data, as: UTF8.self).contains(Self.token))
    }

    @Test func aMessageSurvivesTheWire() {
        let sent = post("abc", "Hello")
        #expect(WatchPost(message: sent.message) == sent)
        #expect(WatchPost(message: ["version": 99, "id": "x", "origin": "https://a.example/", "text": "t"]) == nil)
    }
}

/// Try again on the watch sends the same draft id. Whatever became of the try before, the post goes out once.
@Suite("Watch posts tried again")
struct WatchRetryTests {
    let studio = PretendStudio()
    let directory = URL.temporaryDirectory.appending(path: "watch-\(UUID().uuidString)", directoryHint: .isDirectory)
    let post = WatchPost(id: "draft-1", origin: URL(string: "https://pretend.example/")!, text: "Coffee by the harbor")

    /// Blyglet on the iPhone, just opened. Another one with the same directory is the app opened again.
    func phone(_ directory: URL? = nil) throws -> WatchPostHandler {
        let tokens = MemoryTokenStore()
        try tokens.save("secret-token", for: studio.origin, title: "Pretend", api: studio.origin.appending(path: "api"))
        return WatchPostHandler(tokens: tokens, transport: studio, directory: directory ?? self.directory)
    }

    @Test(arguments: [PretendStudio.Fault.lostRequest, .lostAnswer, .late, .refused(429), .refused(503), .actedThen(502)], [false, true])
    func aFailureThenTryAgainPublishesItOnce(fault: PretendStudio.Fault, reopened: Bool) async throws {
        for step in ["create", "publish"] {
            studio.items = []; studio.published = []
            let post = WatchPost(id: "fails-at-\(step)", origin: post.origin, text: post.text)
            let first = try phone()
            studio.fault = { $0 == step ? fault : nil }
            #expect(await first.handle(post) != .posted)
            studio.fault = { _ in nil }
            let second = reopened ? try phone() : first
            #expect(await second.handle(post) == .posted, "\(fault) at \(step)")
            #expect(studio.published.map(\.reads) == ["fragment  [] Coffee by the harbor"], "\(fault) at \(step)")
            // The draft made before publishing failed is the one published: no spare is left in Studio.
            if step == "publish" { #expect(studio.items.count == 1) }
        }
    }

    /// iOS can close the app while it waits to hear whether the post was published, so no failure is ever noted.
    @Test func closedWhilePublishingItIsFoundOutWhenTriedAgain() async throws {
        let left = URL.temporaryDirectory.appending(path: "watch-\(UUID().uuidString)", directoryHint: .isDirectory)
        studio.fault = { [directory] in
            if $0 == "publish" { try? FileManager.default.copyItem(at: directory, to: left) } // the files as they were then
            return nil
        }
        _ = await try phone().handle(post)
        #expect(studio.published.count == 1)
        #expect(await try phone(left).handle(post) == .posted)
        #expect(studio.published.count == 1 && studio.items.count == 1)
    }

    @Test func aPostedDraftIsNotPostedAgainAfterTheAppIsReopened() async throws {
        #expect(await try phone().handle(post) == .posted)
        #expect(await try phone().handle(post) == .posted)
        #expect(studio.published.count == 1)
    }

    /// Two drafts with the same words are two posts, also when the first one's answer was lost.
    @Test func theSameWordsInANewDraftArePostedAgain() async throws {
        let phone = try phone()
        studio.fault = { $0 == "publish" ? .lostAnswer : nil }
        _ = await phone.handle(post)
        studio.fault = { _ in nil }
        #expect(await phone.handle(WatchPost(id: "draft-2", origin: post.origin, text: post.text)) == .posted)
        #expect(studio.published.count == 2)
    }

    /// Once an answer to publishing was lost, a later failure doesn't say that only a draft was saved.
    @Test(arguments: [false, true])
    func untilThatIsSettledItSaysItMayBePublic(reopened: Bool) async throws {
        let first = try phone()
        studio.fault = { $0 == "publish" ? .lostAnswer : nil }
        _ = await first.handle(post)
        studio.fault = { _ in .lostRequest }
        guard case .failed(let words) = await (reopened ? try phone() : first).handle(post) else { Issue.record("posted"); return }
        #expect(words.contains("may already be public"))
    }

    @Test func whatIsKeptHasNoWordsAndNoToken() async throws {
        studio.fault = { $0 == "publish" ? .lostAnswer : nil }
        _ = await try phone().handle(post)
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        let kept = try files.map { try String(contentsOf: $0, encoding: .utf8) }.joined()
        #expect(kept.contains("draft-1"))
        #expect(!kept.contains("harbor") && !kept.contains("secret-token"))
    }
}
