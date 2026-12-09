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
