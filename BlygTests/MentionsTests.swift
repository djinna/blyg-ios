import Foundation
import Testing
@testable import Blyg

// Intent: in the composer, typing @ and a few letters suggests people from the posting blyg's Studio address
// book, matched on handle and name, ignoring case, prefix first; picking one inserts @handle and a space.

/// A fictional book in the shape Studio answers, sorted by handle as Studio sorts it.
private let book = [
    StudioContact(handle: "ada", name: "Ada Example"),
    StudioContact(handle: "lisa", name: "Lisa Sample"),
    StudioContact(handle: "sam-w", name: "Samira Writes"),
    StudioContact(handle: "zed", name: "Grace Placeholder"),
]

/// The text with its cursor where `|` is.
private func typed(_ marked: String) -> (text: String, cursor: String.Index) {
    let at = marked.firstIndex(of: "|")!
    var text = marked
    text.remove(at: at)
    return (text, text.utf8.index(text.startIndex, offsetBy: marked[..<at].utf8.count))
}

private func letters(_ marked: String) -> String? {
    let (text, cursor) = typed(marked)
    return Mentions.query(in: text, cursor: cursor)?.letters
}

private func picking(_ handle: String, _ marked: String) throws -> String {
    let (text, cursor) = typed(marked)
    let query = try #require(Mentions.query(in: text, cursor: cursor))
    var result = Mentions.insert(handle, at: query, in: text)
    result.text.insert("|", at: result.cursor)
    return result.text
}

@Suite("Mentions")
struct MentionsTests {
    @Test func theWordAtTheCursorIsFound() {
        #expect(letters("@sa|") == "sa")
        #expect(letters("Hello @sa|") == "sa")
        #expect(letters("Hello\n@sa|m-w and more") == "sa")
        #expect(letters("(with @sa|)") == "sa")
        #expect(letters("Thanks @Zoë|") == "Zoë")
    }

    @Test(arguments: [
        "Hello sa|", "Hello @|", "Hello @sa |", "Hello |@sa",
        "write me@exa|mple.com", "see /@sa|", "@@sa|", "@ada@ex|ample.social", "https://x.example/a:@sa|",
        "@ad|a@example.org", "@ad|a.example",
    ])
    func nothingIsLookedFor(_ marked: String) {
        #expect(letters(marked) == nil)
    }

    @Test func aFullStopThatEndsASentenceLeavesTheMention() {
        #expect(letters("Ask @ad|a.") == "ad")
        #expect(letters("Ask @ad|a. Then go") == "ad")
    }

    @Test func aCursorLeftFromALongerTextFindsNothing() {
        let longer = "Hello @sam, how are you"
        #expect(Mentions.query(in: "@s", cursor: longer.endIndex) == nil)
    }

    @Test func handleAndNameMatchIgnoringCaseAndThosePrefixesComeFirst() {
        func handles(_ letters: String) -> [String] { Mentions.suggestions(for: letters, in: book).map(\.handle) }
        #expect(handles("SA") == ["sam-w", "lisa"]) // sam-w begins with it; lisa only holds it (in "Sample")
        #expect(handles("gra") == ["zed"]) // by name
        #expect(handles("a") == ["ada", "lisa", "sam-w", "zed"])
        #expect(handles("li") == ["lisa"])
        #expect(handles("nobody") == [])
    }

    @Test func pickingReplacesTheWholeWordWithTheHandleAndASpace() throws {
        #expect(try picking("sam-w", "Hello @sa|") == "Hello @sam-w |")
        #expect(try picking("sam-w", "Hello @sa|mmm and more") == "Hello @sam-w |and more")
        #expect(try picking("ada", "@A|.") == "@ada |.")
        #expect(try picking("ada", "👩🏽‍💻 café @ad|\nnext") == "👩🏽‍💻 café @ada |\nnext")
    }
}

/// The address book, read from the posting blyg's Studio.
@Suite("Reading the address book")
@MainActor
struct ContactBookTests {
    private let key = "GET https://sample.example/api/contacts"

    private func connected() async throws -> (LibraryModel, FakeTransport) {
        let capabilities = SandboxResponses.capabilities.replacingOccurrences(of: "blyg-sandbox.exe.xyz", with: "sample.example")
        let transport = FakeTransport(["GET https://sample.example/api/capabilities": (200, capabilities),
                                       key: (200, SandboxResponses.contacts)])
        let model = LibraryModel(store: nil, fetcher: FakeFetcher.sample(), tokens: MemoryTokenStore(), transport: transport)
        try await model.add("sample.example")
        try await model.connect(Fixtures.origin, token: "secret")
        return (model, transport)
    }

    @Test func theRecordedAnswerIsReadWithTheToken() async throws {
        let (model, transport) = try await connected()
        #expect(await model.contacts(postingFrom: Fixtures.origin) == [StudioContact(handle: "ada", name: "Ada Example")])
        let sent = try #require(transport.sent.last)
        #expect(sent.url?.absoluteString == "https://sample.example/api/contacts")
        #expect(sent.value(forHTTPHeaderField: "Authorization") == "Bearer secret")
        #expect(sent.value(forHTTPHeaderField: "If-None-Match") == nil)
    }

    @Test func anUnchangedBookIsKeptByItsETag() async throws {
        let (model, transport) = try await connected()
        transport.tag(key, SandboxResponses.contactsETag)
        let first = await model.contacts(postingFrom: Fixtures.origin)
        transport.set(key, (304, ""))
        #expect(await model.contacts(postingFrom: Fixtures.origin) == first)
        #expect(!first.isEmpty)
        #expect(transport.sent.last?.value(forHTTPHeaderField: "If-None-Match") == SandboxResponses.contactsETag)
    }

    /// An older Studio (404), a token without the read permission, a failing server, no connection, and an empty book.
    @Test(arguments: [(404, #"{"code":"not-found","message":"not found"}"#),
                      (403, #"{"code":"forbidden","message":"forbidden"}"#),
                      (500, "<html>"), (-1, ""), (200, #"{"contacts":[]}"#)])
    func nobodyIsSuggested(_ status: Int, _ body: String) async throws {
        let (model, transport) = try await connected()
        transport.set(key, (status, body))
        #expect(await model.contacts(postingFrom: Fixtures.origin) == [])
    }

    enum ConnectionChange: CaseIterable { case unfollowed, newToken, reconnected }

    private func apply(_ change: ConnectionChange, to model: LibraryModel) async throws {
        switch change {
        case .unfollowed:
            model.remove(Fixtures.origin)
            try await model.add("sample.example")
        case .newToken: break
        case .reconnected: model.disconnect(Fixtures.origin)
        }
        try await model.connect(Fixtures.origin, token: "another")
    }

    /// The book is private to the connection that read it.
    @Test(arguments: ConnectionChange.allCases)
    func aChangedConnectionReadsTheBookAfresh(_ change: ConnectionChange) async throws {
        let (model, transport) = try await connected()
        transport.tag(key, SandboxResponses.contactsETag)
        _ = await model.contacts(postingFrom: Fixtures.origin)
        try await apply(change, to: model)
        transport.set(key, (500, ""))
        #expect(await model.contacts(postingFrom: Fixtures.origin) == [])
        let sent = try #require(transport.sent.last)
        #expect(sent.value(forHTTPHeaderField: "Authorization") == "Bearer another")
        #expect(sent.value(forHTTPHeaderField: "If-None-Match") == nil)
    }

    @Test(arguments: ConnectionChange.allCases)
    func anAnswerToAnEarlierConnectionIsNeitherShownNorKept(_ change: ConnectionChange) async throws {
        let (model, transport) = try await connected()
        transport.tag(key, SandboxResponses.contactsETag)
        let gate = transport.delay(key)
        defer { gate.release() }
        let read = Task { await model.contacts(postingFrom: Fixtures.origin) }
        await until { gate.wasReached }
        try await apply(change, to: model)
        gate.release()
        #expect(await read.value == [])
        _ = await model.contacts(postingFrom: Fixtures.origin)
        #expect(transport.sent.last?.value(forHTTPHeaderField: "If-None-Match") == nil)
    }

    @Test(arguments: [true, false])
    func anAnswerAfterTheConnectionEndsIsNotShown(_ unfollowed: Bool) async throws {
        let (model, transport) = try await connected()
        let gate = transport.delay(key)
        defer { gate.release() }
        let read = Task { await model.contacts(postingFrom: Fixtures.origin) }
        await until { gate.wasReached }
        if unfollowed { model.remove(Fixtures.origin) } else { model.disconnect(Fixtures.origin) }
        gate.release()
        #expect(await read.value == [])
    }

    @Test func aCancelledReadIsNeitherShownNorKept() async throws {
        let (model, transport) = try await connected()
        transport.tag(key, SandboxResponses.contactsETag)
        let gate = transport.delay(key)
        defer { gate.release() }
        let read = Task { await model.contacts(postingFrom: Fixtures.origin) }
        await until { gate.wasReached }
        read.cancel()
        gate.release()
        #expect(await read.value == [])
        _ = await model.contacts(postingFrom: Fixtures.origin)
        #expect(transport.sent.last?.value(forHTTPHeaderField: "If-None-Match") == nil)
    }

    @Test func aBlygWithoutATokenIsNeverAsked() async throws {
        let (model, transport) = try await connected()
        model.disconnect(Fixtures.origin)
        #expect(await model.contacts(postingFrom: Fixtures.origin) == [])
        #expect(!transport.keys.contains(key))
    }
}
