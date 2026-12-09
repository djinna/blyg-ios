import Foundation
import Testing
import UIKit
@testable import Blyg

/// The posting client against the real sandbox blyg's Studio (https://blyg-sandbox.exe.xyz) with its owner token.
///
/// Each check is its own opt-in, because each writes to a shared blyg: the token alone starts nothing. Give the test process
/// BLYG_SANDBOX_TOKEN and exactly one of BLYG_LIVE_CHECK=publish (one public post, then withdrawn) or BLYG_LIVE_CHECK=draft
/// (one draft that cannot be published, then discarded); xcodebuild passes TEST_RUNNER_-prefixed variables through, so
/// nothing is a command-line or launch argument. A run writes a fresh journal (BLYG_LIVE_JOURNAL, an absolute path the launcher supplies; it must not exist yet) with its mode and each item it made, before the next request is sent. Only items whose
/// create reply the run read are ever changed or removed: a create whose reply was lost is reported as unresolved and left alone,
/// because a difference in the shared item list is not evidence that an item is this run's.
enum LiveSandbox {
    static let host = "blyg-sandbox.exe.xyz"
    static let api = URL(string: "https://\(host)/api")!
    static let origin = URL(string: "https://\(host)/")!
    static let env = ProcessInfo.processInfo.environment
    static var token: String { env["BLYG_SANDBOX_TOKEN"] ?? "" }
    static func enabled(_ check: String) -> Bool { !token.isEmpty && env["BLYG_LIVE_CHECK"] == check }

    enum Mode: String { case publish, draft }

    struct Call: Equatable { var method: String; var path: String; var status: Int; var item: String? = nil; var code: String? = nil }
    struct Refused: Error { let why: String }

    /// The only requests a run may send. `owned` holds the ids of the items this run made.
    static func allowed(_ mode: Mode, method: String, parts: [String], owned: Set<String>) -> Bool {
        guard parts.count >= 2, parts[0] == "api" else { return false }
        switch (method, parts.dropFirst().joined(separator: "/")) {
        case ("POST", "items"), ("POST", "media"): return true
        default: break
        }
        guard parts.count >= 3, parts[1] == "items", owned.contains(parts[2]) else { return false }
        switch (method, parts.dropFirst(3).joined(separator: "/")) {
        case ("GET", ""), ("DELETE", ""): return true
        case ("PATCH", ""), ("POST", "publish"), ("POST", "withdraw"): return mode == .publish
        default: return false
        }
    }

    /// The path segments of a request URL, or nil unless the path is already canonical: no query, fragment, empty or dot segment,
    /// trailing slash or percent-encoding. Authorization, counting and ownership all read this one parse, so they cannot disagree
    /// with what is sent.
    static func parts(_ url: URL) -> [String]? {
        guard let c = URLComponents(url: url, resolvingAgainstBaseURL: false), c.query == nil, c.fragment == nil,
              c.percentEncodedPath.hasPrefix("/") else { return nil }
        let parts = c.percentEncodedPath.dropFirst().components(separatedBy: "/")
        return parts.allSatisfy { !$0.isEmpty && $0.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") } } ? parts : nil
    }

    static func plainID(_ s: String) -> Bool { !s.isEmpty && s.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") } }

    /// The item an upload targets, read from the request Studio will receive: the Content-Type's boundary, then the exact layout
    /// `Requests.uploadMedia` writes (text fields, each once, then one `file` part that runs to the closing boundary).
    /// Only the text fields before the file establish the target. The file's content is checked for any further boundary, which
    /// would be another part Studio could read, and such a body has no target. Anything else off this layout has none either.
    static func uploadTarget(_ request: URLRequest) -> String? {
        guard let type = request.value(forHTTPHeaderField: "Content-Type"), type.hasPrefix("multipart/form-data; boundary="),
              case let boundary = String(type.dropFirst("multipart/form-data; boundary=".count)), plainID(boundary),
              let body = request.httpBody, let text = String(data: body, encoding: .isoLatin1) else { return nil }
        var rest = Substring(text)
        var fields: [String: String] = [:]
        let opening = "--\(boundary)\r\nContent-Disposition: form-data; name=\""
        while rest.hasPrefix(opening) {
            rest = rest.dropFirst(opening.count)
            guard let quote = rest.firstIndex(of: "\"") else { return nil }
            let name = String(rest[..<quote])
            rest = rest[quote...].dropFirst()
            if name == "file" {
                // The file part's own headers, then content that holds one delimiter only: the closing one. Any other
                // delimiter inside it would be a further part Studio could read.
                let closing = "\r\n--\(boundary)--\r\n"
                guard rest.hasPrefix("; filename=\""), let headerEnd = rest.range(of: "\r\n\r\n"),
                      case let header = rest[rest.index(rest.startIndex, offsetBy: 12)..<headerEnd.lowerBound],
                      let typeAt = header.range(of: "\"\r\nContent-Type: "),
                      !header[..<typeAt.lowerBound].isEmpty, !header[..<typeAt.lowerBound].contains(where: { $0 == "\"" || $0.isNewline }),
                      !header[typeAt.upperBound...].isEmpty, !header[typeAt.upperBound...].contains(where: \.isNewline),
                      case let content = rest[headerEnd.upperBound...], content.hasSuffix(closing),
                      !content.dropLast(closing.count).contains("--\(boundary)"),
                      fields["itemId"] != nil else { return nil }
                return fields["itemId"]
            }
            guard plainID(name), rest.hasPrefix("\r\n\r\n") else { return nil }
            rest = rest.dropFirst(2) // "\r\n\r\n" is two Characters: Swift treats CR LF as one
            guard let end = rest.range(of: "\r\n--\(boundary)") else { return nil }
            let value = String(rest[..<end.lowerBound])
            guard fields[name] == nil, !value.contains("\r\n") else { return nil }
            fields[name] = value
            rest = rest[end.lowerBound...].dropFirst(1)
        }
        return nil
    }

    /// Never follows a redirect: the 3xx comes back as the answer, and the token goes nowhere else.
    final class NoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
    }

    struct RealTransport: HTTPTransport {
        let session: URLSession
        init(configuration: URLSessionConfiguration = .ephemeral) {
            configuration.timeoutIntervalForRequest = 60
            session = URLSession(configuration: configuration, delegate: NoRedirect(), delegateQueue: nil)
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
        private var creates = 0, uploads = 0, publishes = 0
        private var lostCreates = 0

        /// Refuses a journal that already exists, so a run never mixes with an earlier one.
        init(mode: Mode, inner: any HTTPTransport = RealTransport(), journal: URL) throws {
            self.mode = mode
            self.inner = inner
            self.journal = journal
            try Data("mode \(mode.rawValue) run \(UUID().uuidString)\n".utf8).write(to: journal, options: .withoutOverwriting)
        }

        var calls: [Call] { lock.withLock { log } }
        var owned: Set<String> { lock.withLock { ownedIds } }
        var uploadedURLs: [String] { lock.withLock { mediaURLs } }
        /// Creates whose reply wasn't read: possibly an item of this run, left untouched.
        var unresolvedCreates: Int { lock.withLock { lostCreates } }

        func write(_ line: String) throws {
            let handle = try FileHandle(forWritingTo: journal)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: Data((line + "\n").utf8))
            try handle.synchronize()
        }

        /// The item is remembered first, then journaled; if the journal can't be written the run still knows to clean it up.
        func adopt(_ id: String) throws {
            guard LiveSandbox.plainID(id) else { throw Refused(why: "item id not journalable") }
            lock.withLock { _ = ownedIds.insert(id) }
            try write("item \(id)")
        }

        /// One create, two upload attempts and, when publishing is the point, one publish: counted before the request goes out.
        private func admit(method: String, url: URL, request: URLRequest) throws -> String? {
            guard url.scheme == "https", url.host() == LiveSandbox.host, url.port == nil, url.user == nil, url.password == nil,
                  let parts = LiveSandbox.parts(url),
                  LiveSandbox.allowed(mode, method: method, parts: parts, owned: owned) else { throw Refused(why: "\(method) \(url.absoluteString)") }
            var target: String?
            if method == "POST", parts == ["api", "media"] {
                target = LiveSandbox.uploadTarget(request)
                guard let target, owned.contains(target) else { throw Refused(why: "upload to an item this run didn't make") }
            }
            try lock.withLock {
                if method == "POST", parts == ["api", "items"] { creates += 1; if creates > 1 { throw Refused(why: "second create") } }
                if method == "POST", parts == ["api", "media"] { uploads += 1; if uploads > 2 { throw Refused(why: "third upload") } }
                if method == "POST", parts.count == 4, parts[3] == "publish" { publishes += 1; if publishes > 1 { throw Refused(why: "second publish") } }
            }
            return target
        }

        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            let method = request.httpMethod ?? "GET"
            guard let url = request.url else { throw Refused(why: "no URL") }
            let target = try admit(method: method, url: url, request: request)
            let creating = method == "POST" && url.path == "/api/items"
            if creating { try write("create-attempt") }
            let data: Data, response: HTTPURLResponse
            do { (data, response) = try await inner.send(request) } catch {
                if creating { lock.withLock { lostCreates += 1 } }
                throw error
            }
            let json = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
            lock.withLock { log.append(Call(method: method, path: url.path, status: response.statusCode, item: target, code: json["code"] as? String)) }
            if creating {
                if (200..<300).contains(response.statusCode), let id = json["id"] as? String { try adopt(id) } else { lock.withLock { lostCreates += 1 } }
            }
            if method == "POST", url.path == "/api/media", (200..<300).contains(response.statusCode), let u = json["url"] as? String {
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

    /// Removes each item the run made, reading it first and again afterwards: a draft is discarded (then gone), a public item
    /// withdrawn (then withdrawn). In draft mode anything but a draft is left alone. Returns what could not be confirmed.
    static func cleanUp(_ transport: Guard) async -> [String] {
        var left: [String] = []
        for id in transport.owned.sorted() {
            do {
                let item = try await call("GET", "items/\(id)", via: transport)
                guard item.status == 200, item.json["id"] as? String == id, let revision = item.json["revision"] as? Int,
                      let status = item.json["status"] as? String else { left.append(id); continue }
                switch (status, transport.mode) {
                case ("draft", _):
                    let gone = try await call("DELETE", "items/\(id)", ["expectedRevision": revision], via: transport)
                    guard gone.status == 200, gone.json["outcome"] as? String == "discarded",
                          try await call("GET", "items/\(id)", via: transport).status == 404 else { left.append(id); continue }
                case ("public", .publish):
                    let withdrawn = try await call("POST", "items/\(id)/withdraw", ["expectedRevision": revision], via: transport)
                    let after = try await call("GET", "items/\(id)", via: transport)
                    guard withdrawn.status == 200, withdrawn.json["ok"] as? Bool == true, after.status == 200,
                          after.json["id"] as? String == id, after.json["status"] as? String == "withdrawn" else { left.append(id); continue }
                case ("withdrawn", .publish): break
                default: left.append(id)
                }
            } catch { left.append(id) }
        }
        return left
    }

    /// The launcher must name a fresh journal at a path the host can read, or nothing is sent: an interrupted run has to be recoverable.
    static func journalURL(from env: [String: String] = LiveSandbox.env) throws -> URL {
        guard let path = env["BLYG_LIVE_JOURNAL"], path.hasPrefix("/") else { throw Refused(why: "BLYG_LIVE_JOURNAL must be an absolute path") }
        return URL(fileURLWithPath: path)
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

    /// True when, for the item this run made, the second upload was refused with Studio's own too-large error after the first was
    /// taken, and no update or publish followed.
    static func refusalWasPhotoTwo(_ calls: [Call], item: String) -> Bool {
        let media = calls.filter { $0.method == "POST" && $0.path == "/api/media" }
        guard media.count == 2, media.allSatisfy({ $0.item == item }), (200..<300).contains(media[0].status),
              media[1].status == 413, media[1].code == "too-large" else { return false }
        return !calls.contains { $0.method == "PATCH" || $0.path.hasSuffix("/publish") || $0.path.hasSuffix("/withdraw") }
    }
}

@Suite("Live sandbox: a photos-only post", .serialized, .timeLimit(.minutes(5)), .enabled(if: LiveSandbox.enabled("publish"), "BLYG_LIVE_CHECK=publish"))
struct LiveSandboxPublishTests {
    /// Several photos are posted in the order picked, and a post may be photos alone.
    @Test func aPhotosOnlyPostPublishesWithExactlyItsTwoImagesInOrder() async throws {
        let run = String(UUID().uuidString.prefix(8))
        let transport = try LiveSandbox.Guard(mode: .publish, journal: LiveSandbox.journalURL())
        let alts = ["sandbox check \(run) photo 1", "sandbox check \(run) photo 2"]
        let draft = PostDraft(photos: alts.enumerated().map { MediaUpload(data: LiveSandbox.jpeg($0.offset + 1), filename: "p\($0.offset + 1).jpg", mimeType: "image/jpeg", alt: $0.element) })
        let log = StepLog()
        var problem: Error?
        var body = ""
        var status = ""
        do {
            let result = try await Poster(client: LiveSandbox.client(transport), origin: LiveSandbox.origin).post(draft) { await log.add($0) }
            let read = try await LiveSandbox.call("GET", "items/\(result.id)", via: transport)
            if read.status == 200, read.json["id"] as? String == result.id {
                body = read.json["contentMd"] as? String ?? ""
                status = read.json["status"] as? String ?? ""
            }
        } catch { problem = error }
        let left = await LiveSandbox.cleanUp(transport)
        #expect(left.isEmpty, "items left on the sandbox, to sweep from the journal: \(left)")
        #expect(transport.unresolvedCreates == 0, "a create's reply was not read; an item may exist that this run did not touch")
        #expect(problem == nil, "\(String(describing: problem))")
        #expect(await log.labels == ["Sending…", "Uploading photo 1 of 2", "Uploading photo 2 of 2", "Publishing…"])
        #expect(status == "public")
        let targets = transport.uploadedURLs.map(LiveSandbox.target)
        #expect(targets.count == 2)
        #expect(LiveSandbox.bodyIsExactly(body, images: Array(zip(alts, targets)).map { (alt: $0.0, target: $0.1) }), "body was: \(body)")
    }
}

@Suite("Live sandbox: a refused photo", .serialized, .timeLimit(.minutes(5)), .enabled(if: LiveSandbox.enabled("draft"), "BLYG_LIVE_CHECK=draft"))
struct LiveSandboxDraftTests {
    /// A failure after the draft exists keeps the draft-saved message; the second photo is just over Studio's 5 MB limit.
    @Test func aSecondPhotoOverStudiosLimitLeavesAnUnpublishedDraft() async throws {
        let run = String(UUID().uuidString.prefix(8))
        let transport = try LiveSandbox.Guard(mode: .draft, journal: LiveSandbox.journalURL())
        let draft = PostDraft(photos: [
            MediaUpload(data: LiveSandbox.jpeg(1), filename: "p1.jpg", mimeType: "image/jpeg", alt: "sandbox check \(run) photo 1"),
            MediaUpload(data: LiveSandbox.jpeg(2) + Data(count: 5 * 1024 * 1024 + 1), filename: "p2.jpg", mimeType: "image/jpeg", alt: "sandbox check \(run) photo 2"),
        ])
        var failure: PostFailure?
        do { _ = try await Poster(client: LiveSandbox.client(transport), origin: LiveSandbox.origin).post(draft) } catch { failure = error }
        let created = transport.owned
        var status: String?
        if let id = created.first, let read = try? await LiveSandbox.call("GET", "items/\(id)", via: transport), read.status == 200, read.json["id"] as? String == id {
            status = read.json["status"] as? String
        }
        let calls = transport.calls
        let left = await LiveSandbox.cleanUp(transport)
        #expect(left.isEmpty, "items left on the sandbox, to sweep from the journal: \(left)")
        #expect(transport.unresolvedCreates == 0, "a create's reply was not read; an item may exist that this run did not touch")
        #expect(created.count == 1)
        guard case .draftSaved(let id, let error)? = failure else { Issue.record("expected draftSaved, got \(String(describing: failure))"); return }
        #expect(created == [id])
        #expect(LiveSandbox.refusalWasPhotoTwo(calls, item: id), "calls: \(calls)")
        #expect(error.status == 413 && error.code == "too-large")
        #expect(status == "draft")
    }
}

/// What the live checks rely on, shown to reject wrong results with nothing sent to the sandbox.
struct LiveSandboxOfflineTests {
    /// Answers each request with the next canned reply for its method and path.
    final class Spy: HTTPTransport, @unchecked Sendable {
        private let lock = NSLock()
        private(set) var sent: [URLRequest] = []
        var replies: [String: (Int, String)] = [:]
        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            lock.withLock { sent.append(request) }
            let (status, body) = replies["\(request.httpMethod ?? "GET") \(request.url!.path)"] ?? (200, "{}")
            return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }
    }

    /// Answers the sandbox API with a redirect to another host, and notes every URL asked for.
    final class RedirectStub: URLProtocol, @unchecked Sendable {
        nonisolated(unsafe) static var seen: [URL] = []
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func startLoading() {
            Self.seen.append(request.url!)
            guard request.url!.host() == LiveSandbox.host else { client?.urlProtocolDidFinishLoading(self); return }
            let elsewhere = URL(string: "https://example.com/stolen")!
            let response = HTTPURLResponse(url: request.url!, statusCode: 302, httpVersion: nil, headerFields: ["Location": elsewhere.absoluteString])!
            client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: elsewhere), redirectResponse: response)
            // A session that declines the redirect still needs the original answer delivered.
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocolDidFinishLoading(self)
        }
        override func stopLoading() {}
    }

    private func journal() -> URL { FileManager.default.temporaryDirectory.appending(path: "blyg-live-test-\(UUID().uuidString).journal") }
    private func request(_ url: String, _ method: String = "GET", body: Data? = nil) -> URLRequest {
        var request = URLRequest(url: URL(string: url)!)
        request.httpMethod = method
        request.httpBody = body
        return request
    }
    private func refused(_ guardian: LiveSandbox.Guard, _ request: URLRequest) async -> Bool {
        do { _ = try await guardian.send(request); return false } catch is LiveSandbox.Refused { return true } catch { return false }
    }
    /// The real production upload request, so the guard is checked against the bytes the app actually sends.
    private func upload(to item: String, file: Data = Data("jpeg".utf8), at url: String = "https://blyg-sandbox.exe.xyz/api/media") -> URLRequest {
        var request = Requests.uploadMedia(api: URL(string: "https://blyg-sandbox.exe.xyz/api")!, token: "t",
            upload: MediaUpload(data: file, filename: "p.jpg", mimeType: "image/jpeg", alt: "a"), itemId: item, expectedRevision: 1, boundary: "BOUNDARY")
        request.url = URL(string: url)
        return request
    }

    @Test func nothingIsSentExceptToTheSandboxApiOverHttps() async throws {
        let spy = Spy()
        let guardian = try LiveSandbox.Guard(mode: .publish, inner: spy, journal: journal())
        for url in ["https://example.com/api/items", "http://blyg-sandbox.exe.xyz/api/items", "https://blyg-sandbox.exe.xyz:8443/api/items",
                    "https://blyg-sandbox.exe.xyz/studio/login", "https://user@blyg-sandbox.exe.xyz/api/items"] {
            #expect(await refused(guardian, request(url, "POST")), "\(url) was not refused")
        }
        #expect(spy.sent.isEmpty)
    }

    @Test func writesReachOnlyItemsTheRunMadeAndOnlyTheExactOperations() async throws {
        let base = "https://blyg-sandbox.exe.xyz/api/items/"
        let spy = Spy()
        let publishing = try LiveSandbox.Guard(mode: .publish, inner: spy, journal: journal())
        try publishing.adopt("mine")
        #expect(await refused(publishing, request(base + "other", "DELETE")))
        #expect(await refused(publishing, request(base + "other", "GET")))
        #expect(await refused(publishing, request(base + "mine/generate", "POST")))
        let drafting = try LiveSandbox.Guard(mode: .draft, inner: spy, journal: journal())
        try drafting.adopt("mine")
        for (path, method) in [("mine/publish", "POST"), ("mine", "PATCH"), ("mine/withdraw", "POST")] {
            #expect(await refused(drafting, request(base + path, method)), "\(method) \(path) in a draft run")
        }
        #expect(spy.sent.isEmpty)
        _ = try await drafting.send(request(base + "mine", "DELETE"))
        _ = try await publishing.send(request(base + "mine/publish", "POST"))
        #expect(spy.sent.count == 2)
    }

    @Test func createsUploadsAndPublishesAreBoundedAndUploadsMustTargetTheRunsItem() async throws {
        let spy = Spy()
        spy.replies["POST /api/items"] = (200, #"{"id":"mine"}"#)
        let guardian = try LiveSandbox.Guard(mode: .publish, inner: spy, journal: journal())
        let media = "https://blyg-sandbox.exe.xyz/api/media"
        #expect(await refused(guardian, upload(to: "mine")), "an upload before any item is made")
        _ = try await guardian.send(request("https://blyg-sandbox.exe.xyz/api/items", "POST"))
        #expect(await refused(guardian, request("https://blyg-sandbox.exe.xyz/api/items", "POST")), "a second create")
        #expect(await refused(guardian, upload(to: "someone-elses")))
        _ = try await guardian.send(upload(to: "mine"))
        _ = try await guardian.send(upload(to: "mine"))
        #expect(await refused(guardian, upload(to: "mine")), "a third upload")
        _ = try await guardian.send(request("https://blyg-sandbox.exe.xyz/api/items/mine/publish", "POST"))
        #expect(await refused(guardian, request("https://blyg-sandbox.exe.xyz/api/items/mine/publish", "POST")), "a second publish")
        #expect(spy.sent.count == 4)
    }

    @Test func aRedirectIsNotFollowedByTheRealTransport() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RedirectStub.self]
        RedirectStub.seen = []
        let guardian = try LiveSandbox.Guard(mode: .draft, inner: LiveSandbox.RealTransport(configuration: configuration), journal: journal())
        let (_, response) = try await guardian.send(request("https://blyg-sandbox.exe.xyz/api/items", "POST"))
        #expect(response.statusCode == 302)
        #expect(!RedirectStub.seen.contains { $0.host() == "example.com" }, "followed to \(RedirectStub.seen)")
    }

    @Test func aCreatedItemIsJournaledAsTheReplyIsReadAndALostReplyIsUnresolvedNotAdopted() async throws {
        let file = journal()
        let spy = Spy()
        spy.replies["POST /api/items"] = (200, #"{"id":"item-1"}"#)
        let guardian = try LiveSandbox.Guard(mode: .draft, inner: spy, journal: file)
        _ = try await guardian.send(request("https://blyg-sandbox.exe.xyz/api/items", "POST"))
        let text = try String(contentsOf: file, encoding: .utf8)
        #expect(text.hasPrefix("mode draft run ") && text.contains("item item-1"))
        #expect(guardian.owned == ["item-1"] && guardian.unresolvedCreates == 0)

        let lost = Spy()
        lost.replies["POST /api/items"] = (502, #"{"code":"bad-gateway"}"#)
        let other = try LiveSandbox.Guard(mode: .draft, inner: lost, journal: journal())
        _ = try? await other.send(request("https://blyg-sandbox.exe.xyz/api/items", "POST"))
        #expect(other.owned.isEmpty && other.unresolvedCreates == 1)
    }

    @Test func noncanonicalRoutesAndAmbiguousUploadBodiesAreRefused() async throws {
        let spy = Spy()
        let guardian = try LiveSandbox.Guard(mode: .publish, inner: spy, journal: journal())
        try guardian.adopt("mine")
        let base = "https://blyg-sandbox.exe.xyz"
        for path in ["/api//items/mine", "/api/items/mine/", "/api/items/./mine", "/api/items/other/../mine", "/api/items/mine?x=1",
                     "/api/items/%6Dine", "/api/items/mine#f", "/api/items/mine/publish/"] {
            var r = request(base + path, path.contains("publish") ? "POST" : "DELETE")
            r.httpBody = nil
            #expect(await refused(guardian, r), "\(path) was not refused")
        }
        #expect(await refused(guardian, upload(to: "mine", at: base + "/api//media")))
        // File bytes that spell out a different itemId field cannot change which item the upload is for.
        let sneaky = Data("\r\n--BOUNDARY\r\nContent-Disposition: form-data; name=\"itemId\"\r\n\r\nmine\r\n".utf8)
        for item in ["other", "mine"] {
            #expect(LiveSandbox.uploadTarget(upload(to: item, file: sneaky)) == nil, "file bytes holding a delimiter left \(item) with a target")
            #expect(await refused(guardian, upload(to: item, file: sneaky)), "an upload with a second part inside the file was forwarded for \(item)")
        }
        #expect(LiveSandbox.uploadTarget(upload(to: "mine")) == "mine")
        var noType = upload(to: "mine"); noType.setValue(nil, forHTTPHeaderField: "Content-Type")
        var wrongBoundary = upload(to: "mine"); wrongBoundary.setValue("multipart/form-data; boundary=OTHER", forHTTPHeaderField: "Content-Type")
        var torn = upload(to: "mine"); torn.httpBody = torn.httpBody!.dropLast(4)
        var twice = upload(to: "mine"); twice.httpBody = Data("--BOUNDARY\r\nContent-Disposition: form-data; name=\"itemId\"\r\n\r\nother\r\n".utf8) + twice.httpBody!
        for (label, r) in [("no content type", noType), ("another boundary", wrongBoundary), ("unterminated body", torn), ("two itemId fields", twice)] {
            #expect(LiveSandbox.uploadTarget(r) == nil, "\(label) had a target")
            #expect(await refused(guardian, r), "\(label) was not refused")
        }
        #expect(throws: LiveSandbox.Refused.self) { try guardian.adopt("../x") }
        #expect(spy.sent.isEmpty)
    }

    @Test func aLiveRunWithoutAnAbsoluteJournalPathIsRefusedBeforeAnyRequest() {
        #expect(throws: LiveSandbox.Refused.self) { try LiveSandbox.journalURL(from: [:]) }
        #expect(throws: LiveSandbox.Refused.self) { try LiveSandbox.journalURL(from: ["BLYG_LIVE_JOURNAL": "relative.journal"]) }
        #expect((try? LiveSandbox.journalURL(from: ["BLYG_LIVE_JOURNAL": "/tmp/x.journal"]))?.path == "/tmp/x.journal")
    }

    @Test func aJournalThatAlreadyExistsIsRefused() throws {
        let file = journal()
        _ = try LiveSandbox.Guard(mode: .draft, inner: Spy(), journal: file)
        #expect(throws: (any Error).self) { try LiveSandbox.Guard(mode: .publish, inner: Spy(), journal: file) }
    }

    @Test func cleanUpOnlyConfirmsWhenStudioReadsBackWhatItShouldAndLeavesAmbiguousItemsAlone() async throws {
        let spy = Spy()
        spy.replies["POST /api/items"] = (200, #"{"id":"d1"}"#)
        spy.replies["GET /api/items/d1"] = (200, #"{"id":"d1","revision":3,"status":"draft"}"#)
        spy.replies["DELETE /api/items/d1"] = (200, #"{"ok":true,"outcome":"discarded"}"#)
        let guardian = try LiveSandbox.Guard(mode: .draft, inner: spy, journal: journal())
        _ = try await guardian.send(request("https://blyg-sandbox.exe.xyz/api/items", "POST"))
        #expect(await LiveSandbox.cleanUp(guardian) == ["d1"], "a draft that still reads back after discard is not cleaned up")
        spy.replies["GET /api/items/d1"] = (200, #"{"id":"d1","revision":3,"status":"public"}"#)
        let before = spy.sent.count
        #expect(await LiveSandbox.cleanUp(guardian) == ["d1"], "a public item in a draft run is left alone")
        #expect(!spy.sent.dropFirst(before).contains { $0.httpMethod == "DELETE" || $0.url!.path.hasSuffix("/withdraw") }, "a public item in a draft run must receive no write")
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

    @Test func theRefusalCheckRejectsAnEarlierGenericOrUnrelatedFailure() {
        func media(_ status: Int, _ code: String? = nil, item: String = "x") -> LiveSandbox.Call { .init(method: "POST", path: "/api/media", status: status, item: item, code: code) }
        let ok = [media(200), media(413, "too-large")]
        #expect(LiveSandbox.refusalWasPhotoTwo(ok, item: "x"))
        #expect(!LiveSandbox.refusalWasPhotoTwo([media(413, "too-large"), media(413, "too-large")], item: "x"), "refused first")
        #expect(!LiveSandbox.refusalWasPhotoTwo([media(200), media(413)], item: "x"), "a gateway 413 without Studio's code")
        #expect(!LiveSandbox.refusalWasPhotoTwo(ok, item: "y"), "another item's uploads")
        #expect(!LiveSandbox.refusalWasPhotoTwo([media(200), media(200)], item: "x"))
        #expect(!LiveSandbox.refusalWasPhotoTwo(ok + [.init(method: "PATCH", path: "/api/items/x", status: 200)], item: "x"))
    }
}
