import Foundation
import Network
import os
import Testing
@testable import Blyg

/// A made-up blyg as a server with validators keeps it: every file has an ETag of its own, and a request that sends the
/// current one back gets a bodyless 304. Records every request, and the most whole indexes on their way at once.
private final class ValidatingServer: Fetching, @unchecked Sendable {
    struct Post { var id: String, version = 1, kind = "fragment" }
    struct Request: Equatable { var path: String, headers: [String: String], status: Int }

    fileprivate struct State {
        var posts: [Post] = []
        var title = "A blyg"
        var indexPath = "items/index.json"
        var failing: [String: Int] = [:]
        var lastModifiedOnly = false
        var unreachableAfterIndex = false
        var requests: [Request] = []
        var whole = 0, mostWhole = 0
        var delay: Duration?
    }
    fileprivate let state = OSAllocatedUnfairLock(initialState: State())

    init(posts: [Post]) { state.withLock { $0.posts = posts } }

    static func posts(_ count: Int) -> [Post] { (0..<count).map { Post(id: "p\($0)") } }

    func add(_ id: String, kind: String = "fragment") { state.withLock { $0.posts.insert(Post(id: id, kind: kind), at: 0) } }
    func edit(_ id: String) { change(id) { $0.version += 1 } }
    func withdraw(_ id: String) { change(id) { $0.version += 1; $0.kind = "withdrawn" } }
    private func change(_ id: String, _ edit: @Sendable (inout Post) -> Void) {
        state.withLock { state in
            let index = state.posts.firstIndex { $0.id == id }!
            edit(&state.posts[index])
        }
    }
    func rename(_ title: String) { state.withLock { $0.title = title } }
    func moveIndex(to path: String) { state.withLock { $0.indexPath = path } }
    /// The file at `path` answers with this status; nil ends that.
    func fail(_ path: String, with status: Int?) { state.withLock { $0.failing[path] = status } }
    /// Item documents can't be reached, as when the connection drops once the index is in.
    func dropAfterIndex(_ dropped: Bool) { state.withLock { $0.unreachableAfterIndex = dropped } }
    func sendLastModifiedOnly() { state.withLock { $0.lastModifiedOnly = true } }
    func slowDown(by delay: Duration) { state.withLock { $0.delay = delay } }

    /// The requests since this was last asked.
    func requests() -> [Request] { state.withLock { state in defer { state.requests = [] }; return state.requests } }
    var mostWholeIndexesAtOnce: Int { state.withLock { $0.mostWhole } }

    func get(_ url: URL) async throws -> FetchResult { try await get(url, headers: [:]) }

    func get(_ url: URL, headers: [String: String]) async throws -> FetchResult {
        let path = String(url.path().dropFirst())
        let (answer, whole, delay) = try state.withLock { state -> (FetchResult, Bool, Duration?) in
            func result(_ status: Int, _ body: String = "", tag: String? = nil) -> FetchResult {
                state.requests.append(Request(path: path, headers: headers, status: status))
                return FetchResult(data: Data(body.utf8), finalURL: url, status: status, contentType: "application/json",
                                   etag: state.lastModifiedOnly ? nil : tag, lastModified: state.lastModifiedOnly ? tag : nil)
            }
            if let status = state.failing[path] { return (result(status), false, nil) }
            let body: String
            let isIndex = path == state.indexPath
            if path == "blyg.json" {
                body = #"{"blyg":"0.4","title":"\#(state.title)","items":"\#(state.indexPath)"}"#
            } else if isIndex {
                body = #"{"items":["# + state.posts.enumerated().map { n, post in
                    #"{"id":"\#(post.id)","kind":"\#(post.kind)","updated":"\#(Self.date(n))","version":\#(post.version)}"#
                }.joined(separator: ",") + "]}"
            } else if let n = state.posts.firstIndex(where: { path == "items/\($0.id).json" }) {
                if state.unreachableAfterIndex { throw URLError(.networkConnectionLost) }
                let post = state.posts[n]
                body = #"{"blyg":"0.4","id":"\#(post.id)","kind":"\#(post.kind)","created":"\#(Self.date(n))","updated":"\#(Self.date(n))","#
                    + #""version":\#(post.version),"content_html":"<p>\#(post.id) v\#(post.version)</p>","media":[],"changelog":[]}"#
            } else {
                return (result(404), false, nil)
            }
            let tag = "W/\"\(body.hashValue)\""
            if headers[state.lastModifiedOnly ? "If-Modified-Since" : "If-None-Match"] == tag { return (result(304), false, state.delay) }
            if isIndex { state.whole += 1; state.mostWhole = max(state.mostWhole, state.whole) }
            return (result(200, body, tag: tag), isIndex, state.delay)
        }
        if let delay { try? await Task.sleep(for: delay) }
        if whole { state.withLock { $0.whole -= 1 } }
        return answer
    }

    /// The `n`th newest post's date.
    private static func date(_ n: Int) -> String {
        Date(timeIntervalSince1970: 1_790_000_000 - Double(n) * 60).formatted(.iso8601)
    }
}

@Suite("Asking whether a blyg has changed (§12.3)")
struct ConditionalRefreshTests {
    let now = Date(timeIntervalSince1970: 2_000_000_000)
    static let origin = URL(string: "https://asked.example/")!
    static let index = "items/index.json"

    private func followed() -> SavedBlyg { SavedBlyg(origin: Self.origin, manifest: Manifest(blyg: "0.4"), addedAt: now) }

    private func refresh(_ blyg: SavedBlyg, from server: ValidatingServer, cap: Int = 50) async throws -> SavedBlyg {
        var syncer = Syncer(fetcher: server)
        syncer.maxDocumentsPerRefresh = cap
        return try await syncer.refresh(blyg, now: now)
    }

    /// The same posts a refresh that knows nothing to ask with would leave.
    private func expectNothingHidden(_ blyg: SavedBlyg, on server: ValidatingServer, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        var asBefore = blyg
        asBefore.validators = nil
        let whole = try await refresh(asBefore, from: server)
        #expect(blyg.items == whole.items, sourceLocation: sourceLocation)
        #expect(blyg.manifest == whole.manifest, sourceLocation: sourceLocation)
        _ = server.requests()
    }

    @Test(arguments: [false, true]) func nothingNewIsTwoBodylessAnswers(lastModifiedOnly: Bool) async throws {
        let server = ValidatingServer(posts: ValidatingServer.posts(3))
        if lastModifiedOnly { server.sendLastModifiedOnly() }
        let first = try await refresh(followed(), from: server)
        #expect(server.requests().map(\.status) == [200, 200, 200, 200, 200])
        let later = now.addingTimeInterval(60)
        let second = try await Syncer(fetcher: server).refresh(first, now: later)
        #expect(server.requests().map { "\($0.path) \($0.status)" } == ["blyg.json 304", "items/index.json 304"])
        var expected = first
        expected.lastRefresh = later
        #expect(second == expected)
        // And a third time: a 304 brings no validators, so the ones it was asked with are kept.
        _ = try await refresh(second, from: server)
        #expect(server.requests().map(\.status) == [304, 304])
    }

    @Test func newEditedAndWithdrawnPostsArrive() async throws {
        let server = ValidatingServer(posts: ValidatingServer.posts(4))
        var blyg = try await refresh(followed(), from: server)
        _ = server.requests()
        server.add("new"); server.edit("p1"); server.withdraw("p2")
        blyg = try await refresh(blyg, from: server)
        // The manifest hasn't changed; the index has, and only the three posts are fetched.
        let asked = server.requests()
        #expect(asked.prefix(2).map(\.status) == [304, 200])
        #expect(Set(asked.dropFirst(2).map(\.path)) == ["items/new.json", "items/p1.json", "items/p2.json"])
        #expect(blyg.items["new"]?.isShowable == true)
        #expect(blyg.items["p1"]?.document?.contentHTML == "<p>p1 v2</p>")
        #expect(blyg.items["p2"]?.document == nil)
        #expect(blyg.items["p2"]?.version == 2)
        _ = try await refresh(blyg, from: server)
        #expect(server.requests().map(\.status) == [304, 304]) // a withdrawn post is held too
        try await expectNothingHidden(blyg, on: server)
    }

    @Test func postsPastTheCapStillArrive() async throws {
        let server = ValidatingServer(posts: ValidatingServer.posts(5))
        var blyg = followed()
        for held in [2, 4, 5] {
            blyg = try await refresh(blyg, from: server, cap: 2)
            #expect(blyg.items.count == held)
            #expect((blyg.validators?.index != nil) == (held == 5))
        }
        _ = server.requests()
        blyg = try await refresh(blyg, from: server, cap: 2)
        #expect(server.requests().map(\.status) == [304, 304])
        #expect(blyg.items.count == 5)
    }

    @Test func aPostThatFailedIsAskedForAgain() async throws {
        let server = ValidatingServer(posts: ValidatingServer.posts(3))
        var blyg = try await refresh(followed(), from: server)
        // An edited post whose document can't be had: the old version is held, not the listed one.
        server.edit("p1")
        server.fail("items/p1.json", with: 500)
        for _ in 0..<2 {
            blyg = try await refresh(blyg, from: server)
            #expect(blyg.items["p1"]?.version == 1)
            #expect(blyg.validators?.index == nil)
        }
        server.fail("items/p1.json", with: nil)
        blyg = try await refresh(blyg, from: server)
        #expect(blyg.items["p1"]?.version == 2)
        #expect(blyg.validators?.index != nil)
        try await expectNothingHidden(blyg, on: server)
    }

    @Test func aConnectionDroppedAfterTheIndexHidesNothing() async throws {
        let server = ValidatingServer(posts: ValidatingServer.posts(3))
        var blyg = try await refresh(followed(), from: server)
        server.add("new")
        server.dropAfterIndex(true)
        blyg = try await refresh(blyg, from: server)
        #expect(blyg.items["new"] == nil)
        server.dropAfterIndex(false)
        blyg = try await refresh(blyg, from: server)
        #expect(blyg.items["new"]?.isShowable == true)
    }

    @Test func aKindFromALaterSpecKeepsTheIndexBeingRead() async throws {
        let server = ValidatingServer(posts: ValidatingServer.posts(2))
        server.add("later", kind: "hologram")
        let blyg = try await refresh(followed(), from: server)
        #expect(blyg.items["later"] == nil)
        #expect(blyg.validators?.index == nil) // the build that knows it must find it in the index
    }

    @Test func aManifestThatMovesTheIndexDropsWhatTheOldOneSaid() async throws {
        let server = ValidatingServer(posts: ValidatingServer.posts(2))
        var blyg = try await refresh(followed(), from: server)
        server.moveIndex(to: "archive.json")
        server.add("new")
        _ = server.requests()
        blyg = try await refresh(blyg, from: server)
        let index = try #require(server.requests().first { $0.path == "archive.json" })
        #expect(index.headers["If-None-Match"] == nil)
        #expect(blyg.validators?.index?.url.lastPathComponent == "archive.json")
        #expect(blyg.items["new"]?.isShowable == true)
    }

    @Test func aChangedManifestIsReadWhileTheIndexIsNot() async throws {
        let server = ValidatingServer(posts: ValidatingServer.posts(2))
        var blyg = try await refresh(followed(), from: server)
        server.rename("Another name")
        _ = server.requests()
        blyg = try await refresh(blyg, from: server)
        #expect(server.requests().map(\.status) == [200, 304])
        #expect(blyg.title == "Another name")
    }

    @Test(arguments: ["blyg.json", index]) func aBusyOrFailingServerIsStillReported(path: String) async throws {
        let server = ValidatingServer(posts: ValidatingServer.posts(2))
        let blyg = try await refresh(followed(), from: server)
        for status in [429, 503] {
            server.fail(path, with: status)
            await #expect(throws: Syncer.Failure.rateLimited) { _ = try await refresh(blyg, from: server) }
        }
        server.fail(path, with: 500)
        await #expect(throws: path == "blyg.json" ? Syncer.Failure.manifest(status: 500) : .index(status: 500)) {
            _ = try await refresh(blyg, from: server)
        }
    }

    /// Only an answer to a conditional request can be "unchanged".
    @Test(arguments: ["blyg.json", index]) func a304NobodyAskedForIsAFailure(path: String) async throws {
        let server = ValidatingServer(posts: ValidatingServer.posts(2))
        server.fail(path, with: 304)
        await #expect(throws: path == "blyg.json" ? Syncer.Failure.manifest(status: 304) : .index(status: 304)) {
            _ = try await refresh(followed(), from: server)
        }
    }

    // MARK: The saved file

    @Test func validatorsAreSavedAndAFileWithoutThemStillLoads() async throws {
        let server = ValidatingServer(posts: ValidatingServer.posts(2))
        var blyg = try await refresh(followed(), from: server)
        let store = LibraryStore(directory: FileManager.default.temporaryDirectory.appending(path: "blyg tests \(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: store.directory) }
        try store.save(Library(blygs: [blyg]))
        #expect(store.load().0.blygs.first?.validators == blyg.validators)
        #expect(blyg.validators?.manifest != nil && blyg.validators?.index != nil)

        // A file from before them has no such key.
        blyg.validators = nil
        let old = try JSONEncoder().encode(blyg)
        #expect(!String(decoding: old, as: UTF8.self).contains("validators"))
        #expect(try JSONDecoder().decode(SavedBlyg.self, from: old) == blyg)
    }

    // MARK: Taking turns

    /// Forty blygs on one server, refreshed together: `mostWholeIndexesAtOnce` is how many whole indexes shared the link.
    @MainActor @Test func wholeIndexesTakeTurnsAndUnchangedOnesDont() async throws {
        let server = ValidatingServer(posts: ValidatingServer.posts(1))
        var library = Library()
        for n in 0..<40 { library.blygs.append(SavedBlyg(origin: URL(string: "https://b\(n).example/")!, manifest: Manifest(blyg: "0.4"), addedAt: now)) }
        let store = CountingStore()
        defer { store.removeFiles() }
        try store.store.save(library)
        server.slowDown(by: .milliseconds(20))
        let model = LibraryModel(store: store, fetcher: server, tokens: MemoryTokenStore(), transport: FakeTransport([:]))
        await model.refreshAll()
        #expect(model.library.blygs.allSatisfy { $0.lastError == nil && $0.items.count == 1 })
        #expect((1...16).contains(server.mostWholeIndexesAtOnce))
        _ = server.requests()
        await model.refreshAll()
        #expect(server.requests().map(\.status) == Array(repeating: 304, count: 80))
    }

    /// Whoever has a turn keeps the others out, up to the limit, and passes it on when done.
    @Test func turnsLetInOnlySoManyAtOnce() async {
        let turns = Turns(atOnce: 2)
        let counts = OSAllocatedUnfairLock(initialState: (now: 0, most: 0, done: 0))
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<20 {
                group.addTask {
                    await turns.take {
                        counts.withLock { $0.now += 1; $0.most = max($0.most, $0.now) }
                        for _ in 0..<5 { await Task.yield() }
                        counts.withLock { $0.now -= 1; $0.done += 1 }
                    }
                }
            }
        }
        #expect(counts.withLock { $0.most } <= 2)
        #expect(counts.withLock { $0.done } == 20)
    }

    /// What asks for a turn: a blyg with nothing to ask with, and one whose last refresh failed. The rest don't wait.
    @Test func onlyIndexesLikelyToComeWholeWaitTheirTurn() async throws {
        let server = ValidatingServer(posts: ValidatingServer.posts(1))
        var known = try await refresh(followed(), from: server)
        let turns = Turns(atOnce: 1)
        let gate = Gate()
        let holder = Task { await turns.take { await gate.wait() } }
        while !gate.wasReached { await Task.yield() }

        let syncer = Syncer(fetcher: server, indexTurns: turns)
        _ = try await syncer.refresh(known, now: now) // returns with the only turn taken
        #expect(server.requests().last?.path == Self.index)

        known.lastError = "It didn't answer."
        let (failed, new) = (known, followed())
        let waiting = [Task { try await syncer.refresh(failed, now: now) }, Task { try await syncer.refresh(new, now: now) }]
        while server.seen("blyg.json") < 2 { await Task.yield() }
        for _ in 0..<50 { await Task.yield() }
        #expect(server.seen(Self.index) == 0)
        gate.release()
        await holder.value
        for refresh in waiting { _ = try await refresh.value }
        #expect(server.seen(Self.index) == 2)
    }

    // MARK: Hosts that let files be kept for a while

    /// Through the real fetcher and its session's cache: `max-age=600`, as static hosts send.
    @Test func aNewPostIsFoundOnAHostThatSendsMaxAge() async throws {
        let syncer = Syncer(fetcher: URLSessionFetcher())
        let server = ValidatingServer(posts: ValidatingServer.posts(2))
        let host = try await KeepingHost(server)
        defer { host.stop() }
        var blyg = SavedBlyg(origin: host.origin, manifest: Manifest(blyg: "0.4"), addedAt: now)
        blyg = try await syncer.refresh(blyg, now: now)
        #expect(blyg.items.count == 2)

        server.add("new"); server.edit("p0")
        blyg = try await syncer.refresh(blyg, now: now)
        #expect(blyg.items["new"]?.isShowable == true)
        #expect(blyg.items["p0"]?.version == 2) // its document, kept by the session at version 1, is asked for again too

        // With no validator for the index (a post failed), it's still the server that answers.
        server.add("missing"); server.fail("items/missing.json", with: 500)
        blyg = try await syncer.refresh(blyg, now: now)
        #expect(blyg.validators?.index == nil)
        server.add("newer")
        blyg = try await syncer.refresh(blyg, now: now)
        #expect(blyg.items["newer"]?.isShowable == true)
    }
}

private extension ValidatingServer {
    /// How many requests for `path` have been made since `requests()` was last asked.
    func seen(_ path: String) -> Int { state.withLock { $0.requests.count { $0.path == path } } }
}

/// A `ValidatingServer` on this device's own loopback, for the real fetcher: every file is `max-age=600`, so its session
/// may keep it and answer from what it kept.
private final class KeepingHost: Sendable {
    let origin: URL
    private let listener: NWListener

    init(_ server: ValidatingServer) async throws {
        let listener = try NWListener(using: .tcp, on: .any)
        listener.newConnectionHandler = { connection in
            connection.start(queue: .global())
            Self.answer(connection, from: server, read: Data())
        }
        let port = await withCheckedContinuation { continuation in
            listener.stateUpdateHandler = { state in
                guard case .ready = state else { return }
                listener.stateUpdateHandler = nil
                continuation.resume(returning: listener.port!.rawValue)
            }
            listener.start(queue: .global())
        }
        self.listener = listener
        origin = URL(string: "http://127.0.0.1:\(port)/")!
    }

    func stop() { listener.cancel() }

    /// Reads one request, answers it and closes the connection.
    private static func answer(_ connection: NWConnection, from server: ValidatingServer, read: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, _, error in
            guard let data, error == nil else { return connection.cancel() }
            let read = read + data
            guard let end = read.firstRange(of: Data("\r\n\r\n".utf8)) else { return answer(connection, from: server, read: read) }
            let lines = String(decoding: read[..<end.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
            let path = lines[0].split(separator: " ")[1]
            var headers: [String: String] = [:]
            for line in lines.dropFirst() {
                let parts = line.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                if parts.count == 2 { headers[parts[0]] = parts[1] }
            }
            Task { [headers] in
                guard let found = try? await server.get(URL(string: "http://127.0.0.1\(path)")!, headers: headers) else { return connection.cancel() }
                var head = "HTTP/1.1 \(found.status) Answer\r\nContent-Type: application/json\r\nCache-Control: max-age=600\r\nConnection: close\r\n"
                if let etag = found.etag { head += "ETag: \(etag)\r\n" }
                if found.status != 304 { head += "Content-Length: \(found.data.count)\r\n" }
                connection.send(content: Data((head + "\r\n").utf8) + found.data, completion: .contentProcessed { _ in connection.cancel() })
            }
        }
    }
}
