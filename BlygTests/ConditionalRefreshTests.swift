import Foundation
import Network
import os
import Testing
@testable import Blyg

/// A made-up blyg on a server that gives every file an ETag of its own, and a bodyless 304 to a request that sends back
/// the current one. Records every request. It can also get all that wrong, in the ways servers do.
final class ValidatingServer: Fetching, @unchecked Sendable {
    struct Post { var id: String, version = 1, kind = "fragment" }
    struct Request: Equatable { var path: String, headers: [String: String], status: Int }

    enum Tags: CaseIterable {
        case honest, none
        /// The file changes and its ETag doesn't, so a 304 comes for a file that has changed.
        case stuck
        /// Every conditional request gets a 304, whatever it asks with.
        case alwaysUnchanged
        /// Not ETags as HTTP writes them. `*` sent back would match any file at all.
        case star, unquoted, empty
    }

    private struct State {
        var posts: [Post] = []
        var title = "A blyg"
        var updated = ""
        var indexPath = "items/index.json"
        var failing: [String: Int] = [:]
        var tags = Tags.honest
        var dropped = false
        var requests: [Request] = []
    }
    private let state = OSAllocatedUnfairLock(initialState: State())

    init(posts: [Post], tags: Tags = .honest) { state.withLock { $0.posts = posts; $0.tags = tags } }

    static func posts(_ count: Int) -> [Post] { (0..<count).map { Post(id: "p\($0)") } }

    var posts: [Post] {
        get { state.withLock { $0.posts } }
        set { state.withLock { $0.posts = newValue } }
    }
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
    /// What the manifest says it was last updated, which a publisher needn't keep right: only a test that says so does.
    func sayUpdated(_ when: String) { state.withLock { $0.updated = when } }
    func moveIndex(to path: String) { state.withLock { $0.indexPath = path } }
    /// The file at `path` answers with this status; nil ends that.
    func fail(_ path: String, with status: Int?) { state.withLock { $0.failing[path] = status } }
    /// Item documents can't be reached, as when the connection drops once the index is in.
    func dropAfterIndex(_ dropped: Bool) { state.withLock { $0.dropped = dropped } }

    /// The requests since this was last asked.
    func requests() -> [Request] { state.withLock { state in defer { state.requests = [] }; return state.requests } }

    func get(_ url: URL) async throws -> FetchResult { try await get(url, headers: [:]) }

    func get(_ url: URL, headers: [String: String]) async throws -> FetchResult {
        let path = String(url.path().dropFirst())
        return try state.withLock { state in
            func result(_ status: Int, _ body: String = "", tag: String? = nil) -> FetchResult {
                state.requests.append(Request(path: path, headers: headers, status: status))
                return FetchResult(data: Data(body.utf8), finalURL: url, status: status, contentType: "application/json", etag: tag)
            }
            if let status = state.failing[path] { return result(status) }
            let body: String
            if path == "blyg.json" {
                body = #"{"blyg":"0.4","title":"\#(state.title)","updated":"\#(state.updated)","items":"\#(state.indexPath)"}"#
            } else if path == state.indexPath {
                body = #"{"items":["# + state.posts.enumerated().map { n, post in
                    #"{"id":"\#(post.id)","kind":"\#(post.kind)","updated":"\#(Self.date(n))","version":\#(post.version)}"#
                }.joined(separator: ",") + "]}"
            } else if let n = state.posts.firstIndex(where: { path == "items/\($0.id).json" }) {
                if state.dropped { throw URLError(.networkConnectionLost) }
                let post = state.posts[n]
                body = #"{"blyg":"0.4","id":"\#(post.id)","kind":"\#(post.kind)","created":"\#(Self.date(n))","updated":"\#(Self.date(n))","#
                    + #""version":\#(post.version),"content_html":"<p>\#(post.id) v\#(post.version)</p>","media":[],"changelog":[]}"#
            } else {
                return result(404)
            }
            let tag: String? = switch state.tags {
            case .honest, .alwaysUnchanged: "W/\"\(body.hashValue)\""
            case .none: nil
            case .stuck: "\"\(path)\""
            case .star: "*"
            case .unquoted: "abc"
            case .empty: ""
            }
            let asked = headers["If-None-Match"]
            let isUnchanged = asked != nil && (asked == tag || asked == "*" || state.tags == .alwaysUnchanged)
            return isUnchanged ? result(304) : result(200, body, tag: tag)
        }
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
    static let day: TimeInterval = 86_400

    private func followed() -> SavedBlyg { SavedBlyg(origin: Self.origin, manifest: Manifest(blyg: "0.4"), addedAt: now) }

    private func refresh(_ blyg: SavedBlyg, from server: ValidatingServer, cap: Int = 50, after: TimeInterval = 0) async throws -> SavedBlyg {
        var syncer = Syncer(fetcher: server)
        syncer.maxDocumentsPerRefresh = cap
        return try await syncer.refresh(blyg, now: now.addingTimeInterval(after))
    }

    /// How the index was answered in the requests since they were last asked for.
    private func indexAnswers(_ server: ValidatingServer) -> [Int] { server.requests().filter { $0.path == Self.index }.map(\.status) }

    @Test func nothingNewIsTheManifestAndABodylessAnswer() async throws {
        let server = ValidatingServer(posts: ValidatingServer.posts(3))
        var blyg = try await refresh(followed(), from: server)
        #expect(server.requests().map(\.status) == [200, 200, 200, 200, 200])
        for minutes in [1.0, 2, 3] {
            var expected = blyg
            blyg = try await refresh(blyg, from: server, after: minutes * 60)
            #expect(server.requests().map { "\($0.path) \($0.status)" } == ["blyg.json 200", "items/index.json 304"])
            expected.lastRefresh = now.addingTimeInterval(minutes * 60)
            #expect(blyg == expected)
        }
    }

    @Test func newEditedAndWithdrawnPostsArrive() async throws {
        let server = ValidatingServer(posts: ValidatingServer.posts(4))
        var blyg = try await refresh(followed(), from: server)
        _ = server.requests()
        server.add("new"); server.edit("p1"); server.withdraw("p2")
        blyg = try await refresh(blyg, from: server)
        // The index has changed, and only the three posts are fetched.
        #expect(Set(server.requests().dropFirst(2).map(\.path)) == ["items/new.json", "items/p1.json", "items/p2.json"])
        #expect(blyg.items["new"]?.isShowable == true)
        #expect(blyg.items["p1"]?.document?.contentHTML == "<p>p1 v2</p>")
        #expect(blyg.items["p2"]?.document == nil)
        #expect(blyg.items["p2"]?.version == 2)
        _ = try await refresh(blyg, from: server)
        #expect(indexAnswers(server) == [304]) // a withdrawn post is held too
    }

    @Test func postsPastTheCapStillArrive() async throws {
        let server = ValidatingServer(posts: ValidatingServer.posts(5))
        var blyg = followed()
        for held in [2, 4, 5] {
            blyg = try await refresh(blyg, from: server, cap: 2)
            #expect(blyg.items.count == held)
            #expect((blyg.indexValidator != nil) == (held == 5))
        }
        _ = server.requests()
        blyg = try await refresh(blyg, from: server, cap: 2)
        #expect(indexAnswers(server) == [304])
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
            #expect(blyg.indexValidator == nil)
        }
        server.fail("items/p1.json", with: nil)
        blyg = try await refresh(blyg, from: server)
        #expect(blyg.items["p1"]?.version == 2)
        #expect(blyg.indexValidator != nil)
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
        #expect(blyg.indexValidator == nil) // the build that knows it must find it in the index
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

    // 16733792557801344917: A wrong "unchanged" doesn't last

    /// Any change to the manifest has the index read whole: a new post, a move, a new name.
    @Test(arguments: [ValidatingServer.Tags.stuck, .alwaysUnchanged])
    func aNewPostTheManifestTellsOfIsFoundWhateverTheServerSaysOfTheIndex(tags: ValidatingServer.Tags) async throws {
        let server = ValidatingServer(posts: ValidatingServer.posts(2), tags: tags)
        var blyg = try await refresh(followed(), from: server)
        server.add("new")
        server.sayUpdated("2026-12-27T12:00:00Z")
        blyg = try await refresh(blyg, from: server)
        #expect(blyg.items["new"]?.isShowable == true)

        server.add("newer")
        server.moveIndex(to: "archive.json")
        blyg = try await refresh(blyg, from: server)
        #expect(blyg.items["newer"]?.isShowable == true)
    }

    /// The worst case: a server wrong about the index, whose manifest doesn't tell of the post either.
    @Test(arguments: [ValidatingServer.Tags.stuck, .alwaysUnchanged])
    func aPostHiddenByAWrongAnswerIsFoundWithinAWeek(tags: ValidatingServer.Tags) async throws {
        let server = ValidatingServer(posts: ValidatingServer.posts(2), tags: tags)
        var blyg = try await refresh(followed(), from: server)
        server.add("new")
        blyg = try await refresh(blyg, from: server, after: Self.day)
        #expect(blyg.items["new"] == nil) // this is what a wrong answer does
        blyg = try await refresh(blyg, from: server, after: 7 * Self.day + 1)
        #expect(blyg.items["new"]?.isShowable == true)
        // And from then, the next week begins.
        #expect((10 * Self.day...14 * Self.day + 1).contains(try #require(blyg.indexValidator).readAgain.timeIntervalSince(now)))
    }

    @Test func aBlygReadWhileTheClockWasWrongIsStillReadAgain() async throws {
        let server = ValidatingServer(posts: ValidatingServer.posts(2), tags: .stuck)
        var blyg = try await refresh(followed(), from: server, after: 3650 * Self.day)
        server.add("new")
        blyg = try await refresh(blyg, from: server) // the clock is right again, ten years earlier
        #expect(blyg.items["new"]?.isShowable == true)
    }

    /// Sent back, these would mean nothing, or anything: such a blyg is refreshed as if it had sent none.
    @Test(arguments: [ValidatingServer.Tags.none, .star, .unquoted, .empty])
    func anETagThatIsntOneIsNotSentBack(tags: ValidatingServer.Tags) async throws {
        let server = ValidatingServer(posts: ValidatingServer.posts(2), tags: tags)
        var blyg = try await refresh(followed(), from: server)
        #expect(blyg.indexValidator == nil)
        server.add("new")
        blyg = try await refresh(blyg, from: server)
        #expect(blyg.items["new"]?.isShowable == true)
        #expect(server.requests().allSatisfy { $0.headers["If-None-Match"] == nil })
    }

    @Test func aServerPutBackToAnOldCopyIsFollowedOnFromThere() async throws {
        let server = ValidatingServer(posts: ValidatingServer.posts(2))
        let old = server.posts
        var blyg = try await refresh(followed(), from: server)
        server.add("lost"); server.edit("p0")
        blyg = try await refresh(blyg, from: server)
        server.posts = old
        blyg = try await refresh(blyg, from: server)
        #expect(blyg.items["p0"]?.version == 2) // a replay below the watermark (§13.3)
        server.add("new")
        blyg = try await refresh(blyg, from: server)
        #expect(blyg.items["new"]?.isShowable == true)
    }

    /// Whatever code did it, and whether or not it knew of the validator.
    @Test func aPostTakenOutOfTheSavedOnesIsFetchedAgain() async throws {
        let server = ValidatingServer(posts: ValidatingServer.posts(3))
        server.withdraw("p2")
        let whole = try await refresh(followed(), from: server)
        let losses: [(inout SavedBlyg) -> Void] = [
            { $0.items["p1"] = nil }, { $0.items["p2"] = nil }, { $0.items = [:] },
            { $0.items["p1"]?.document = nil }, { $0.items["p1"]?.version = 0 },
            { $0.items["p2"]?.kind = "fragment" },
        ]
        for (n, lose) in losses.enumerated() {
            var blyg = whole
            lose(&blyg)
            #expect(blyg != whole)
            blyg = try await refresh(blyg, from: server)
            #expect(blyg.items == whole.items, "loss \(n)")
        }
    }

    /// On a slow link a whole index can be why a refresh failed: one that's due waits for a refresh that went through.
    @Test func anIndexThatIsDueDoesntKeepABlygFromBeingRefreshed() async throws {
        let server = ValidatingServer(posts: ValidatingServer.posts(2))
        var blyg = try await refresh(followed(), from: server)
        blyg.lastError = "Its archive index didn't answer."
        _ = server.requests()
        blyg = try await refresh(blyg, from: server, after: 8 * Self.day)
        #expect(indexAnswers(server) == [304])
        #expect(blyg.lastError == nil)
        _ = try await refresh(blyg, from: server, after: 8 * Self.day + 60)
        #expect(indexAnswers(server) == [200])
    }

    /// Two copies of one follow, the same but that one never has anything to ask with, as before this existed. Posts
    /// come, change, go and fail at random, and the two hold the same after every refresh.
    @Test(arguments: 0..<20) func aBlygHoldsWhatItWouldHaveWithoutAsking(seed: UInt64) async throws {
        var random = Seeded(state: seed)
        let server = ValidatingServer(posts: ValidatingServer.posts(6))
        var asking = followed(), reading = followed(), unchanged = 0
        for step in 0..<60 {
            let ids = server.posts.filter { $0.kind != "withdrawn" }.map(\.id), id = ids.randomElement(using: &random)
            switch Int.random(in: 0..<14, using: &random) {
            case 0, 1: server.add("s\(step)")
            case 2: if let id { server.edit(id) }
            case 3: if let id { server.withdraw(id) }
            case 4: if let id { server.fail("items/\(id).json", with: [404, 429, 500].randomElement(using: &random)) }
            case 5: server.dropAfterIndex(true)
            case 6: server.fail([Self.index, "blyg.json"].randomElement(using: &random)!, with: 500)
            case 7: if let id { asking.items[id] = nil; reading.items[id] = nil }
            case 8, 9, 10: // all is well again
                server.dropAfterIndex(false)
                for path in server.posts.map({ "items/\($0.id).json" }) + [Self.index, "blyg.json"] { server.fail(path, with: nil) }
            default: break // nothing new
            }
            let cap = Int.random(in: 1...8, using: &random), after = Double(step) * Self.day / 4
            _ = server.requests()
            let new = try? await refresh(asking, from: server, cap: cap, after: after)
            unchanged += indexAnswers(server).count { $0 == 304 }
            reading.indexValidator = nil
            let old = try? await refresh(reading, from: server, cap: cap, after: after)
            #expect((new == nil) == (old == nil), "step \(step)")
            asking = new ?? asking
            reading = old ?? reading
            asking.lastError = new == nil ? "failed" : nil
            #expect(asking.items == reading.items && asking.manifest == reading.manifest, "step \(step)")
        }
        #expect(unchanged > 0)
    }

    private struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 { // SplitMix64
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    // 16733792557801344917: The saved file

    @Test func itIsSavedAndStillGoesWithThePostsReadBack() async throws {
        let server = ValidatingServer(posts: ValidatingServer.posts(2))
        var blyg = try await refresh(followed(), from: server)
        let store = LibraryStore(directory: FileManager.default.temporaryDirectory.appending(path: "blyg tests \(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: store.directory) }
        try store.save(Library(blygs: [blyg]))
        let loaded = try #require(store.load().0.blygs.first)
        #expect(loaded.indexValidator?.held == loaded.heldMark)
        _ = server.requests()
        _ = try await refresh(loaded, from: server)
        #expect(indexAnswers(server) == [304])

        // A file from before it has no such key.
        blyg.indexValidator = nil
        let old = try JSONEncoder().encode(blyg)
        #expect(!String(decoding: old, as: UTF8.self).contains("indexValidator"))
        #expect(try JSONDecoder().decode(SavedBlyg.self, from: old) == blyg)
    }

    /// It's saved, so it can't change from one launch to the next, as Swift's own hashes do.
    @Test func theMarkOfWhatIsHeldIsTheSameAtEveryLaunch() async throws {
        let blyg = try await refresh(followed(), from: ValidatingServer(posts: ValidatingServer.posts(2)))
        #expect(blyg.heldMark == 16733792557801344917)
    }

    // 16733792557801344917: Hosts that let files be kept for a while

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

        // With nothing to ask with (a post failed), it's still the server that answers.
        server.add("missing"); server.fail("items/missing.json", with: 500)
        blyg = try await syncer.refresh(blyg, now: now)
        #expect(blyg.indexValidator == nil)
        server.add("newer")
        blyg = try await syncer.refresh(blyg, now: now)
        #expect(blyg.items["newer"]?.isShowable == true)
    }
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
