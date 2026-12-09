import Foundation
import Testing
import UIKit
@testable import Blyg

/// The posting client against the real sandbox blyg's Studio (https://blyg-sandbox.exe.xyz) with its owner token.
///
/// Each check is its own opt-in, because each writes to a shared blyg: the token alone starts nothing. Give the test process
/// BLYG_SANDBOX_TOKEN and exactly one of BLYG_LIVE_CHECK=publish (one public post, then withdrawn) or BLYG_LIVE_CHECK=draft
/// (one draft that cannot be published, then discarded); xcodebuild passes TEST_RUNNER_-prefixed variables through, so
/// nothing is a command-line or launch argument. BLYG_LIVE_JOURNAL names a file that records the run's start, the items
/// that existed before it and every item it made, written before the next request is sent.
enum LiveSandbox {
    static let host = "blyg-sandbox.exe.xyz"
    static let api = URL(string: "https://\(host)/api")!
    static let origin = URL(string: "https://\(host)/")!
    static let env = ProcessInfo.processInfo.environment
    static var token: String { env["BLYG_SANDBOX_TOKEN"] ?? "" }
    static func enabled(_ check: String) -> Bool { !token.isEmpty && env["BLYG_LIVE_CHECK"] == check }

    enum Mode { case publish, draft }

    struct Call: Equatable { var method: String; var path: String; var status: Int }
    struct Refused: Error { let why: String }

    /// The only requests a run may send. `owned` holds the ids of the items this run made.
    static func allowed(_ mode: Mode, method: String, path: String, owned: Set<String>) -> Bool {
        let parts = path.split(separator: "/").map(String.init)
        guard parts.count >= 2, parts[0] == "api" else { return false }
        switch (method, parts.dropFirst().joined(separator: "/")) {
        case ("GET", "items"), ("POST", "items"), ("POST", "media"): return true
        default: break
        }
        guard parts.count >= 3, parts[1] == "items", owned.contains(parts[2]) else { return false }
        switch (method, parts.dropFirst(3).joined(separator: "/")) {
        case ("GET", ""), ("DELETE", ""): return true
        case ("PATCH", ""), ("POST", "publish"), ("POST", "withdraw"): return mode == .publish
        default: return false
        }
    }

    /// Never follows a redirect: the 3xx comes back as the answer, and the token goes nowhere else.
    final class NoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
    }

    struct RealTransport: HTTPTransport {
        let session: URLSession
        init() {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 60
            session = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
        }
        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            let (data, response) = try await session.data(for: request)
            return (data, response as! HTTPURLResponse)
        }
    }

    final class Guard: HTTPTransport, @unchecked Sendable {
        let mode: Mode
        private let inner: any HTTPTransport
        private let journal: URL
        private let lock = NSLock()
        private var ownedIds: Set<String> = []
        private var log: [Call] = []
        private var mediaURLs: [String] = []

        init(mode: Mode, inner: any HTTPTransport = RealTransport(), journal: URL) throws {
            self.mode = mode
            self.inner = inner
            self.journal = journal
            try write("start \(Date())")
        }

        var calls: [Call] { lock.withLock { log } }
        var owned: Set<String> { lock.withLock { ownedIds } }
        var uploadedURLs: [String] { lock.withLock { mediaURLs } }

        /// Written and flushed before anything else is sent, so an interrupted run can be swept from it.
        func write(_ line: String) throws {
            let data = Data((line + "\n").utf8)
            if !FileManager.default.fileExists(atPath: journal.path) { try data.write(to: journal) ; return }
            let handle = try FileHandle(forWritingTo: journal)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: data)
            try handle.synchronize()
        }

        func adopt(_ id: String) throws { try write("item \(id)"); lock.withLock { _ = ownedIds.insert(id) } }

        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            guard let url = request.url, url.scheme == "https", url.host() == LiveSandbox.host, url.port == nil, url.user == nil,
                  LiveSandbox.allowed(mode, method: request.httpMethod ?? "GET", path: url.path, owned: owned)
            else { throw Refused(why: "\(request.httpMethod ?? "GET") \(request.url?.absoluteString ?? "")") }
            let (data, response) = try await inner.send(request)
            lock.withLock { log.append(Call(method: request.httpMethod ?? "GET", path: url.path, status: response.statusCode)) }
            let json = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
            if request.httpMethod == "POST", url.path == "/api/items", (200..<300).contains(response.statusCode), let id = json["id"] as? String {
                try adopt(id)
            }
            if request.httpMethod == "POST", url.path == "/api/media", (200..<300).contains(response.statusCode), let u = json["url"] as? String {
                lock.withLock { mediaURLs.append(u) }
            }
            return (data, response)
        }
    }

    static func client(_ transport: Guard) -> StudioClient { StudioClient(api: api, token: token, transport: transport) }

    /// One request to the sandbox API through the guard: the status and the JSON body.
    static func call(_ method: String, _ path: String, _ body: [String: Any]? = nil, via transport: Guard) async throws -> (status: Int, json: [String: Any]) {
        var request = URLRequest(url: URL(string: "https://\(host)/api/\(path)")!)
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, response) = try await transport.send(request)
        return (response.statusCode, (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:])
    }

    /// Every item id on the blyg, following the cursor; throws past ten pages rather than guess.
    static func itemIds(via transport: Guard) async throws -> Set<String> {
        var ids: Set<String> = []
        var cursor: String?
        for _ in 0..<10 {
            let page = try await call("GET", "items?limit=100" + (cursor.map { "&cursor=\($0)" } ?? ""), via: transport)
            guard page.status == 200, let items = page.json["items"] as? [[String: Any]] else { throw Refused(why: "list items: \(page.status)") }
            ids.formUnion(items.compactMap { $0["id"] as? String })
            cursor = (page.json["page"] as? [String: Any])?["nextCursor"] as? String
            if cursor == nil { return ids }
        }
        throw Refused(why: "more than ten pages of items")
    }

    /// Items the run made whose create reply was lost show up as ids that weren't there before it.
    static func adoptNewItems(before: Set<String>, via transport: Guard) async throws {
        for id in try await itemIds(via: transport).subtracting(before) { try transport.adopt(id) }
    }

    /// Removes each item the run owns, reading it first and reading it again afterwards: a draft is discarded (then gone),
    /// a public item withdrawn (then withdrawn). Returns what could not be confirmed.
    static func cleanUp(_ transport: Guard) async -> [String] {
        var left: [String] = []
        for id in transport.owned.sorted() {
            do {
                let item = try await call("GET", "items/\(id)", via: transport)
                guard item.status == 200, let revision = item.json["revision"] as? Int, let status = item.json["status"] as? String else { left.append(id); continue }
                switch status {
                case "draft":
                    guard try await call("DELETE", "items/\(id)", ["expectedRevision": revision], via: transport).status == 200,
                          try await call("GET", "items/\(id)", via: transport).status == 404 else { left.append(id); continue }
                case "public":
                    guard try await call("POST", "items/\(id)/withdraw", ["expectedRevision": revision], via: transport).status == 200,
                          try await call("GET", "items/\(id)", via: transport).json["status"] as? String == "withdrawn" else { left.append(id); continue }
                case "withdrawn": break
                default: left.append(id)
                }
            } catch { left.append(id) }
        }
        return left
    }

    static func journalURL(_ run: String) -> URL {
        env["BLYG_LIVE_JOURNAL"].map { URL(fileURLWithPath: $0) } ?? FileManager.default.temporaryDirectory.appending(path: "blyg-live-\(run).journal")
    }

    static func jpeg(_ index: Int) -> Data {
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: 64, height: 48), format: format).image { context in
            UIColor(hue: CGFloat(index) / 5 + 0.05, saturation: 0.55, brightness: 0.85, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 0, width: 64, height: 48))
        }.jpegData(compressionQuality: 0.8)!
    }

    /// The path of a media URL Studio returned, as the post's Markdown names it.
    static func target(of url: String) -> String { url.hasPrefix(origin.absoluteString) ? String(url.dropFirst(origin.absoluteString.count)) : url }

    /// True when a post body is exactly these image lines, in order, and nothing else.
    static func bodyIsExactly(_ markdown: String, images: [(alt: String, target: String)]) -> Bool {
        let blocks = markdown.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: "\n\n")
        return Set(images.map(\.target)).count == images.count && !images.contains { $0.target.isEmpty } &&
            blocks == images.map { "![\($0.alt)](\($0.target))" }
    }

    /// True when the second photo's upload was the one Studio refused for size, after the first was taken, and nothing but reads and
    /// a discard followed: no update, no publish.
    static func refusalWasPhotoTwo(_ calls: [Call]) -> Bool {
        let media = calls.filter { $0.method == "POST" && $0.path == "/api/media" }
        guard media.count == 2, (200..<300).contains(media[0].status), media[1].status == 413 else { return false }
        return !calls.contains { $0.method == "PATCH" || $0.path.hasSuffix("/publish") || $0.path.hasSuffix("/withdraw") }
    }
}

@Suite("Live sandbox: a photos-only post", .serialized, .enabled(if: LiveSandbox.enabled("publish"), "BLYG_LIVE_CHECK=publish"))
struct LiveSandboxPublishTests {
    /// Several photos are posted in the order picked, and a post may be photos alone.
    @Test func aPhotosOnlyPostPublishesWithExactlyItsTwoImagesInOrder() async throws {
        let run = String(UUID().uuidString.prefix(8))
        let transport = try LiveSandbox.Guard(mode: .publish, journal: LiveSandbox.journalURL(run))
        let before = try await LiveSandbox.itemIds(via: transport)
        try transport.write("before \(before.sorted().joined(separator: " "))")
        let alts = ["sandbox check \(run) photo 1", "sandbox check \(run) photo 2"]
        let draft = PostDraft(photos: alts.enumerated().map { MediaUpload(data: LiveSandbox.jpeg($0.offset + 1), filename: "p\($0.offset + 1).jpg", mimeType: "image/jpeg", alt: $0.element) })
        let log = StepLog()
        var problem: Error?
        var body = ""
        var status = ""
        do {
            let result = try await Poster(client: LiveSandbox.client(transport), origin: LiveSandbox.origin).post(draft) { await log.add($0) }
            let item = try await LiveSandbox.call("GET", "items/\(result.id)", via: transport).json
            body = item["contentMd"] as? String ?? ""
            status = item["status"] as? String ?? ""
        } catch { problem = error }
        try await LiveSandbox.adoptNewItems(before: before, via: transport)
        let left = await LiveSandbox.cleanUp(transport)
        #expect(left.isEmpty, "items left on the sandbox, to sweep from the journal: \(left)")
        #expect(problem == nil, "\(String(describing: problem))")
        #expect(await log.labels == ["Sending…", "Uploading photo 1 of 2", "Uploading photo 2 of 2", "Publishing…"])
        #expect(status == "public")
        let targets = transport.uploadedURLs.map(LiveSandbox.target)
        #expect(targets.count == 2)
        #expect(LiveSandbox.bodyIsExactly(body, images: Array(zip(alts, targets)).map { (alt: $0.0, target: $0.1) }), "body was: \(body)")
    }
}

@Suite("Live sandbox: a refused photo", .serialized, .enabled(if: LiveSandbox.enabled("draft"), "BLYG_LIVE_CHECK=draft"))
struct LiveSandboxDraftTests {
    /// A failure after the draft exists keeps the draft-saved message; the second photo is just over Studio's 5 MB limit.
    @Test func aSecondPhotoOverStudiosLimitLeavesAnUnpublishedDraft() async throws {
        let run = String(UUID().uuidString.prefix(8))
        let transport = try LiveSandbox.Guard(mode: .draft, journal: LiveSandbox.journalURL(run))
        let before = try await LiveSandbox.itemIds(via: transport)
        try transport.write("before \(before.sorted().joined(separator: " "))")
        let draft = PostDraft(photos: [
            MediaUpload(data: LiveSandbox.jpeg(1), filename: "p1.jpg", mimeType: "image/jpeg", alt: "sandbox check \(run) photo 1"),
            MediaUpload(data: LiveSandbox.jpeg(2) + Data(count: 5 * 1024 * 1024 + 1), filename: "p2.jpg", mimeType: "image/jpeg", alt: "sandbox check \(run) photo 2"),
        ])
        var failure: PostFailure?
        do { _ = try await Poster(client: LiveSandbox.client(transport), origin: LiveSandbox.origin).post(draft) } catch { failure = error }
        let created = transport.owned
        var status: String?
        if let id = created.first { status = try? await LiveSandbox.call("GET", "items/\(id)", via: transport).json["status"] as? String }
        let calls = transport.calls
        try await LiveSandbox.adoptNewItems(before: before, via: transport)
        let left = await LiveSandbox.cleanUp(transport)
        #expect(left.isEmpty, "items left on the sandbox, to sweep from the journal: \(left)")
        #expect(LiveSandbox.refusalWasPhotoTwo(calls), "calls: \(calls)")
        #expect(created.count == 1)
        guard case .draftSaved(let id, let error)? = failure else { Issue.record("expected draftSaved, got \(String(describing: failure))"); return }
        #expect(created == [id])
        #expect(error.status == 413)
        #expect(status == "draft")
    }
}

/// What the live checks rely on, shown to reject wrong results with nothing sent anywhere.
struct LiveSandboxOfflineTests {
    final class Spy: HTTPTransport, @unchecked Sendable {
        private let lock = NSLock()
        private(set) var sent: [URLRequest] = []
        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            lock.withLock { sent.append(request) }
            return (Data("{}".utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
    }

    private func journal() -> URL { FileManager.default.temporaryDirectory.appending(path: "blyg-live-test-\(UUID().uuidString).journal") }

    private func outcome(_ url: String, _ method: String = "GET", mode: LiveSandbox.Mode = .publish, owned: String? = nil) async throws -> Int {
        let spy = Spy()
        let guardian = try LiveSandbox.Guard(mode: mode, inner: spy, journal: journal())
        if let owned { try guardian.adopt(owned) }
        var request = URLRequest(url: URL(string: url)!)
        request.httpMethod = method
        do { _ = try await guardian.send(request) } catch is LiveSandbox.Refused { return spy.sent.count == 0 ? -1 : spy.sent.count }
        return spy.sent.count
    }

    @Test func nothingIsSentExceptToTheSandboxApiOverHttps() async throws {
        for url in ["https://example.com/api/items", "http://blyg-sandbox.exe.xyz/api/items", "https://blyg-sandbox.exe.xyz:8443/api/items",
                    "https://blyg-sandbox.exe.xyz/studio/login", "https://user@blyg-sandbox.exe.xyz/api/items"] {
            #expect(try await outcome(url) == -1, "\(url) was not refused")
        }
        #expect(try await outcome("https://blyg-sandbox.exe.xyz/api/items") == 1)
    }

    @Test func writesReachOnlyItemsTheRunMadeAndOnlyTheExactOperations() async throws {
        let base = "https://blyg-sandbox.exe.xyz/api/items/"
        #expect(try await outcome(base + "other", "DELETE") == -1)
        #expect(try await outcome(base + "mine", "DELETE", owned: "mine") == 1)
        #expect(try await outcome(base + "mine/publish", "POST", mode: .draft, owned: "mine") == -1)
        #expect(try await outcome(base + "mine", "PATCH", mode: .draft, owned: "mine") == -1)
        #expect(try await outcome(base + "mine/withdraw", "POST", mode: .draft, owned: "mine") == -1)
        #expect(try await outcome(base + "mine/publish", "POST", mode: .publish, owned: "mine") == 1)
        #expect(try await outcome(base + "mine/generate", "POST", mode: .publish, owned: "mine") == -1)
    }

    @Test func aRedirectIsNotFollowed() {
        var followed: URLRequest? = URLRequest(url: URL(string: "https://example.com/")!)
        let task = URLSession.shared.dataTask(with: URL(string: "https://blyg-sandbox.exe.xyz/api/items")!)
        let response = HTTPURLResponse(url: URL(string: "https://blyg-sandbox.exe.xyz/api/items")!, statusCode: 302, httpVersion: nil, headerFields: nil)!
        LiveSandbox.NoRedirect().urlSession(.shared, task: task, willPerformHTTPRedirection: response,
                                             newRequest: URLRequest(url: URL(string: "https://blyg-sandbox.exe.xyz/api/other")!)) { followed = $0 }
        #expect(followed == nil)
    }

    @Test func aCreatedItemIsInTheJournalBeforeTheRunGoesOn() throws {
        let file = journal()
        let guardian = try LiveSandbox.Guard(mode: .draft, inner: Spy(), journal: file)
        try guardian.adopt("item-1")
        let text = try String(contentsOf: file, encoding: .utf8)
        #expect(text.contains("start") && text.contains("item item-1"))
        #expect(guardian.owned == ["item-1"])
    }

    @Test func theBodyCheckRejectsWrongSwappedDuplicateAndExtraImages() {
        let two = [(alt: "a", target: "/media/1.jpg"), (alt: "b", target: "/media/2.jpg")]
        #expect(LiveSandbox.bodyIsExactly("![a](/media/1.jpg)\n\n![b](/media/2.jpg)", images: two))
        #expect(!LiveSandbox.bodyIsExactly("![b](/media/2.jpg)\n\n![a](/media/1.jpg)", images: two))
        #expect(!LiveSandbox.bodyIsExactly("![a](/media/1.jpg)\n\n![b](/media/1.jpg)", images: two))
        #expect(!LiveSandbox.bodyIsExactly("![a](/media/1.jpg)\n\n![b](/media/2.jpg)\n\nand words", images: two))
        #expect(!LiveSandbox.bodyIsExactly("![a](/media/1.jpg)", images: two))
        #expect(!LiveSandbox.bodyIsExactly("![a]()\n\n![b]()", images: [(alt: "a", target: ""), (alt: "b", target: "")]))
    }

    @Test func theRefusalCheckRejectsAnEarlierOrUnrelatedFailure() {
        let ok = [LiveSandbox.Call(method: "POST", path: "/api/items", status: 200), .init(method: "POST", path: "/api/media", status: 200),
                  .init(method: "POST", path: "/api/media", status: 413)]
        #expect(LiveSandbox.refusalWasPhotoTwo(ok))
        #expect(!LiveSandbox.refusalWasPhotoTwo([ok[0], .init(method: "POST", path: "/api/media", status: 413)]))
        #expect(!LiveSandbox.refusalWasPhotoTwo([ok[0], ok[1], .init(method: "POST", path: "/api/media", status: 200)]))
        #expect(!LiveSandbox.refusalWasPhotoTwo(ok + [.init(method: "PATCH", path: "/api/items/x", status: 200)]))
        #expect(!LiveSandbox.refusalWasPhotoTwo([ok[0], .init(method: "POST", path: "/api/media", status: 413), ok[2]]))
    }
}
