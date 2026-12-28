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
    func tag(_ url: String, _ etag: String) { state.withLock { $0.tags[url] = etag } }

    func get(_ url: URL) async throws -> FetchResult {
        var result = try await files.get(url)
        result.etag = state.withLock { $0.answered.append(url.absoluteString); return $0.tags[url.absoluteString] }
        return result
    }

    /// Gives the first blyg these posts, newest first, a minute apart.
    func publish(_ ids: [String]) {
        func date(_ n: Int) -> String { Date(timeInterval: Double(-n * 60 - 3600), since: feedNow).formatted(.iso8601) }
        files.set("https://second.example/items/index.json", .init(body: #"{"items":["# + ids.enumerated().map { n, id in
            #"{"id":"\#(id)","kind":"fragment","updated":"\#(date(n))","version":1}"#
        }.joined(separator: ",") + "]}"))
        for (n, id) in ids.enumerated() {
            files.set(ArrivingPostsTests.document(id), .init(body: #"{"blyg":"0.4","id":"\#(id)","kind":"fragment","created":"\#(date(n))","updated":"\#(date(n))","#
                + #""version":1,"content_html":"<p>Post \#(n).</p>","media":[],"changelog":[]}"#))
        }
    }
}

/// A blyg's posts used to show, and be saved, only once every one of its documents had come or failed: with a dropped
/// connection, up to 100 seconds after the first had arrived.
@Suite("Posts show as they arrive") @MainActor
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
                                 buildTimeline: { timeline.build($0) }, timelinePace: pace)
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
    /// it lists isn't held (`SyncValidators.index`). Nothing claims otherwise while the posts are coming in either.
    @Test func theIndexsValidatorWaitsForEveryPost() async throws {
        let f = try await following()
        defer { f.store.removeFiles() }
        f.server.tag("https://second.example/items/index.json", "\"one\"")
        let silent = holdTheLast(f)
        let refresh = Task { await f.model.refresh(Self.origin) }
        await until { f.shown.count == 3 }
        #expect(f.model.blyg(Self.origin)?.validators?.index == nil)
        f.server.files.set(Self.document(Self.ids[3]), nil)
        silent.release()
        await refresh.value
        #expect(f.model.blyg(Self.origin)?.items.count == 3)
        #expect(f.model.blyg(Self.origin)?.validators?.index == nil)

        f.server.publish(Self.ids)
        await f.model.refresh(Self.origin)
        #expect(f.model.blyg(Self.origin)?.items.count == 4)
        #expect(f.model.blyg(Self.origin)?.validators?.index?.etag == "\"one\"")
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

    /// In the background a post is saved as it comes in, without waiting for the feed's next rebuild.
    @Test func inTheBackgroundEachPostIsSavedAsItArrives() async throws {
        let f = try await following(pace: .seconds(60))
        defer { f.store.removeFiles() }
        let saves = f.store.saves
        let late = f.server.files.delay(Self.document(Self.ids[2]))
        let silent = holdTheLast(f)
        f.model.enteredBackground()
        let refresh = Task { await f.model.refresh(Self.origin) }
        await until { f.model.blyg(Self.origin)?.items.count == 2 }
        await f.model.saveFinished()
        #expect(f.saved.map { Set($0.items.keys) } == Set(Self.ids.prefix(2)))
        let after = f.store.saves
        #expect((1...2).contains(after - saves)) // two that come together may share a write

        late.release()
        await until { f.model.blyg(Self.origin)?.items.count == 3 }
        await f.model.saveFinished()
        #expect(f.saved.map { Set($0.items.keys) } == Set(Self.ids.prefix(3)))
        #expect(f.store.saves == after + 1)
        #expect(f.timeline.builds == 0)

        silent.release()
        await refresh.value
        await f.model.saveFinished()
        #expect(f.saved?.items.count == 4)
    }
}
