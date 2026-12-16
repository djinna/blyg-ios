import Foundation
import Testing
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
        try? store.saveFollowed([])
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

/// An endless-enough answer, sent in pieces as a server would.
private final class LargePage: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let megabytes = Int(request.url!.lastPathComponent)!
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!,
                            cacheStoragePolicy: .notAllowed)
        for _ in 0..<megabytes { client?.urlProtocol(self, didLoad: Data(count: 1024 * 1024)) }
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

struct FetchLimitTests {
    private let fetcher: URLSessionFetcher = {
        let config = URLSessionFetcher.defaultConfiguration()
        config.protocolClasses = [LargePage.self]
        return URLSessionFetcher(configuration: config)
    }()

    /// The resolver reads pages up to 8 MB, in the extension too, and no more.
    @Test func aPageIsReadUpToEightMegabytes() async throws {
        #expect(try await fetcher.get(URL(string: "https://large.example/8")!).data.count == 8 * 1024 * 1024)
        await #expect(throws: FetchError.tooLarge) { try await fetcher.get(URL(string: "https://large.example/9")!) }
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
        await #expect(throws: (any Error).self) { try await fetch.value }
    }
}

/// Never answers.
private final class SilentServer: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {}
    override func stopLoading() {}
}
