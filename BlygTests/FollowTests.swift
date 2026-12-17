import Foundation
import Security
import Testing
import os
@testable import Blyg

/// The share sheet's Follow (BLI-41): a request left in the Keychain, which the app follows as Add a blyg does.
struct FollowStoreTests {
    /// Services of this test's own, so it reads nothing the app or another test left.
    private func store() -> KeychainFollowStore {
        let id = UUID().uuidString
        return KeychainFollowStore(requestService: "test.follow-request.\(id)", followedService: "test.followed.\(id)")
    }

    private func clear(_ store: KeychainFollowStore) {
        for request in store.requests() { store.removeRequest(request.address) }
        SecItemDelete([kSecClass: kSecClassGenericPassword, kSecAttrService: store.followedService,
                       kSecUseDataProtectionKeychain: true] as [CFString: Any] as CFDictionary)
    }

    private let one = FollowRequest(address: URL(string: "https://sample.example/")!, title: "Sample Notes",
                                    asked: Date(timeIntervalSince1970: 100))
    private let two = FollowRequest(address: URL(string: "https://elsewhere.example/blyg/")!, title: "Elsewhere",
                                    asked: Date(timeIntervalSince1970: 50))

    /// The extension writes requests and the app reads them, in a Keychain both reach.
    @Test func requestsAreReadOldestFirstAndCleared() throws {
        let store = store()
        defer { clear(store) }
        #expect(store.requests().isEmpty)
        try store.save(one)
        try store.save(two)
        #expect(store.requests() == [two, one])
        store.removeRequest(two.address)
        #expect(store.requests() == [one])
    }

    @Test func askingAgainReplacesTheRequestForThatAddress() throws {
        let store = store()
        defer { clear(store) }
        var tried = one
        tried.tries = 2
        try store.save(tried)
        var again = one
        again.asked = Date(timeIntervalSince1970: 200)
        try store.save(again)
        #expect(store.requests() == [again])
    }

    /// The app's write about an older request leaves a newer tap for the same blyg as it is.
    @Test(arguments: [true, false])
    func anOlderRequestsWriteLeavesANewerOne(keychain: Bool) throws {
        let own = store()
        defer { clear(own) }
        let store: any FollowStore = keychain ? own : MemoryFollowStore()
        try store.save(one)
        var again = one
        again.asked = Date(timeIntervalSince1970: 200)
        try store.save(again)
        var tried = one
        tried.tries = 1
        try store.update(tried)
        store.remove(one)
        #expect(store.requests() == [again])
        var mine = again
        mine.tries = 2
        try store.update(mine)
        #expect(store.requests() == [mine])
        store.remove(mine)
        #expect(store.requests().isEmpty)
    }

    @Test func theFollowedListIsReplacedWhole() throws {
        let store = store()
        defer { clear(store) }
        #expect(store.followed().isEmpty)
        try store.saveFollowed([one.address, two.address])
        #expect(store.followed() == [one.address, two.address])
        try store.saveFollowed([two.address])
        #expect(store.followed() == [two.address])
    }
}

struct FollowOfferTests {
    @Test func aBlygsPageIsOfferedByItsTitle() async {
        let offer = await FollowOffer.check(URL(string: "https://sample.example/f/\(Fixtures.fragmentEdited)/")!,
                                            fetcher: FakeFetcher.sample(), store: MemoryFollowStore())
        #expect(offer == .offer(address: Fixtures.origin, title: "Sample Notes"))
    }

    @Test func aFollowedBlygAndOneAskedForAreNotOfferedAgain() async throws {
        let store = MemoryFollowStore()
        try store.save(FollowRequest(address: Fixtures.origin, title: "Sample Notes", asked: .now))
        let page = URL(string: "https://sample.example/")!
        #expect(await FollowOffer.check(page, fetcher: FakeFetcher.sample(), store: store) == .requested(title: "Sample Notes"))
        try store.saveFollowed([Fixtures.origin])
        #expect(await FollowOffer.check(page, fetcher: FakeFetcher.sample(), store: store) == .followed(title: "Sample Notes"))
    }

    /// Follow is offered for blygs only: a plain feed, and a page naming one, stay in Add a blyg.
    @Test(arguments: ["https://feeds.example/feed.xml", "https://page.example/"])
    func aPlainFeedIsNotOffered(address: String) async throws {
        let fetcher = FakeFetcher.sample()
        fetcher.set("https://page.example/", .init(body:
            #"<html><head><link rel="alternate" type="application/rss+xml" href="https://feeds.example/feed.xml"></head></html>"#))
        // Add a blyg follows it, so it's the sheet that leaves it out.
        #expect(try await Resolver(fetcher: fetcher).resolve(address).feed != nil)
        #expect(await FollowOffer.check(URL(string: address)!, fetcher: fetcher, store: MemoryFollowStore()) == nil)
    }
}

/// Sends as many megabytes as the address says, in pieces. Over eight it never finishes, so only a reader that
/// stops at the limit ever gets an answer.
private final class LargePage: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let megabytes = Int(request.url!.lastPathComponent)!
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!,
                            cacheStoragePolicy: .notAllowed)
        for _ in 0..<megabytes { client?.urlProtocol(self, didLoad: Data(count: 1024 * 1024)) }
        if megabytes <= 8 { client?.urlProtocolDidFinishLoading(self) }
    }
    override func stopLoading() {}
}

struct FetchLimitTests {
    private let fetcher: URLSessionFetcher = {
        let config = URLSessionFetcher.defaultConfiguration()
        config.protocolClasses = [LargePage.self]
        return URLSessionFetcher(configuration: config)
    }()

    /// The resolver reads pages up to 8 MB, in the extension too, and stops there.
    @Test(.timeLimit(.minutes(1))) func aPageIsReadUpToEightMegabytes() async throws {
        #expect(try await fetcher.get(URL(string: "https://large.example/8")!).data.count == 8 * 1024 * 1024)
        await #expect(throws: FetchError.tooLarge) { try await fetcher.get(URL(string: "https://large.example/9")!) }
    }
}

/// A page whose links and redirects all lead to another site, and a note of every address asked.
private final class OffSiteLinks: URLProtocol, @unchecked Sendable {
    static let asked = OSAllocatedUnfairLock(initialState: [String]())
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        Self.asked.withLock { $0.append(url.absoluteString) }
        if url.host() == "own.example", url.path() == "/blyg.json" {
            let target = URL(string: "https://redirected.example/blyg.json")!
            let response = HTTPURLResponse(url: url, statusCode: 302, httpVersion: nil, headerFields: ["Location": target.absoluteString])!
            client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: target), redirectResponse: response)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        } else {
            let page = url.host() == "own.example" && url.path() == "/post" ? """
            <html><head><link rel="blyg" href="https://linked.example/blyg.json">
            <link rel="alternate" type="application/rss+xml" href="https://feeds.example/feed.xml"></head></html>
            """ : Fixtures.manifest
            let status = url.path() == "/post" || url.host() != "own.example" ? 200 : 404
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!,
                                cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(page.utf8))
        }
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

struct FollowSiteTests {
    /// The plan: before any tap, the sheet asks the shared page's own site and no other.
    @Test func theCheckAsksNoOtherSite() async {
        let page = URL(string: "https://own.example/post")!
        let config = URLSessionFetcher.defaultConfiguration()
        config.protocolClasses = [OffSiteLinks.self]
        let offer = await FollowOffer.check(page, fetcher: URLSessionFetcher(configuration: config, confinedTo: page),
                                            store: MemoryFollowStore())
        #expect(offer == nil)
        let asked = OffSiteLinks.asked.withLock { $0 }
        #expect(asked.contains(page.absoluteString))
        #expect(asked.allSatisfy { URL(string: $0)?.host() == "own.example" })
    }

    /// The sheet closed: the resolver asks nothing more.
    @Test func aCancelledCheckAsksNoFurther() async {
        let fetcher = FakeFetcher.sample()
        let gate = fetcher.delay("https://sample.example/post/blyg.json")
        let check = Task { await FollowOffer.check(URL(string: "https://sample.example/post")!, fetcher: fetcher, store: MemoryFollowStore()) }
        await until { gate.wasReached }
        check.cancel()
        gate.release()
        _ = await check.value
        #expect(fetcher.requested == ["https://sample.example/post/blyg.json"])
    }
}

/// The app's side: what was asked for is followed through `add`, and the rules about following hold in every
/// library saved (`CountingStore` checks them).
@MainActor struct FollowPickupTests {
    private let elsewhere = Fixtures.elsewhereOrigin

    private func request(_ address: URL, asked: TimeInterval = 0) -> FollowRequest {
        FollowRequest(address: address, title: "Asked", asked: Date(timeIntervalSince1970: asked))
    }

    private func model(_ fetcher: FakeFetcher, _ follows: MemoryFollowStore, _ store: CountingStore) -> LibraryModel {
        LibraryModel(store: store, fetcher: fetcher, follows: follows, buildTimeline: { $0.timeline(now: feedNow) })
    }

    @Test func aRequestIsFollowedClearedAndListed() async throws {
        let store = CountingStore()
        defer { store.removeFiles() }
        let follows = MemoryFollowStore()
        try follows.save(request(Fixtures.origin))
        let model = model(.sample(), follows, store)
        await model.followRequested()
        await model.saveFinished()
        #expect(model.blyg(Fixtures.origin)?.items.isEmpty == false)
        #expect(follows.requests().isEmpty)
        #expect(follows.followed() == [Fixtures.origin])
        #expect(store.load().0.blygs.map(\.origin) == [Fixtures.origin])
        #expect(followRuleBreaks(in: model.library).isEmpty)

        model.remove(Fixtures.origin)
        #expect(follows.followed().isEmpty)
    }

    /// The list is what this phone follows, from the moment it opens.
    @Test func openingTheAppListsWhatItFollowsAndLeavesFeedsOut() async throws {
        let store = CountingStore()
        defer { store.removeFiles() }
        let first = model(.sample(), MemoryFollowStore(), store)
        try await first.add("sample.example")
        try await first.add(Fixtures.plainFeedURL.absoluteString)
        await first.saveFinished()
        let follows = MemoryFollowStore()
        _ = model(.sample(), follows, store)
        #expect(follows.followed() == [Fixtures.origin])
    }

    /// One try per launch, three in all, as for a Studio's list.
    @Test func anUnreachableRequestWaitsForTheNextLaunchAndIsGivenUpAfterThree() async throws {
        let store = CountingStore()
        defer { store.removeFiles() }
        let follows = MemoryFollowStore()
        try follows.save(request(Fixtures.origin))
        let dead = FakeFetcher.sample()
        dead.fail("sample.example", with: .timedOut)

        for launch in 1...2 {
            let model = model(dead, follows, store)
            await model.followRequested()
            let asked = dead.requestCount
            await model.followRequested() // coming to the foreground again
            #expect(dead.requestCount == asked)
            #expect(follows.requests().map(\.tries) == [launch])
        }
        await model(dead, follows, store).followRequested()
        #expect(follows.requests().isEmpty)
    }

    @Test func askingAgainAfterAFailureIsTriedInTheSameLaunch() async throws {
        let store = CountingStore()
        defer { store.removeFiles() }
        let follows = MemoryFollowStore()
        try follows.save(request(Fixtures.origin))
        let fetcher = FakeFetcher.sample()
        fetcher.fail("sample.example", with: .notConnectedToInternet)
        let model = model(fetcher, follows, store)
        await model.followRequested()
        fetcher.fail("sample.example", with: nil)
        try follows.save(request(Fixtures.origin, asked: 60))
        await model.followRequested()
        #expect(model.blyg(Fixtures.origin) != nil)
        #expect(follows.requests().isEmpty)
    }

    /// Rule 1 and 6: what's unfollowed doesn't come back, whether its turn is still to come or its answer on the way.
    @Test func aRequestDoesntBringBackABlygUnfollowedWhileItWasBeingFollowed() async throws {
        let store = CountingStore()
        defer { store.removeFiles() }
        let follows = MemoryFollowStore()
        try follows.save(request(Fixtures.origin))
        let fetcher = FakeFetcher.sample()
        let gate = fetcher.delayNext("https://sample.example/blyg.json")
        let model = model(fetcher, follows, store)
        let pickup = Task { await model.followRequested() }
        await until { gate.wasReached }
        // Added and unfollowed by hand while the request's own lookup is out.
        try await model.add("sample.example")
        model.remove(Fixtures.origin)
        gate.release()
        await pickup.value
        await model.saveFinished()
        #expect(model.blyg(Fixtures.origin) == nil)
        #expect(store.load().0.blygs.isEmpty)
        #expect(follows.requests().isEmpty)
    }

    @Test func unfollowingClearsARequestThatIsStillWaiting() async throws {
        let store = CountingStore()
        defer { store.removeFiles() }
        let follows = MemoryFollowStore()
        let model = model(.sample(), follows, store)
        try await model.add("sample.example")
        try follows.save(request(Fixtures.origin))
        model.remove(Fixtures.origin)
        await model.saveFinished()
        await self.model(.sample(), follows, store).followRequested()
        #expect(follows.requests().isEmpty)
        #expect(store.load().0.blygs.isEmpty)
    }

    /// Rule 5's like for requests: followed by hand, it's dealt with, and no later launch follows it again.
    @Test func addingByHandClearsARequestThatFailed() async throws {
        let store = CountingStore()
        defer { store.removeFiles() }
        let follows = MemoryFollowStore()
        try follows.save(request(Fixtures.origin))
        let fetcher = FakeFetcher.sample()
        fetcher.fail("sample.example", with: .timedOut)
        let model = model(fetcher, follows, store)
        await model.followRequested()
        fetcher.fail("sample.example", with: nil)
        try await model.add("sample.example")
        await model.saveFinished()
        #expect(follows.requests().isEmpty)
    }

    /// Rule 7: a request is all there is until the library is written.
    @Test func aRequestIsKeptWhileTheLibraryCantBeSaved() async throws {
        let store = CountingStore()
        defer { store.removeFiles() }
        let follows = MemoryFollowStore()
        try follows.save(request(Fixtures.origin))
        for n in 1...4 { store.failSave(n) }
        let model = model(.sample(), follows, store)
        await model.followRequested()
        #expect(model.blyg(Fixtures.origin) != nil)
        #expect(follows.requests().map(\.address) == [Fixtures.origin])
    }

    /// Follow approved the blyg the sheet showed: another blyg or a plain feed at that address isn't added.
    @Test(arguments: [("https://elsewhere.example/blyg/blyg.json", Fixtures.elsewhereManifest), (nil, Fixtures.plainFeed)] as [(String?, String)])
    func whatTheAddressLeadsToNowIsNotFollowed(movedTo: String?, body: String) async throws {
        let follows = MemoryFollowStore()
        let address = movedTo == nil ? Fixtures.plainFeedURL : Fixtures.origin
        try follows.save(request(address))
        let fetcher = FakeFetcher.sample()
        if let movedTo { fetcher.set("https://sample.example/blyg.json", .init(body: body, finalURL: movedTo)) }
        let model = LibraryModel(store: nil, fetcher: fetcher, follows: follows)
        await model.followRequested()
        #expect(model.library.blygs.isEmpty)
        #expect(follows.requests().map(\.tries) == [1])
    }

    /// Added by hand, or by a blogroll, the request stays until the library is on disk.
    @Test func anotherRouteClearsTheRequestOnlyOnceSaved() async throws {
        let store = CountingStore()
        defer { store.removeFiles() }
        let follows = MemoryFollowStore()
        try follows.save(request(Fixtures.origin))
        for n in 1...4 { store.failSave(n) }
        let model = model(.sample(), follows, store)
        try await model.add("sample.example")
        await model.saveFinished()
        #expect(follows.requests().count == 1)

        let written = CountingStore()
        defer { written.removeFiles() }
        let second = self.model(.sample(), follows, written)
        try await second.add("sample.example")
        await second.saveFinished()
        #expect(follows.requests().isEmpty)
    }

    /// A pass still waiting on an old request leaves a later tap for the same blyg alone.
    @Test func anOlderAttemptDoesntCancelANewTap() async throws {
        let store = CountingStore()
        defer { store.removeFiles() }
        let follows = MemoryFollowStore()
        try follows.save(request(Fixtures.origin))
        let fetcher = FakeFetcher.sample()
        let gate = fetcher.delayNext("https://sample.example/blyg.json")
        let model = model(fetcher, follows, store)
        let older = Task { await model.followRequested() }
        await until { gate.wasReached }
        try await model.add("sample.example")
        model.remove(Fixtures.origin)
        try follows.save(request(Fixtures.origin, asked: 60))
        gate.release()
        await older.value
        #expect(model.blyg(Fixtures.origin) == nil)
        #expect(follows.requests().map(\.tries) == [0])
        await model.followRequested()
        #expect(model.blyg(Fixtures.origin) != nil)
        #expect(follows.requests().isEmpty)
    }

    enum Order: CaseIterable { case requestFirst, studioFirst, together }

    /// The sample blyg, connected and keeping in step with a Studio that lists nothing yet; then, after a relaunch,
    /// with `listed`, and a request for `address` that has failed once.
    private func studioAndRequest(_ address: URL, listed: [String], waiting: [PendingFollow], fetcher: FakeFetcher,
                                  follows: MemoryFollowStore, store: CountingStore) async throws -> (LibraryModel, FakeTransport) {
        let transport = FakeTransport(RefreshTests.studio("sample", follows: []))
        let tokens = MemoryTokenStore()
        let first = LibraryModel(store: store, fetcher: fetcher, tokens: tokens, follows: follows, transport: transport)
        try await first.add("sample.example")
        try await first.connect(Fixtures.origin, token: "secret")
        _ = try await first.importSubscriptions(from: Fixtures.origin)
        await first.saveFinished()
        var library = store.load().0
        library.blygs[0].pendingFollows = waiting.isEmpty ? nil : waiting
        try store.save(library)
        transport.set("GET https://sample.example/api/subscriptions", (200, RefreshTests.subscriptions(listed)))
        var retry = request(address)
        retry.tries = 1
        try follows.save(retry)
        return (LibraryModel(store: store, fetcher: fetcher, tokens: tokens, follows: follows, transport: transport), transport)
    }

    /// The share sheet's retry and the Studio's refresh, as the app runs them.
    private func run(_ order: Order, _ model: LibraryModel, gate address: String, _ fetcher: FakeFetcher) async {
        switch order {
        case .requestFirst:
            await model.followRequested()
            await model.followStudiosNewSubscriptions(Fixtures.origin, retryingPending: true)
        case .studioFirst:
            await model.followStudiosNewSubscriptions(Fixtures.origin, retryingPending: true)
            await model.followRequested()
        case .together:
            let gate = fetcher.delayNext(address)
            let request = Task { await model.followRequested() }
            await until { gate.wasReached }
            let studio = Task { await model.followStudiosNewSubscriptions(Fixtures.origin, retryingPending: true) }
            await until { model.joinedLookups == 1 }
            gate.release()
            await request.value
            await studio.value
        }
        await model.saveFinished()
    }

    /// Rule 2: the app's own retry and a Studio's list share one lookup of an address in a launch.
    @Test(arguments: Order.allCases)
    func aRetryAndAStudiosListAskADeadAddressOnce(order: Order) async throws {
        let store = CountingStore()
        defer { store.removeFiles() }
        let follows = MemoryFollowStore()
        let dead = RefreshTests.origin("dead")
        let manifest = "https://dead.example/blyg.json"
        let fetcher = FakeFetcher.sample()
        fetcher.fail("dead.example", with: .timedOut)
        let (model, _) = try await studioAndRequest(dead, listed: ["dead"], waiting: [PendingFollow(origin: dead, attempts: 1)],
                                                    fetcher: fetcher, follows: follows, store: store)
        let before = fetcher.requested.filter { $0 == manifest }.count
        await run(order, model, gate: manifest, fetcher)
        #expect(fetcher.requested.filter { $0 == manifest }.count - before == 1)
        #expect(follows.requests().map(\.tries) == [2])
        #expect(model.blyg(Fixtures.origin)?.pendingFollows == [PendingFollow(origin: dead, attempts: 2)])
    }

    /// An address that now redirects: the Studio follows where it leads, as it always has, and the request, which
    /// named the old blyg, doesn't. One lookup serves both.
    @Test(arguments: Order.allCases)
    func aRedirectedAddressIsAskedOnceAndTheStudioStillFollowsIt(order: Order) async throws {
        let store = CountingStore()
        defer { store.removeFiles() }
        let follows = MemoryFollowStore()
        let moved = RefreshTests.origin("moved"), third = RefreshTests.origin("third")
        let manifest = "https://moved.example/blyg.json"
        let fetcher = FakeFetcher.sample()
        fetcher.answer(as: "third")
        fetcher.set(manifest, .init(body: #"{"blyg":"0.4","title":"third"}"#, finalURL: "https://third.example/blyg.json"))
        let (model, _) = try await studioAndRequest(moved, listed: ["moved"], waiting: [], fetcher: fetcher, follows: follows, store: store)
        await run(order, model, gate: manifest, fetcher)
        #expect(fetcher.requested.filter { $0 == manifest }.count == 1)
        #expect(model.blyg(third) != nil)
        #expect(model.blyg(moved) == nil)
        #expect(follows.requests().map(\.tries) == [2])
        #expect(followRuleBreaks(in: model.library).isEmpty)
    }

    /// An old redirect isn't kept past a newer lookup of the same address: the Studio follows what's there now.
    @Test func aNewTapsAnswerReplacesAnEarlierRedirect() async throws {
        let store = CountingStore()
        defer { store.removeFiles() }
        let follows = MemoryFollowStore()
        let moved = RefreshTests.origin("moved"), third = RefreshTests.origin("third")
        let manifest = "https://moved.example/blyg.json"
        let fetcher = FakeFetcher.sample()
        fetcher.answer(as: "third")
        fetcher.set(manifest, .init(body: #"{"blyg":"0.4","title":"third"}"#, finalURL: "https://third.example/blyg.json"))
        let (model, transport) = try await studioAndRequest(moved, listed: [], waiting: [], fetcher: fetcher, follows: follows, store: store)
        await model.followRequested()
        fetcher.answer(as: "moved")
        try follows.save(request(moved, asked: 60))
        await model.followRequested()
        model.remove(moved)
        transport.set("GET https://sample.example/api/subscriptions", (200, RefreshTests.subscriptions(["moved"])))
        await model.followStudiosNewSubscriptions(Fixtures.origin)
        #expect(model.blyg(moved) != nil)
        #expect(model.blyg(third) == nil)
    }

    /// A plain feed saved at the blyg's address is left alone, and the request is given up like any other that fails.
    @Test func aSavedFeedAtTheAddressCountsAsAFailedTry() async throws {
        let store = CountingStore()
        defer { store.removeFiles() }
        let follows = MemoryFollowStore()
        var feed = try SavedBlyg.sample()
        feed.feed = FeedSource(site: nil, etag: nil, lastModified: nil)
        var library = Library()
        library.blygs = [feed]
        try store.save(library)
        try follows.save(request(Fixtures.origin))
        let model = model(.sample(), follows, store)
        await model.followRequested()
        await model.saveFinished()
        #expect(follows.requests().map(\.tries) == [1])
        #expect(model.library.blygs.map(\.isFeed) == [true])
    }

    @Test func aBlygFollowedAlreadyClearsItsRequestAndIsNotFollowedTwice() async throws {
        let store = CountingStore()
        defer { store.removeFiles() }
        let follows = MemoryFollowStore()
        let model = model(.sample(), follows, store)
        try await model.add("sample.example")
        try follows.save(request(Fixtures.origin))
        try follows.save(request(elsewhere, asked: 1))
        await model.followRequested()
        await model.saveFinished()
        #expect(model.library.blygs.map(\.origin) == [Fixtures.origin, elsewhere])
        #expect(follows.requests().isEmpty)
        #expect(followRuleBreaks(in: model.library).isEmpty)
    }
}

struct FetchCancelTests {
    /// The sheet can close mid-check: a cancelled fetch ends, rather than waiting for an answer no one hears.
    @Test(.timeLimit(.minutes(1))) func aCancelledFetchEnds() async {
        let config = URLSessionFetcher.defaultConfiguration()
        config.protocolClasses = [SilentServer.self]
        let fetcher = URLSessionFetcher(configuration: config)
        let fetch = Task { try await fetcher.get(URL(string: "https://silent.example/")!) }
        fetch.cancel()
        let error = await #expect(throws: URLError.self) { try await fetch.value }
        #expect(error?.code == .cancelled) // not the time-out an abandoned request would end in
    }
}

/// Never answers.
private final class SilentServer: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {}
    override func stopLoading() {}
}
