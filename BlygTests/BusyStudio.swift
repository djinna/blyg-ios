import Foundation
@testable import Blyg

/// A made-up Studio that can be looking for new posts, on a clock of its own: a request takes `roundTrip` of it, so half a
/// minute of looking takes no time to test and goes the same way each time. As in Studio 0.86.0's code (`cursor-page.ts`,
/// `schedule.ts`): four blygs are looked in at once, each one finished expires every cursor with or without a new post, and
/// a page whose Studio changed while it was being read is a 409 too (a first page after one more try).
nonisolated final class BusyStudio: HTTPTransport, @unchecked Sendable {
    struct Post { var id: String, sub: Int, minute: Int, words: String, withdrawn = false }

    static let origin = URL(string: "https://studio.example/")!
    private let lock = NSLock()
    private var random: SplitMix
    private let roundTrip: Duration, handling: Duration
    private var clock: Duration = .zero
    private var generation = 1
    private var posts: [Post] = []
    private var followed: [Int]
    private var looks: [Duration] = []
    private var made = 0
    private var log: [(at: Duration, call: String, status: Int)] = []
    /// Requests from the one numbered `from` on fail with this status. -1 is a dropped connection.
    private var failing: (from: Int, status: Int)?
    /// Whether what Studio finds and what other devices do change the feed, or only expire its cursors.
    var changesPosts = false
    /// Without one, a first page always comes whole.
    var sendsETags = true
    /// A blyg that doesn't answer: Studio gives up on it after ten seconds.
    var hasASilentBlyg = false

    init(follows: Int, posts count: Int, roundTrip: Duration = .milliseconds(100), handling: Duration = .zero, seed: UInt64 = 1) {
        random = SplitMix(state: seed); self.roundTrip = roundTrip; self.handling = handling
        followed = Array(0..<follows)
        for n in 0..<count { posts.append(Post(id: "p\(n)", sub: n % follows, minute: -10 * n, words: "Post \(n)")) }
        made = count
    }

    var time: Duration { lock.withLock { clock } }
    var isLooking: Bool { lock.withLock { looks.contains { $0 > clock } } }
    var follows: [Int] { lock.withLock { followed } }
    var calls: [(at: Duration, call: String, status: Int)] { lock.withLock { log } }
    /// The feed as Studio has it: what the app must end up showing.
    var feed: [String] { lock.withLock { inOrder.filter { !$0.withdrawn }.map { "\($0.id) \($0.words)" } } }
    var feedIDs: [String] { lock.withLock { inOrder.filter { !$0.withdrawn }.map(\.id) } }
    private var inOrder: [Post] { posts.sorted { ($0.minute, $0.id) > ($1.minute, $1.id) } }

    /// Lets time go by.
    func pass(_ time: Duration) { lock.withLock { clock += time; catchUp() } }
    func fail(_ status: Int?, after count: Int = 0) { lock.withLock { failing = status.map { (log.count + count, $0) } } }
    func unfollow(_ sub: Int) { lock.withLock { drop(sub) } }

    /// "Look for new posts now."
    func look() {
        lock.withLock {
            var lanes = Array(repeating: clock, count: 4)
            for n in followed.indices {
                let next = lanes.indices.min { lanes[$0] < lanes[$1] }!
                lanes[next] += hasASilentBlyg && n == 0 ? .seconds(10) : .milliseconds(Int.random(in: 250...750, using: &random))
                looks.append(lanes[next])
            }
            looks.sort()
        }
    }

    private func catchUp() {
        while let next = looks.first, next <= clock {
            looks.removeFirst()
            generation += 1
            if changesPosts { change() }
        }
    }

    private func change() {
        guard let sub = followed.randomElement(using: &random) else { return }
        func add(_ sub: Int, at minute: Int) { posts.append(Post(id: "p\(made)", sub: sub, minute: minute, words: "Post \(made)")); made += 1 }
        switch Int.random(in: 0..<10, using: &random) {
        case 0, 1: add(sub, at: made)
        case 2: add(sub, at: -Int.random(in: 0..<2000, using: &random)) // found late: its place is among the older ones
        case 3, 4: posts.indices.randomElement(using: &random).map { posts[$0].words += ", edited" }
        case 5: posts.indices.randomElement(using: &random).map { posts[$0].withdrawn = true }
        case 6: posts.indices.randomElement(using: &random).map { _ = posts.remove(at: $0) }
        case 7: if followed.count > 1 { drop(sub) } // on another device
        case 8:
            let new = 1000 + made
            followed.append(new)
            for _ in 0..<3 { add(new, at: -Int.random(in: 0..<2000, using: &random)) }
        default: break
        }
    }

    private func drop(_ sub: Int) {
        followed.removeAll { $0 == sub }
        posts.removeAll { $0.sub == sub }
        generation += 1
    }

    // MARK: Its answers

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        await Task.yield()
        let (status, body) = lock.withLock { answer(request) }
        if status == -1 { throw URLError(.networkConnectionLost) }
        return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["ETag": "g\(generation)"])!)
    }

    private func answer(_ request: URLRequest) -> (Int, String) {
        let call = request.url!.lastPathComponent
        let query = Dictionary(uniqueKeysWithValues: (URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        let started = clock
        // The lists are asked for beside the pages, so only the pages take time.
        let takesTime = call == "reading"
        if takesTime { clock += roundTrip / 2; catchUp() }
        var answer: (Int, String)
        if let failing, log.count >= failing.from {
            answer = (failing.status, #"{"code":"internal","message":"Studio broke"}"#)
        } else if log.count(where: { $0.at > started - .seconds(60) }) >= 600 {
            answer = (429, #"{"code":"rate-limit","message":"API work budget exceeded"}"#)
        } else {
            switch call {
            case "reading": answer = reading(cursor: query["cursor"], etag: request.value(forHTTPHeaderField: "If-None-Match"))
            case "subscriptions": answer = subscriptions(cursor: query["cursor"])
            default: answer = (200, #"{"items":[],"page":{"nextCursor":null}}"#)
            }
        }
        log.append((started, call, answer.0))
        if takesTime { clock += roundTrip / 2 }
        return answer
    }

    private static let expired = (409, #"{"code":"cursor-expired","message":"Collection changed; restart from its first page"}"#)

    private func start(of cursor: String?) -> Int? {
        guard let cursor else { return 0 }
        let parts = cursor.split(separator: "-").compactMap { Int($0) }
        return parts[0] == generation ? parts[1] : nil
    }

    private func reading(cursor: String?, etag: String?) -> (Int, String) {
        for _ in 0..<(cursor == nil ? 2 : 1) {
            guard let from = start(of: cursor) else { return Self.expired }
            let before = generation, all = inOrder
            if handling > .zero { clock += handling; catchUp() }
            guard before == generation else { continue }
            if sendsETags, cursor == nil, etag == "g\(generation)" { return (304, "") }
            let page = all[min(from, all.count)..<min(from + 50, all.count)].map(Self.json)
            let next = from + 50 < all.count ? "\"\(generation)-\(from + 50)\"" : "null"
            return (200, #"{"items":[\#(page.joined(separator: ","))],"page":{"limit":50,"nextCursor":\#(next)}}"#)
        }
        return Self.expired
    }

    private func subscriptions(cursor: String?) -> (Int, String) {
        guard let from = start(of: cursor) else { return Self.expired }
        let page = followed[min(from, followed.count)..<min(from + 100, followed.count)].map { sub in
            #"{"id":"s\#(sub)","kind":"blyg","origin":"https://b\#(sub).example/","title":"Blyg \#(sub)"}"#
        }
        let next = from + 100 < followed.count ? "\"\(generation)-\(from + 100)\"" : "null"
        return (200, #"{"items":[\#(page.joined(separator: ","))],"page":{"limit":100,"nextCursor":\#(next)}}"#)
    }

    private static func json(_ post: Post) -> String {
        let at = Date(timeIntervalSince1970: 1_797_000_000 + Double(post.minute) * 60).formatted(.iso8601)
        return #"{"key":"imported:s\#(post.sub):\#(post.id)","source":"imported","kind":"fragment","withdrawn":\#(post.withdrawn),"contentHtml":"<p>\#(post.words)</p>","displayAt":"\#(at)","#
            + #""imported":{"subscriptionId":"s\#(post.sub)","subscriptionTitle":"Blyg \#(post.sub)","remoteId":"\#(post.id)","version":1}}"#
    }
}

nonisolated struct SplitMix: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// The app's own reader over a `BusyStudio`.
@MainActor struct BusyReading {
    let studio: BusyStudio, reader = StudioReader(), feed: StudioFeed

    init(_ studio: BusyStudio) async {
        self.studio = studio
        let blyg = SavedBlyg(origin: BusyStudio.origin, manifest: Manifest(blyg: "0.4", title: "My Studio"), addedAt: .distantPast)
        let connection = StudioReader.Connection(origin: BusyStudio.origin, change: 0, session: 0)
        let client = StudioClient(api: BusyStudio.origin.appending(path: "api"), token: "none", transport: studio)
        reader.studio = { blyg }
        reader.connection = { connection }
        reader.source = { StudioReader.Source(connection: connection, title: "My Studio", client: client, access: StudioAccess(canRead: true, canManage: false)) }
        reader.looksAgainAfter = []
        let began = ContinuousClock.now
        reader.now = { began + studio.time }
        reader.wait = { studio.pass($0) }
        await reader.openIfNeeded()
        feed = reader.feed!
    }

    var shown: [String] { feed.rows.map { "\($0.document.id) \($0.excerpt)" } }
    var says: String? { feed.failure ?? feed.moreFailure }

    func scroll(to count: Int) async { while feed.rows.count < count, feed.hasMore, says == nil { await feed.loadMore() } }

    func readToTheEnd() async {
        var tries = 0
        repeat { await feed.loadMore(); tries += 1 } while feed.hasMore && says == nil && tries < 100
    }

    /// Stays at the end of the list, as `StudioFeedEnd` does: asks again each time a read ends, until there are more posts
    /// or something is said. How long that took on Studio's clock, and the requests it made.
    func waitForMore() async -> (time: Duration, requests: Int, tries: Int) {
        let had = feed.rows.count, began = studio.time, asked = studio.calls.count
        var tries = 0
        while feed.rows.count <= had, feed.moreFailure == nil, feed.hasMore, tries < 1000 { await feed.loadMore(); tries += 1 }
        return (studio.time - began, studio.calls.count - asked, tries)
    }
}
