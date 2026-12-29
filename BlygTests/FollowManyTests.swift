import Foundation
import Testing
@testable import Blyg

/// Following a list several entries at once (`LibraryModel.followTogether`) leaves what following it one at a time left.
@MainActor struct FollowManyTests {
    static func entry(_ feed: String) -> Blogroll.Entry { Blogroll.Entry(title: feed, feed: URL(string: feed)!) }

    /// Follows `entries` as the app did before it overlapped them: each by hand, the next once the one before is done.
    static func oneAtATime(_ entries: [Blogroll.Entry], of origin: URL, in model: LibraryModel) async -> LibraryModel.BlogrollResult {
        var result = LibraryModel.BlogrollResult()
        for entry in entries {
            let before = Set(model.library.blygs.map(\.origin))
            do {
                let followed = try await model.add(entry.feed.absoluteString)
                if followed == origin { continue }
                if before.contains(followed) { result.alreadyFollowing += 1 }
                else if model.blyg(followed)?.isFeed == true { result.addedFeeds += 1 }
                else { result.added += 1 }
            } catch {
                result.notFollowed.append(.init(entry))
            }
        }
        return result
    }

    /// What a person sees of a library: its blygs in order, with their posts. (Not when each was followed or first seen.)
    static func seen(_ model: LibraryModel) -> [String] {
        model.library.blygs.map { blyg in
            let posts = blyg.items.values.map { "\($0.id) v\($0.version) \($0.document?.contentHTML ?? "-")" }.sorted()
            return "\(blyg.origin) \(blyg.title) feed:\(blyg.isFeed) error:\(blyg.lastError ?? "-") \(posts)"
        }
    }

    /// Every kind of entry, whatever order the answers come in: blygs of their own host and several on one, plain feeds,
    /// one blyg under three addresses, the blogroll's own blyg, one followed already, a dead host and one with nothing there.
    @Test(arguments: 0..<12) func theOrderOfTheAnswersChangesNothing(seed: UInt64) async throws {
        var entries = ["https://alias-a.example/feed.xml"]
        entries += (0..<14).map { "https://b\($0).example/feed.xml" }
        entries.insert("https://dead.example/feed.xml", at: 2)
        entries.insert("https://empty.example/feed.xml", at: 4)
        entries.insert("https://plain.example/feed.xml", at: 6)
        entries += ["https://own.example/feed.xml", "https://alias-b.example/feed.xml", "https://again.example/feed.xml", "https://plain2.example/feed.xml"]
        entries += (0..<4).map { "https://shared.example/u\($0)/feed.xml" }
        let list = entries.map(Self.entry)

        func model(_ seed: UInt64?) async throws -> (LibraryModel, ListedBlygs) {
            let fetcher = ListedBlygs(seed: seed)
            fetcher.lead("https://alias-a.example/feed.xml", to: "https://b7.example/")
            fetcher.lead("https://alias-b.example/feed.xml", to: "https://b7.example/")
            fetcher.lead("https://own.example/feed.xml", to: "https://home.example/")
            fetcher.lead("https://again.example/feed.xml", to: "https://known.example/")
            let model = LibraryModel(inMemoryWith: fetcher)
            try await model.add("https://home.example/")
            try await model.add("https://known.example/")
            return (model, fetcher)
        }
        let (old, _) = try await model(nil), (new, fetcher) = try await model(seed)
        let home = URL(string: "https://home.example/")!
        let before = await Self.oneAtATime(list, of: home, in: old)
        var steps: [Int] = []
        let after = await new.followBlogroll(.init(toFollow: list), of: home) { done, _ in steps.append(done) }

        #expect(before.added == 18 && before.addedFeeds == 2 && before.alreadyFollowing == 3)
        #expect(before.notFollowed.map(\.name) == ["https://dead.example/feed.xml", "https://empty.example/feed.xml"])
        #expect(after == before)
        #expect(Self.seen(new) == Self.seen(old))
        #expect(new.timeline.map(\.id) == old.timeline.map(\.id))
        #expect(steps == Array(0...list.count))
        #expect(followRuleBreaks(in: new.library).isEmpty)
        #expect(fetcher.mostHostsAtOnce > 1 && fetcher.mostHostsAtOnce <= LibraryModel.followsAtOnce)
        #expect(fetcher.mostAtOnce(on: "shared.example") == 1) // each blyg here has one post, so one request at a time
    }

    /// Hosts that don't answer hold up nobody else, whose follows are saved meanwhile, and are counted only when they're done with.
    @Test func aHostThatDoesntAnswerHoldsUpNoOther() async throws {
        let store = CountingStore()
        defer { store.removeFiles() }
        let fetcher = ListedBlygs(seed: nil)
        let slow = fetcher.hang("b0.example")
        let model = LibraryModel(store: store, fetcher: fetcher, buildTimeline: { $0.timeline(now: feedNow, reusing: $1) })
        let list = (0..<20).map { Self.entry("https://b\($0).example/feed.xml") }
        var steps: [Int] = []
        let run = Task { await model.followBlogroll(.init(toFollow: list), of: Fixtures.origin) { done, _ in steps.append(done) } }
        await until { steps.last == 19 }
        #expect(model.library.blygs.map(\.origin.absoluteString) == (1..<20).map { "https://b\($0).example/" })
        await model.saveFinished()
        #expect(store.store.load().0.blygs.map(\.origin) == model.library.blygs.map(\.origin))
        slow.release()
        #expect(await run.value.added == 20)
        #expect(steps == Array(0...20))
        await model.saveFinished()
        #expect(store.store.load().0.blygs.map(\.origin.absoluteString) == (0..<20).map { "https://b\($0).example/" })
    }

    /// No more than `followsAtOnce` begin, and one of those that share a host, though none has answered yet.
    @Test func onlyAFewAreAskedAtOnce() async throws {
        let fetcher = ListedBlygs(seed: nil)
        let addresses = (0..<5).map { "https://shared.example/u\($0)/feed.xml" } + (0..<20).map { "https://b\($0).example/feed.xml" }
        let gates = ["shared.example"] + (0..<20).map { "b\($0).example" }
        let held = gates.map { fetcher.hang($0) }
        let model = LibraryModel(inMemoryWith: fetcher)
        let run = Task { await model.followBlogroll(.init(toFollow: addresses.map(Self.entry)), of: Fixtures.origin) }
        await until { fetcher.asked.count >= LibraryModel.followsAtOnce }
        try await Task.sleep(for: .milliseconds(50)) // time for one too many to show itself
        #expect(fetcher.asked.count == LibraryModel.followsAtOnce)
        #expect(fetcher.asked.count { $0.contains("shared.example") } == 1)
        held.forEach { $0.release() }
        #expect(await run.value.added == 25)
    }

    /// A blyg that has landed is unfollowed while another entry that leads to it is still being looked up.
    @Test func aBlygUnfollowedAfterItLandedIsntFollowedAgainByAnotherEntry() async throws {
        let fetcher = ListedBlygs(seed: nil)
        fetcher.lead("https://alias.example/feed.xml", to: "https://b1.example/")
        let alias = fetcher.hang("alias.example")
        let model = LibraryModel(inMemoryWith: fetcher)
        let list = ["https://b0.example/feed.xml", "https://alias.example/feed.xml", "https://b1.example/feed.xml"].map(Self.entry)
        var done = 0
        let run = Task { await model.followBlogroll(.init(toFollow: list), of: Fixtures.origin) { count, _ in done = count } }
        await until { done == 2 }
        let b1 = URL(string: "https://b1.example/")!
        #expect(model.blyg(b1) != nil)
        model.remove(b1)
        alias.release()
        let result = await run.value
        #expect(model.library.blygs.map(\.origin.absoluteString) == ["https://b0.example/"])
        #expect(result == .init(added: 2)) // it was followed, and unfollowed later
    }

    /// Two entries that lead to one blyg are looked up at the same time, and the later one's answer comes first: it's followed
    /// once, counted once, and stands where the earlier one has it.
    @Test func aBlygListedTwiceIsFollowedOnceWhereItComesFirst() async throws {
        let fetcher = ListedBlygs(seed: nil)
        fetcher.lead("https://alias.example/feed.xml", to: "https://b1.example/")
        let alias = fetcher.hang("alias.example")
        let model = LibraryModel(inMemoryWith: fetcher)
        let list = ["https://alias.example/feed.xml", "https://b0.example/feed.xml", "https://b1.example/feed.xml"].map(Self.entry)
        var done = 0
        let run = Task { await model.followBlogroll(.init(toFollow: list), of: Fixtures.origin) { count, _ in done = count } }
        await until { done == 2 }
        #expect(model.library.blygs.map(\.origin.absoluteString) == ["https://b0.example/", "https://b1.example/"])
        alias.release()
        #expect(await run.value == .init(added: 2, alreadyFollowing: 1))
        #expect(model.library.blygs.map(\.origin.absoluteString) == ["https://b1.example/", "https://b0.example/"])
    }

    /// A host that says it's asked too often is asked no more until the others are done, and then nothing is lost.
    @Test func aHostThatAsksToSlowDownIsTriedAgainAfterTheOthers() async throws {
        let fetcher = ListedBlygs(seed: nil)
        // Its first blyg takes three requests to find and three to read. Then the four that a failed lookup makes.
        fetcher.limit("shared.example", after: 6, for: 4)
        let model = LibraryModel(inMemoryWith: fetcher)
        model.slowDownPause = .zero
        let list = ((0..<4).map { "https://shared.example/u\($0)/feed.xml" } + (0..<10).map { "https://b\($0).example/feed.xml" }).map(Self.entry)
        let result = await model.followBlogroll(.init(toFollow: list), of: Fixtures.origin)
        #expect(result == .init(added: 14))
        #expect(model.library.blygs.map(\.origin.absoluteString) == (0..<4).map { "https://shared.example/u\($0)/" } + (0..<10).map { "https://b\($0).example/" })
        let asked = fetcher.asked
        let back = try #require(asked.indices.filter { asked[$0].contains("shared.example") }.dropFirst(10).first)
        #expect(asked[back...].allSatisfy { $0.contains("shared.example") })
    }

    /// One that keeps saying so gets one try for each entry, and one more for the entry that found out. A host that never
    /// answers isn't tried again.
    @Test func noHostIsAskedForEver() async throws {
        let fetcher = ListedBlygs(seed: nil)
        fetcher.limit("shared.example", after: 0, for: .max)
        let model = LibraryModel(inMemoryWith: fetcher)
        model.slowDownPause = .zero
        let list = ((0..<4).map { "https://shared.example/u\($0)/feed.xml" } + ["https://dead.example/feed.xml"]).map(Self.entry)
        let result = await model.followBlogroll(.init(toFollow: list), of: Fixtures.origin)
        #expect(result == .init(notFollowed: list.map { .init($0) }))
        #expect(fetcher.asked.count { $0.contains("shared.example") } == 5 * 4)
        #expect(fetcher.asked.count { $0.contains("dead.example") } == 4)
    }
}

/// Made-up blygs, one at every address asked for, each with one post. Hosts named `plain…` are plain feeds, `empty…` have
/// nothing and `dead…` don't answer. Records what was asked, how many hosts and requests were on their way at once, and with
/// a `seed` answers in an order of its own.
final class ListedBlygs: Fetching, @unchecked Sendable {
    private let lock = NSLock()
    private var random: UInt64?
    private var leads: [String: String] = [:]
    private var gates: [String: Gate] = [:]
    private var limits: [String: (after: Int, count: Int)] = [:]
    private var requests: [String] = []
    private var underWay: [String: Int] = [:]
    private var most: [String: Int] = [:]
    private var mostHosts = 0

    init(seed: UInt64?) { random = seed }

    var asked: [String] { lock.withLock { requests } }
    var mostHostsAtOnce: Int { lock.withLock { mostHosts } }
    func mostAtOnce(on host: String) -> Int { lock.withLock { most[host] ?? 0 } }

    /// The feed at `address` names the blyg at `origin` as its own.
    func lead(_ address: String, to origin: String) { lock.withLock { leads[address] = origin } }

    /// Requests to `host` wait until the returned gate is released.
    func hang(_ host: String) -> Gate {
        let gate = Gate()
        lock.withLock { gates[host] = gate }
        return gate
    }

    /// `host` answers its first `after` requests, then says 429 to the next `count`.
    func limit(_ host: String, after: Int, for count: Int) { lock.withLock { limits[host] = (after, count) } }

    func get(_ url: URL) async throws -> FetchResult {
        let host = url.host() ?? "", address = url.absoluteString
        let (gate, wait, isLimited) = lock.withLock { () -> (Gate?, UInt64, Bool) in
            let before = requests.count { $0.contains("//\(host)/") }
            requests.append(address)
            underWay[host, default: 0] += 1
            most[host] = max(most[host] ?? 0, underWay[host] ?? 0)
            mostHosts = max(mostHosts, underWay.count)
            let limited = limits[host].map { before >= $0.after && before - $0.after < $0.count } ?? false
            guard let last = random else { return (gates[host], 0, limited) }
            random = last &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return (gates[host], (random ?? 0) >> 32 % 8, limited)
        }
        defer {
            lock.withLock {
                underWay[host, default: 1] -= 1
                if underWay[host] == 0 { underWay[host] = nil }
            }
        }
        await gate?.wait()
        if wait > 0 { try? await Task.sleep(for: .milliseconds(wait)) }
        if host.hasPrefix("dead") { throw URLError(.cannotFindHost) }
        if isLimited { return FetchResult(data: Data(), finalURL: url, status: 429) }
        guard !host.hasPrefix("empty"), let body = body(of: url) else { return FetchResult(data: Data(), finalURL: url, status: 404) }
        return FetchResult(data: Data(body.utf8), finalURL: url, status: 200)
    }

    private func body(of url: URL) -> String? {
        let address = url.absoluteString, file = url.lastPathComponent
        // The post's id comes from its blyg's address, and so does its hour, so that the feed has an order.
        let mark = url.host()!.unicodeScalars.reduce(url.pathComponents.dropFirst().first?.last?.wholeNumberValue ?? 0) { $0 &+ Int($1.value) }
        let id = String(format: "%026d", mark), date = String(format: "2026-11-17T%02d:%02d:00Z", mark % 24, mark % 60)
        if file == "feed.xml" {
            guard !url.host()!.hasPrefix("plain") else { return Fixtures.plainFeed }
            let origin = lock.withLock { leads[address] } ?? address.replacingOccurrences(of: "feed.xml", with: "")
            return #"<rss version="2.0" xmlns:blyg="https://blygger.org/ns/0.1"><channel><title>x</title><blyg:manifest>\#(origin)blyg.json</blyg:manifest></channel></rss>"#
        }
        // Where a lookup guesses that a blyg may be: under the feed itself, and at the usual folder.
        guard !url.pathComponents.contains(where: { ["feed.xml", "blyg"].contains($0) }) else { return nil }
        guard !url.host()!.hasPrefix("plain"), !lock.withLock({ leads.keys.contains { $0.contains("//\(url.host()!)/") } }) else { return nil }
        let entry = #""id":"\#(id)","kind":"fragment","created":"\#(date)","updated":"\#(date)","version":1"#
        switch file {
        case "blyg.json": return #"{"blyg":"0.4","title":"Blyg at \#(url.host()!)","items":"items/index.json"}"#
        case "index.json": return #"{"items":[{\#(entry)}]}"#
        case "\(id).json": return #"{"blyg":"0.4",\#(entry),"content_md":"Hello.","content_html":"<p>Hello from \#(url.host()!).</p>","media":[],"changelog":[]}"#
        default: return nil
        }
    }
}
