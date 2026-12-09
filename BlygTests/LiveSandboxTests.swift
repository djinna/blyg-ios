import Foundation
import Testing
import UIKit
@testable import Blyg

/// The posting client against the real sandbox blyg's Studio (https://blyg-sandbox.exe.xyz), with its owner token read from
/// BLYG_SANDBOX_TOKEN (pass it to xcodebuild as TEST_RUNNER_BLYG_SANDBOX_TOKEN, so it is never a command-line argument or
/// launch argument). Skipped without it. Every item a run makes is recorded as it is seen and removed afterwards by id:
/// drafts are discarded, published items withdrawn. BLYG_LIVE_IDS_FILE, when set, gets each id as it appears, for cleanup
/// after an interrupted run.
enum LiveSandbox {
    static let host = "blyg-sandbox.exe.xyz"
    static let api = URL(string: "https://\(host)/api")!
    static let origin = URL(string: "https://\(host)/")!
    static var token: String { ProcessInfo.processInfo.environment["BLYG_SANDBOX_TOKEN"] ?? "" }

    /// Sends only to the sandbox's own API over https, whatever the code under test asks for. `allowPublish` false makes a
    /// run that must not publish unable to.
    final class Guard: HTTPTransport, @unchecked Sendable {
        struct Refused: Error { let why: String }
        let allowPublish: Bool
        private let lock = NSLock()
        private var created: [String] = []
        private let inner = URLSessionTransport()
        init(allowPublish: Bool) { self.allowPublish = allowPublish }
        var ids: [String] { lock.withLock { created } }

        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            guard let url = request.url, url.scheme == "https", url.host() == LiveSandbox.host, url.port == nil,
                  url.path.hasPrefix("/api/") else { throw Refused(why: "not the sandbox API: \(request.url?.absoluteString ?? "")") }
            if !allowPublish, url.path.hasSuffix("/publish") { throw Refused(why: "publishing is not allowed in this run") }
            let (data, response) = try await inner.send(request)
            if request.httpMethod == "POST", url.path == "/api/items", (200..<300).contains(response.statusCode),
               let id = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["id"] as? String {
                lock.withLock { created.append(id) }
                if let file = ProcessInfo.processInfo.environment["BLYG_LIVE_IDS_FILE"],
                   let handle = FileHandle(forWritingAtPath: file) ?? (FileManager.default.createFile(atPath: file, contents: nil) ? FileHandle(forWritingAtPath: file) : nil) {
                    handle.seekToEndOfFile(); handle.write(Data((id + "\n").utf8)); try? handle.close()
                }
            }
            return (data, response)
        }
    }

    static func client(_ transport: Guard) -> StudioClient { StudioClient(api: api, token: token, transport: transport) }

    static func call(_ method: String, _ path: String, _ body: [String: Any]? = nil, via transport: Guard) async throws -> [String: Any] {
        var request = URLRequest(url: api.appending(path: path))
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, response) = try await transport.send(request)
        let json = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        guard (200..<300).contains(response.statusCode) else { throw Guard.Refused(why: "\(method) \(path): \(response.statusCode)") }
        return json
    }

    /// Removes every item this run's transport saw made: a draft is discarded, a published item withdrawn.
    static func cleanUp(_ transport: Guard) async -> [String] {
        var left: [String] = []
        for id in transport.ids {
            do {
                let item = try await call("GET", "items/\(id)", via: transport)
                let revision = item["revision"] as? Int ?? 0
                if item["status"] as? String == "published" {
                    _ = try await call("POST", "items/\(id)/withdraw", ["expectedRevision": revision], via: transport)
                } else {
                    _ = try await call("DELETE", "items/\(id)", ["expectedRevision": revision], via: transport)
                }
            } catch { left.append(id) }
        }
        return left
    }

    static func jpeg(_ index: Int) -> Data {
        let size = CGSize(width: 64, height: 48)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor(hue: CGFloat(index) / 5 + 0.05, saturation: 0.55, brightness: 0.85, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }.jpegData(compressionQuality: 0.8)!
    }

    /// The descriptions of the image lines in a post's Markdown, in order.
    static func imageAlts(in markdown: String) -> [String] {
        markdown.split(separator: "\n").compactMap { line in
            guard line.hasPrefix("!["), let end = line.range(of: "](") else { return nil }
            return String(line[line.index(line.startIndex, offsetBy: 2)..<end.lowerBound])
        }
    }
}

@Suite("Live sandbox posting", .serialized, .enabled(if: !LiveSandbox.token.isEmpty, "needs BLYG_SANDBOX_TOKEN"))
struct LiveSandboxTests {
    /// Captain: several photos posted in the order picked; a photos-only post is allowed.
    @Test func aPhotosOnlyPostPublishesWithItsImagesInOrder() async throws {
        let transport = LiveSandbox.Guard(allowPublish: true)
        let run = UUID().uuidString.prefix(8)
        let draft = PostDraft(photos: (1...2).map { MediaUpload(data: LiveSandbox.jpeg($0), filename: "p\($0).jpg", mimeType: "image/jpeg", alt: "BLI-21 \(run) photo \($0)") })
        let poster = Poster(client: LiveSandbox.client(transport), origin: LiveSandbox.origin)
        var labels: [String] = []
        let log = StepLog()
        var verdict: Result<Void, Error> = .success(())
        do {
            let result = try await poster.post(draft) { await log.add($0) }
            labels = await log.labels
            let item = try await LiveSandbox.call("GET", "items/\(result.id)", via: transport)
            #expect(item["status"] as? String == "published")
            #expect(LiveSandbox.imageAlts(in: item["contentMd"] as? String ?? "") == ["BLI-21 \(run) photo 1", "BLI-21 \(run) photo 2"])
        } catch { verdict = .failure(error) }
        let left = await LiveSandbox.cleanUp(transport)
        #expect(left.isEmpty, "items left on the sandbox: \(left)")
        try verdict.get()
        #expect(labels == ["Sending…", "Uploading photo 1 of 2", "Uploading photo 2 of 2", "Publishing…"])
    }

    /// Captain: a failure after the draft exists keeps the draft-saved message. The second photo is over Studio's 5 MB limit.
    @Test func aPhotoOverStudiosLimitLeavesAnUnpublishedDraft() async throws {
        let transport = LiveSandbox.Guard(allowPublish: false)
        let run = UUID().uuidString.prefix(8)
        let big = LiveSandbox.jpeg(2) + Data(count: 5 * 1024 * 1024 + 1)
        let draft = PostDraft(photos: [
            MediaUpload(data: LiveSandbox.jpeg(1), filename: "p1.jpg", mimeType: "image/jpeg", alt: "BLI-21 \(run) photo 1"),
            MediaUpload(data: big, filename: "p2.jpg", mimeType: "image/jpeg", alt: "BLI-21 \(run) photo 2"),
        ])
        let poster = Poster(client: LiveSandbox.client(transport), origin: LiveSandbox.origin)
        var failure: PostFailure?
        var status: String?
        do {
            _ = try await poster.post(draft)
        } catch { failure = error }
        if let id = transport.ids.first { status = try? await LiveSandbox.call("GET", "items/\(id)", via: transport)["status"] as? String }
        let left = await LiveSandbox.cleanUp(transport)
        #expect(left.isEmpty, "items left on the sandbox: \(left)")
        guard case .draftSaved(let id, let error)? = failure else { Issue.record("expected draftSaved, got \(String(describing: failure))"); return }
        #expect(id == transport.ids.first)
        #expect(error.status == 413, "Studio refuses the oversize photo: \(error)")
        #expect(status == "draft")
    }
}

/// The checks above must be able to fail: the image-line reader rejects a wrong order and a missing photo.
struct LiveSandboxReaderTests {
    @Test func theImageReaderSeesOrderAndMissingPhotos() {
        let md = "![a](/media/1.jpg)\n\n![b](/media/2.jpg)"
        #expect(LiveSandbox.imageAlts(in: md) == ["a", "b"])
        #expect(LiveSandbox.imageAlts(in: md) != ["b", "a"])
        #expect(LiveSandbox.imageAlts(in: "![a](/media/1.jpg)") != ["a", "b"])
    }
}

/// The guard refuses before any request is sent, so these need no network or token.
struct LiveSandboxGuardTests {
    private func refused(_ url: String, method: String = "GET", allowPublish: Bool = true) async -> Bool {
        var request = URLRequest(url: URL(string: url)!)
        request.httpMethod = method
        do { _ = try await LiveSandbox.Guard(allowPublish: allowPublish).send(request); return false }
        catch is LiveSandbox.Guard.Refused { return true } catch { return false }
    }

    @Test func itSendsNowhereButTheSandboxApiOverHttps() async {
        #expect(await refused("https://example.com/api/items"))
        #expect(await refused("http://blyg-sandbox.exe.xyz/api/items"))
        #expect(await refused("https://blyg-sandbox.exe.xyz:8443/api/items"))
        #expect(await refused("https://blyg-sandbox.exe.xyz/studio/login"))
    }

    @Test func aRunThatMustNotPublishCannotPublish() async {
        #expect(await refused("https://blyg-sandbox.exe.xyz/api/items/abc/publish", method: "POST", allowPublish: false))
    }
}
