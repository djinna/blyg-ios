import Foundation
import Testing
@testable import Blyg

/// Intent: Blyglet says before posting when a blyg's token can't make drafts or publish, instead of only after a
/// failed post's 403. Studio's capabilities list the operations a token may use, so reading them writes nothing.
@Suite("A token's posting access")
struct PostingAccessTests {
    /// The sandbox's recorded capabilities, with `operations` as Studio lists them for a token's permissions.
    static func capabilities(operations: String) -> String {
        SandboxResponses.capabilities.replacingOccurrences(of: #"["createItem"]"#, with: operations)
    }

    /// Read and draft, or read and publish: the operations Studio 0.80.0's `routes.ts` allows each, cut to those
    /// Blyglet calls, as `Fixtures.postingOperations` and `Fixtures.readOperations` are.
    static let draftOperations = #"["createItem","getCapabilities","listContacts","listSubscriptions","preview","updateItem","uploadMedia"]"#
    static let publishOperations = #"["getCapabilities","listContacts","listSubscriptions","publishItem"]"#

    @Test(arguments: [
        (Fixtures.postingOperations, nil),
        (Fixtures.readOperations, "The token for Sample Notes can't make drafts or publish, so posting to it will fail."),
        (draftOperations, "The token for Sample Notes can't publish, so a post would stop at a draft in Studio."),
        (publishOperations, "The token for Sample Notes can't make drafts, so posting to it will fail."),
    ] as [(String, String?)])
    func theProblemFollowsTheOperationsStudioLists(_ operations: String, _ problem: String?) throws {
        let capabilities = try decode(StudioCapabilities.self, Self.capabilities(operations: operations))
        let access = try #require(PostingAccess(capabilities))
        #expect(access.problem(blygTitle: "Sample Notes") == problem)
    }

    /// A Studio that lists no operations says nothing about the token, so nothing is claimed and no warning shows.
    @Test func aStudioThatListsNoOperationsClaimsNothing() throws {
        let body = SandboxResponses.capabilities.replacingOccurrences(of: #","operations":["createItem"]"#, with: "")
        #expect(PostingAccess(try decode(StudioCapabilities.self, body)) == nil)
    }
}

@Suite("Knowing before posting whether a token can post")
@MainActor
struct PostingAccessModelTests {
    private let key = "GET https://sample.example/api/capabilities"
    private static let readOnly = PostingAccess(canDraft: false, canPublish: false)
    private static let full = PostingAccess(canDraft: true, canPublish: true)

    private func answer(_ operations: String) -> (Int, String) {
        (200, PostingAccessTests.capabilities(operations: operations).replacingOccurrences(of: "blyg-sandbox.exe.xyz", with: "sample.example"))
    }

    private func connected(_ operations: String) async throws -> (LibraryModel, FakeTransport) {
        let transport = FakeTransport([key: answer(operations)])
        let model = LibraryModel(store: nil, fetcher: FakeFetcher.sample(), tokens: MemoryTokenStore(), transport: transport)
        try await model.add("sample.example")
        try await model.connect(Fixtures.origin, token: "secret")
        return (model, transport)
    }

    @Test func connectingWithAReadOnlyTokenIsAnsweredWithoutAskingAgain() async throws {
        let (model, transport) = try await connected(Fixtures.readOperations)
        #expect(await model.postingAccess(postingFrom: Fixtures.origin) == Self.readOnly)
        #expect(transport.keys == [key], "the answer Connect checked the token with")
    }

    /// The app as launched with a token saved by an earlier launch, so nothing has asked its Studio yet.
    private func launched(_ transport: FakeTransport, in store: LibraryStore) throws -> LibraryModel {
        var blyg = try SavedBlyg.sample()
        blyg.postingAPI = URL(string: "https://sample.example/api")
        try store.save(Library(blygs: [blyg]))
        let tokens = MemoryTokenStore()
        try tokens.save("secret", for: Fixtures.origin)
        return LibraryModel(store: store, fetcher: FakeFetcher.sample(), tokens: tokens, transport: transport)
    }

    private func temporaryStore() -> LibraryStore {
        LibraryStore(directory: FileManager.default.temporaryDirectory.appending(path: "blyg tests \(UUID().uuidString)"))
    }

    /// A saved token's Studio is asked when posting, until it answers, and the answer is kept.
    @Test func aSavedTokenIsAskedUntilItsStudioAnswers() async throws {
        let store = temporaryStore()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        let transport = FakeTransport([key: answer(Fixtures.readOperations)])
        transport.queue(key, [(-1, "")])
        let model = try launched(transport, in: store)

        #expect(await model.postingAccess(postingFrom: Fixtures.origin) == nil, "an unreachable Studio claims nothing")
        #expect(await model.postingAccess(postingFrom: Fixtures.origin) == Self.readOnly)
        #expect(await model.postingAccess(postingFrom: Fixtures.origin) == Self.readOnly)
        #expect(transport.keys == [key, key])
        #expect(transport.sent.allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == "Bearer secret" })
        await model.saveFinished() // before the folder is removed
    }

    /// The answer was about the old token: connecting with a new one, with or without Disconnect first, replaces it.
    @Test(arguments: [true, false])
    func aNewTokenReplacesTheAnswer(_ disconnectedFirst: Bool) async throws {
        let (model, transport) = try await connected(Fixtures.readOperations)
        #expect(await model.postingAccess(postingFrom: Fixtures.origin) == Self.readOnly)
        if disconnectedFirst {
            model.disconnect(Fixtures.origin)
            #expect(await model.postingAccess(postingFrom: Fixtures.origin) == nil)
        }
        transport.set(key, answer(Fixtures.postingOperations))
        try await model.connect(Fixtures.origin, token: "another")
        #expect(await model.postingAccess(postingFrom: Fixtures.origin) == Self.full)
    }

    /// An answer about a token disconnected while it was on its way would warn about a token that's gone.
    @Test func anAnswerArrivingAfterDisconnectIsNotShown() async throws {
        let store = temporaryStore()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        let transport = FakeTransport([key: answer(Fixtures.readOperations)])
        let model = try launched(transport, in: store)
        let gate = transport.delay(key)
        defer { gate.release() }
        let read = Task { await model.postingAccess(postingFrom: Fixtures.origin) }
        await until { gate.wasReached }
        model.disconnect(Fixtures.origin)
        gate.release()
        #expect(await read.value == nil)
        await model.saveFinished() // before the folder is removed
    }
}
