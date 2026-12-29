import Foundation
import os
import Testing
@testable import Blyg

/// The two blygs' files, from a table. Knows which of them it has answered, and can give one a validator.
private final class ArrivingServer: Fetching, @unchecked Sendable {
    let files = FakeFetcher()
    private let state = OSAllocatedUnfairLock(initialState: (answered: [String](), tags: [String: String]()))

    /// The documents answered so far, by id.
    var documents: Set<String> {
        Set(state.withLock { $0.answered }.filter { $0.contains("/items/") && !$0.hasSuffix("index.json") }
            .map { URL(string: $0)!.deletingPathExtension().lastPathComponent })
    }
    func forget() { state.withLock { $0.answered = [] } }
    func tag(_ url: String, _ etag: String) { state.withLock { $0.tags[url] = etag } }

    func get(_ url: URL) async throws -> FetchResult {
        var result = try await files.get(url)
        result.etag = state.withLock { $0.answered.append(url.absoluteString); return $0.tags[url.absoluteString] }
        return result
    }

    /// Gives the first blyg these posts, newest first, a minute apart.
    func publish(_ ids: [String], versions: [String: Int] = [:], withdrawn: [String] = []) {
        func date(_ n: Int) -> String { Date(timeInterval: Double(-n * 60 - 3600), since: feedNow).formatted(.iso8601) }
        func kind(_ id: String) -> String { withdrawn.contains(id) ? "withdrawn" : "fragment" }
        files.set("https://second.example/items/index.json", .init(body: #"{"items":["# + ids.enumerated().map { n, id in
            #"{"id":"\#(id)","kind":"\#(kind(id))","updated":"\#(date(n))","version":\#(versions[id] ?? 1)}"#
        }.joined(separator: ",") + "]}"))
        for (n, id) in ids.enumerated() {
            files.set(ArrivingPostsTests.document(id), .init(body: #"{"blyg":"0.4","id":"\#(id)","kind":"\#(kind(id))","created":"\#(date(n))","updated":"\#(date(n))","#
                + #""version":\#(versions[id] ?? 1),"content_html":"<p>Post \#(n).</p>","media":[],"changelog":[]}"#))
        }
    }
}

/// A blyg's posts used to show, and be saved, only once every one of its documents had come or failed: with a dropped
/// connection, up to 100 seconds after the first had arrived. Only a blyg with nothing saved yet shows them sooner.
@Suite("A new blyg's posts show as they arrive") @MainActor
struct ArrivingPostsTests {
    static let origin = URL(string: "https://second.example/")!
    /// Newest first, as their index lists them.
    static let ids = ["5e5e5e5e5e5e5e5e5e5e5e5e5e", "4d4d4d4d4d4d4d4d4d4d4d4d4d", "3c3c3c3c3c3c3c3c3c3c3c3c3c", "2b2b2b2b2b2b2b2b2b2b2b2b2b"]

    @MainActor fileprivate struct Following {
        let model: LibraryModel
        let server: ArrivingServer
        let store: CountingStore
        let timeline: TimelineCounter

        var saved: SavedBlyg? { store.load().0.blygs.first { $0.origin == ArrivingPostsTests.origin } }
        var shown: [String] { model.timeline.map(\.document.id) }
    }

    /// A model following two blygs, both empty when they were last read. The first, `origin`, has since
    /// published `ids`. A pace of a minute instead keeps every rebuild for a refresh's end.
    private func following(pace: Duration = .milliseconds(20)) async throws -> Following {
        let server = ArrivingServer()
        for host in ["second", "third"] {
            server.files.set("https://\(host).example/blyg.json", .init(body: #"{"blyg":"0.4","title":"\#(host)"}"#))
            server.files.set("https://\(host).example/items/index.json", .init(body: #"{"items":[]}"#))
        }
        let store = CountingStore()
        let timeline = TimelineCounter()
        let model = LibraryModel(store: store, fetcher: server, tokens: MemoryTokenStore(), transport: FakeTransport([:]),
                                 buildTimeline: { timeline.build($0, showing: $1) }, timelinePace: pace)
        for host in ["second", "third"] { try await model.add("\(host).example") }
        await model.saveFinished()
        server.publish(Self.ids)
        timeline.reset()
        return Following(model: model, server: server, store: store, timeline: timeline)
    }

    nonisolated static func document(_ id: String) -> String { "https://second.example/items/\(id).json" }

    /// Holds back the oldest of the posts, as a link gone silent does. The other three come in.
    private func holdTheLast(_ f: Following) -> Gate { f.server.files.delay(Self.document(Self.ids[3])) }

    // MARK: Showing them

    @Test(arguments: [false, true]) func postsShowWhileAnotherIsStillOnItsWay(together: Bool) async throws {
        let f = try await following()
        defer { f.store.removeFiles() }
        let saves = f.store.saves
        let before = f.model.blyg(Self.origin)?.lastRefresh
        let silent = holdTheLast(f)

        let refresh = Task { if together { await f.model.refreshAll() } else { await f.model.refresh(Self.origin) } }
        await until { f.shown == Array(Self.ids.prefix(3)) } // in the feed's own order, whatever order they came in
        #expect(silent.wasReached)
        #expect(f.model.refreshing == [Self.origin])
        #expect(f.model.isRefreshingAny) // "updating…" stays until the last has come or failed

        // Only the posts are new: what the refresh says of the blyg waits for its end.
        let underWay = try #require(f.model.blyg(Self.origin))
        #expect(underWay.items.count == 3)
        #expect(underWay.lastRefresh == before)
        #expect(f.store.saves == saves) // and so does the save

        silent.release()
        await refresh.value
        await f.model.saveFinished()
        #expect(f.shown == Self.ids)
        #expect(f.store.saves == saves + 1)
        #expect(f.saved?.items.count == 4)
    }

    /// What's left at the end is what a refresh that hands over nothing early leaves.
    @Test func theSamePostsAreHeldInTheEnd() async throws {
        let f = try await following()
        defer { f.store.removeFiles() }
        let before = try #require(f.model.blyg(Self.origin))
        let silent = holdTheLast(f)
        let refresh = Task { await f.model.refresh(Self.origin) }
        await until { f.shown.count == 3 }
        silent.release()
        await refresh.value

        let after = try #require(f.model.blyg(Self.origin))
        let alone = try await Syncer(fetcher: f.server).refresh(before, now: try #require(after.lastRefresh))
        #expect(after == alone)
        #expect(f.model.timeline == f.model.library.timeline(now: feedNow))
    }

    /// However many posts come in, the feed is rebuilt at its pace and the views that read the library hear of them
    /// together: with a pace of a minute, once, at the end.
    @Test func aPostDoesNotCostARebuildOrASaveOfItsOwn() async throws {
        let f = try await following(pace: .seconds(60))
        defer { f.store.removeFiles() }
        let many = (0..<40).map { String(format: "%026d", $0) }
        f.server.publish(many)
        let saves = f.store.saves
        let silent = f.server.files.delay(Self.document(many[39]))

        let refresh = Task { await f.model.refreshAll() }
        await until { silent.wasReached && f.server.documents.count == 39 }
        await until { f.model.refreshing == [Self.origin] } // the other blyg is in
        #expect(f.timeline.builds == 0)
        #expect(f.store.saves == saves)
        silent.release()
        await refresh.value
        await f.model.saveFinished()
        #expect(f.timeline.builds == 1)
        #expect(f.store.saves == saves + 1)
        #expect(f.model.timeline.count == 40)
    }

    /// The everyday refresh, one new post, is as it was: the post comes with its refresh, and nothing is done twice.
    @Test func theLastPostToComeIsNotHandedOverEarly() async throws {
        let f = try await following()
        defer { f.store.removeFiles() }
        let handed = OSAllocatedUnfairLock(initialState: [String]())
        let before = try #require(f.model.blyg(Self.origin))
        let after = try await Syncer(fetcher: f.server).refresh(before) { item in handed.withLock { $0.append(item.id) } }
        #expect(handed.withLock { $0 }.count == 3)
        #expect(after.items.count == 4)

        f.server.publish([Self.ids[0]])
        handed.withLock { $0 = [] }
        let one = try await Syncer(fetcher: f.server).refresh(before) { item in handed.withLock { $0.append(item.id) } }
        #expect(handed.withLock { $0 } == [])
        #expect(one.items.count == 1)
    }

    // MARK: Failing

    @Test(arguments: ["blyg.json", "items/index.json"]) func aRefreshThatFailsOutrightChangesNothingStored(path: String) async throws {
        let f = try await following()
        defer { f.store.removeFiles() }
        await f.model.refresh(Self.origin) // four posts held
        f.server.publish(["6f6f6f6f6f6f6f6f6f6f6f6f6f"] + Self.ids)
        f.server.files.set("https://second.example/\(path)", .init(status: 500, body: ""))
        var expected = try #require(f.model.blyg(Self.origin))
        await f.model.refresh(Self.origin)
        expected.lastError = try #require(f.model.blyg(Self.origin)?.lastError)
        #expect(f.model.blyg(Self.origin) == expected)
        #expect(f.shown == Self.ids)
    }

    /// Asked to slow down at every document: nothing arrived, so nothing was handed over, and the refresh has failed.
    /// Once one post is in, the same answer keeps it, as before.
    @Test func aBusyServerKeepsWhatHadArrived() async throws {
        let f = try await following()
        defer { f.store.removeFiles() }
        for id in Self.ids { f.server.files.set(Self.document(id), .init(status: 429, body: "")) }
        await f.model.refresh(Self.origin)
        #expect(f.model.blyg(Self.origin)?.items.isEmpty == true)
        #expect(f.model.blyg(Self.origin)?.lastError != nil)

        f.server.publish(Self.ids)
        f.server.files.set(Self.document(Self.ids[3]), .init(status: 429, body: ""))
        let busy = holdTheLast(f)
        let refresh = Task { await f.model.refresh(Self.origin) }
        await until { f.shown.count == 3 }
        busy.release()
        await refresh.value
        #expect(f.shown == Array(Self.ids.prefix(3)))
        #expect(f.model.blyg(Self.origin)?.lastError == nil)
    }

    /// The connection goes, or one document can't be read: the rest stay, and the index is read whole again, since a post
    /// it lists isn't held (`SavedBlyg.indexValidator`). Nothing claims otherwise while the posts are coming in either.
    @Test func theIndexsValidatorWaitsForEveryPost() async throws {
        let f = try await following()
        defer { f.store.removeFiles() }
        f.server.tag("https://second.example/items/index.json", "\"one\"")
        let silent = holdTheLast(f)
        let refresh = Task { await f.model.refresh(Self.origin) }
        await until { f.shown.count == 3 }
        #expect(f.model.blyg(Self.origin)?.indexValidator == nil)
        f.server.files.set(Self.document(Self.ids[3]), nil)
        silent.release()
        await refresh.value
        #expect(f.model.blyg(Self.origin)?.items.count == 3)
        #expect(f.model.blyg(Self.origin)?.indexValidator == nil)

        f.server.publish(Self.ids)
        await f.model.refresh(Self.origin)
        #expect(f.model.blyg(Self.origin)?.items.count == 4)
        #expect(f.model.blyg(Self.origin)?.indexValidator?.etag == "\"one\"")
    }

    // MARK: Changes meanwhile

    @Test func settingsChangedWhileTheRefreshRunsAreKept() async throws {
        let f = try await following()
        defer { f.store.removeFiles() }
        let access = StudioAccess(canRead: false, canManage: false, canPoll: false, canDraft: true, canPublish: true)
        let silent = holdTheLast(f)
        let refresh = Task { await f.model.refresh(Self.origin) }
        await until { f.shown.count == 3 }
        f.model.setStudioAccess(access, for: Self.origin) // between two posts, and after three
        silent.release()
        await refresh.value
        #expect(f.model.blyg(Self.origin)?.studioAccess == access)
        #expect(f.model.blyg(Self.origin)?.items.count == 4)
    }

    /// Unfollowed with two posts in and two on their way; or followed again too, now with nothing published. `waiting`:
    /// no rebuild has come yet, so the posts that are in are still waiting for one when the unfollow comes.
    @Test(arguments: [false, true], [false, true]) func aBlygUnfollowedMeanwhileGetsNoneOfThem(again: Bool, waiting: Bool) async throws {
        let f = try await following(pace: waiting ? .seconds(60) : .milliseconds(20))
        defer { f.store.removeFiles() }
        let late = f.server.files.delay(Self.document(Self.ids[2]))
        let silent = holdTheLast(f)
        let refresh = Task { await f.model.refreshAll() }
        if waiting {
            await until { late.wasReached && silent.wasReached && f.server.documents.count == 2 }
            #expect(f.shown == [])
        } else {
            await until { f.shown.count == 2 }
        }
        f.model.remove(Self.origin)
        #expect(f.shown == [])
        if again {
            f.server.publish([])
            try await f.model.add("second.example")
        }
        // One more of the old refresh's posts, taken in by a rebuild while the new subscription is there.
        let builds = f.timeline.builds
        late.release()
        if !waiting { await until { f.timeline.builds > builds } }
        #expect(f.shown == [])
        #expect(f.model.blyg(Self.origin)?.items.count == (again ? 0 : nil))
        silent.release()
        await refresh.value
        await f.model.saveFinished()
        #expect(f.shown == [])
        #expect(f.model.blyg(Self.origin)?.items.count == (again ? 0 : nil))
        #expect(f.saved?.items.count == (again ? 0 : nil))
    }

    /// A first refresh that has ended leaves nothing behind to land on a later one's edit: here no rebuild has come since.
    @Test func anEditRightAfterAFirstRefreshStays() async throws {
        let f = try await following(pace: .seconds(60))
        defer { f.store.removeFiles() }
        let slow = f.server.files.delay("https://third.example/blyg.json")
        let refresh = Task { await f.model.refreshAll() }
        await until { slow.wasReached && f.model.refreshing == [URL(string: "https://third.example/")!] }
        f.server.publish(Self.ids, versions: Dictionary(uniqueKeysWithValues: Self.ids.map { ($0, 2) }))
        await f.model.refresh(Self.origin)
        #expect(f.model.blyg(Self.origin)?.items.values.map(\.version) == [2, 2, 2, 2])
        slow.release()
        await refresh.value
    }

    // MARK: Leaving the app

    /// What has arrived is saved as the app leaves the screen, though the refresh isn't over: iOS may never let it end.
    /// For a blyg refreshed alone too.
    @Test(arguments: [false, true]) func leavingTheAppSavesThePostsThatHaveArrived(together: Bool) async throws {
        let f = try await following()
        defer { f.store.removeFiles() }
        let saves = f.store.saves
        let silent = holdTheLast(f)
        let refresh = Task { if together { await f.model.refreshAll() } else { await f.model.refresh(Self.origin) } }
        await until { f.shown.count == 3 && (!together || f.model.refreshing == [Self.origin]) }
        #expect(f.store.saves == saves)

        f.model.enteredBackground()
        await f.model.saveFinished()
        #expect(f.store.saves == saves + 1)
        #expect(f.saved.map { Set($0.items.keys) } == Set(Self.ids.prefix(3)))
        #expect(f.model.refreshing == [Self.origin])

        silent.release()
        await refresh.value
        await f.model.saveFinished()
        #expect(f.saved?.items.count == 4)
    }

    /// The same for posts no rebuild has shown yet.
    @Test func leavingTheAppSavesPostsStillWaitingForARebuild() async throws {
        let f = try await following(pace: .seconds(60))
        defer { f.store.removeFiles() }
        let silent = holdTheLast(f)
        let refresh = Task { await f.model.refresh(Self.origin) }
        // Asked again until the third has been handed over, a moment after it's answered.
        await until { f.model.enteredBackground(); return f.model.blyg(Self.origin)?.items.count == 3 }
        await f.model.saveFinished()
        #expect(f.saved.map { Set($0.items.keys) } == Set(Self.ids.prefix(3)))
        #expect(f.timeline.builds == 0)
        silent.release()
        await refresh.value
    }

    /// In the background what comes in is saved with each rebuild, not at the refresh's end, which may never come; and
    /// not with a write for every post.
    @Test func inTheBackgroundPostsAreSavedAtTheFeedsPace() async throws {
        let f = try await following()
        defer { f.store.removeFiles() }
        let many = (0..<40).map { String(format: "%026d", $0) }
        f.server.publish(many)
        let silent = f.server.files.delay(Self.document(many[39]))
        let saves = f.store.saves
        f.model.enteredBackground()
        let refresh = Task { await f.model.refresh(Self.origin) }
        await until { f.saved?.items.count == 39 }
        #expect(f.store.saves - saves <= f.timeline.builds)
        #expect(f.model.refreshing == [Self.origin])
        silent.release()
        await refresh.value
        await f.model.saveFinished()
        #expect(f.saved?.items.count == 40)
    }

    // MARK: As it always was

    /// A blyg with posts saved: a new one, an edit and a withdrawal all come with the end of its refresh, in one rebuild
    /// and one save, also in the background.
    @Test(arguments: [false, true]) func aBlygWithPostsSavedChangesOnceWhenItsRefreshEnds(inBackground: Bool) async throws {
        let f = try await following()
        defer { f.store.removeFiles() }
        await f.model.refresh(Self.origin)
        await f.model.saveFinished()
        let new = ["6f6f6f6f6f6f6f6f6f6f6f6f6f", "7a7a7a7a7a7a7a7a7a7a7a7a7a"]
        f.server.publish(new + Self.ids, versions: [Self.ids[0]: 2, Self.ids[1]: 2], withdrawn: [Self.ids[1]])
        let silent = f.server.files.delay(Self.document(new[1]))
        let before = try #require(f.model.blyg(Self.origin))
        let (builds, saves) = (f.timeline.builds, f.store.saves)
        if inBackground { f.model.enteredBackground() }

        f.server.forget()
        let refresh = Task { await f.model.refresh(Self.origin) }
        await until { silent.wasReached && f.server.documents.count == 3 }
        try await Task.sleep(for: .milliseconds(60)) // three times the pace
        #expect(f.model.blyg(Self.origin) == before)
        #expect(f.shown == Self.ids)
        #expect(f.timeline.builds == builds)
        #expect(f.store.saves == saves)
        silent.release()
        await refresh.value
        await f.model.saveFinished()
        #expect(Set(f.shown) == Set(new + Self.ids).subtracting([Self.ids[1]]))
        #expect(f.model.blyg(Self.origin)?.items[Self.ids[0]]?.version == 2)
        #expect(f.timeline.builds == builds + 1)
        #expect(f.store.saves == saves + 1)
    }

    /// Add a blyg closes when `add` returns: still only once every post has come or failed, and a post that fails is
    /// still no error.
    @Test func addingABlygStillReturnsWithTheLastPost() async throws {
        let f = try await following()
        defer { f.store.removeFiles() }
        f.model.remove(Self.origin)
        let silent = holdTheLast(f)
        f.server.files.set(Self.document(Self.ids[3]), nil)
        var returned: URL?
        let adding = Task { returned = try await f.model.add("second.example") }
        await until { f.shown.count == 3 }
        #expect(returned == nil)
        silent.release()
        try await adding.value
        #expect(returned == Self.origin)
        #expect(f.shown == Array(Self.ids.prefix(3)))
    }

    // MARK: At random

    /// Made-up blygs with posts of every kind, documents that fail, are garbled or are newer than their index says, in any
    /// order; an app closed at any moment of the first refresh and opened again; then edits, withdrawals and new posts.
    /// While a first refresh runs, no post shown goes away or changes. After each refresh the blyg is what a refresh that
    /// hands over nothing makes of the same files, and in the end it's as if the app had never been closed.
    @Test(arguments: 0..<60) func whateverHappensTheEndIsTheSame(seed: UInt64) async throws {
        var random = Seeded(state: seed)
        let server = RandomServer(seed: seed)
        let origin = RandomServer.origin
        let start = SavedBlyg(origin: origin, manifest: Manifest(blyg: "0.4"), addedAt: Date(timeIntervalSince1970: 0))

        func open(_ library: Library) -> (LibraryModel, KeptLibrary) {
            let store = KeptLibrary(library)
            return (LibraryModel(store: store, fetcher: server, tokens: MemoryTokenStore(), transport: FakeTransport([:]),
                                 buildTimeline: { $0.timeline(now: feedNow, reusing: $1) }, timelinePace: .milliseconds(1)), store)
        }
        func shown(_ model: LibraryModel) -> [String: ItemDocument] {
            Dictionary(uniqueKeysWithValues: model.timeline.map { ($0.document.id, $0.document) })
        }

        var (model, store) = open(Library(blygs: [start]))
        var isOver = false
        let first = model
        let refresh = Task { await first.refreshAll(); isOver = true }
        let closesAt = Bool.random(using: &random) ? Int.random(in: 0...30, using: &random) : nil
        var held: [String: ItemDocument] = [:], step = 0
        while !isOver, step != closesAt {
            let now = shown(model)
            #expect(held.allSatisfy { now[$0.key] == $0.value }, "a post went away or changed")
            held = now
            step += 1
            try await Task.sleep(for: .microseconds(500))
        }
        if !isOver { // closed for good: only what's saved is left
            model.enteredBackground()
            await model.saveFinished()
            let (saved, kept) = (try #require(store.library.blygs.first), shown(model))
            #expect(saved.lastRefresh != nil || saved.indexValidator == nil) // half a refresh is never taken for a whole one
            #expect(kept.allSatisfy { saved.items[$0.key]?.document == $0.value })
            let left = store.library
            await refresh.value // its files are on their way still: they reach only the model that's gone
            (model, store) = open(left)
        }
        for _ in 0..<4 {
            server.change()
            let before = try #require(model.blyg(origin))
            await model.refreshAll()
            let after = try #require(model.blyg(origin))
            if let now = after.lastRefresh, after.lastError == nil {
                let plain = try await Syncer(fetcher: server).refresh(before, now: now)
                #expect(after.items == plain.items)
                #expect((after.indexValidator == nil) == (plain.indexValidator == nil))
            }
            #expect(model.timeline == model.library.timeline(now: feedNow))
        }
        server.heal()
        await model.refreshAll()
        var other = start
        for _ in 0..<2 { other = try await Syncer(fetcher: server).refresh(other) }
        let end = try #require(model.blyg(origin))
        #expect(end.items.mapValues(\.document) == other.items.mapValues(\.document))
        #expect(end.items.mapValues(\.version) == other.items.mapValues(\.version))
    }
}

/// The same numbers for the same seed, so a run that fails can be run again.
private struct Seeded: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// The saved file, in memory.
private final class KeptLibrary: LibraryPersisting, @unchecked Sendable {
    private let kept: OSAllocatedUnfairLock<Library>
    init(_ library: Library) { kept = OSAllocatedUnfairLock(initialState: library) }
    var library: Library { kept.withLock { $0 } }
    func load() -> (Library, LibraryStore.LoadOutcome) { (library, .loaded) }
    func save(_ library: Library) throws { kept.withLock { $0 = library } }
}

/// One made-up blyg whose files fail, lag and change at random.
private final class RandomServer: Fetching, @unchecked Sendable {
    static let origin = URL(string: "https://random.example/")!
    private enum Trouble: CaseIterable { case none, none2, none3, missing, garbled, dropped, other, newer }
    private struct Post { var id: String, kind: String, version: Int, trouble: Trouble }
    private struct State { var random: Seeded, posts: [Post], made: Int }
    private let state: OSAllocatedUnfairLock<State>

    init(seed: UInt64) {
        var random = Seeded(state: seed &+ 1000)
        let count = Int.random(in: 0...25, using: &random)
        let posts = (0..<count).map { Self.post($0, &random) }
        state = OSAllocatedUnfairLock(initialState: State(random: random, posts: posts, made: count))
    }

    private static func post(_ n: Int, _ random: inout Seeded) -> Post {
        Post(id: "p\(n)", kind: ["fragment", "fragment", "thread", "withdrawn", "hologram"].randomElement(using: &random)!,
             version: Int.random(in: 1...3, using: &random), trouble: Trouble.allCases.randomElement(using: &random)!)
    }

    /// New posts, edits, withdrawals, and other documents failing.
    func change() {
        state.withLock { state in
            for index in state.posts.indices {
                state.posts[index].trouble = Trouble.allCases.randomElement(using: &state.random)!
                switch Int.random(in: 0..<6, using: &state.random) {
                case 0: state.posts[index].version += 1
                case 1: state.posts[index].version += 1; state.posts[index].kind = "withdrawn"
                default: break
                }
            }
            for _ in 0..<Int.random(in: 0...3, using: &state.random) {
                state.posts.insert(Self.post(state.made, &state.random), at: 0)
                state.made += 1
            }
        }
    }

    /// Every document can be read, and the versions the index lists are above any served early.
    func heal() {
        state.withLock { state in
            for index in state.posts.indices { state.posts[index].trouble = .none; state.posts[index].version += 2 }
        }
    }

    func get(_ url: URL) async throws -> FetchResult {
        let path = String(url.path().dropFirst())
        let (posts, lag) = state.withLock { ($0.posts, Int.random(in: 0...3, using: &$0.random)) }
        if lag > 0 { try? await Task.sleep(for: .microseconds(lag * 700)) }
        func date(_ post: Post) -> String {
            Date(timeInterval: Double((Int(post.id.dropFirst()) ?? 0) * 60 - 86_400), since: feedNow).formatted(.iso8601)
        }
        var body = "", tag: String?
        switch path {
        case "blyg.json": body = #"{"blyg":"0.4"}"#
        case "items/index.json":
            body = #"{"items":["# + posts.map { #"{"id":"\#($0.id)","kind":"\#($0.kind)","updated":"\#(date($0))","version":\#($0.version)}"# }.joined(separator: ",") + "]}"
            tag = "\"\(body.hashValue)\""
        default:
            guard let post = posts.first(where: { path == "items/\($0.id).json" }) else { throw URLError(.badURL) }
            if post.trouble == .dropped { throw URLError(.networkConnectionLost) }
            if post.trouble == .missing { return FetchResult(data: Data(), finalURL: url, status: 404) }
            let version = post.version + (post.trouble == .newer ? 1 : 0)
            body = post.trouble == .garbled ? "{" : #"{"blyg":"0.4","id":"\#(post.trouble == .other ? "p0x" : post.id)","kind":"\#(post.kind)","created":"\#(date(post))","updated":"\#(date(post))","#
                + #""version":\#(version),"content_html":"<p>\#(post.id) v\#(version)</p>","media":[],"changelog":[]}"#
        }
        return FetchResult(data: Data(body.utf8), finalURL: url, status: 200, etag: tag)
    }
}
