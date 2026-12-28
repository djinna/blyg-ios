import AVFoundation
import Foundation
import Testing
@testable import Blyg

/// One real clip through the app's own code to the sandbox: Studio's limit, the conversion, the upload from a file, and
/// the public copy anyone can fetch. Opt-in like the checks in `LiveSandboxTests` (BLYG_SANDBOX_TOKEN, BLYG_LIVE_JOURNAL and
/// BLYG_LIVE_CHECK=clip): it makes one public post and withdraws it.
@Suite("Live sandbox: a post with a clip", .serialized, .timeLimit(.minutes(5)), .enabled(if: LiveSandbox.enabled("clip"), "BLYG_LIVE_CHECK=clip"))
struct LiveClipTests {
    /// The app's own transport, for the sandbox only, so the upload goes from a file as it does in the app. `LiveSandbox.Guard`
    /// reads each upload from memory to check it.
    private struct Transport: HTTPTransport {
        let real = URLSessionTransport()
        func allow(_ request: URLRequest) throws {
            guard let url = request.url, url.scheme == "https", url.host() == LiveSandbox.host, url.port == nil, url.path.hasPrefix("/api/") else {
                throw LiveSandbox.Refused(why: "not the sandbox")
            }
        }
        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            try allow(request)
            let answer = try await real.send(request)
            if request.httpMethod == "POST", request.url?.path == "/api/items", let id = try? JSONDecoder().decode(StudioItem.self, from: answer.0).id {
                try Data("mode clip\nitem \(id)\n".utf8).write(to: LiveSandbox.journalURL(), options: .withoutOverwriting)
            }
            return answer
        }
        func upload(_ request: URLRequest, from file: URL) async throws -> (Data, HTTPURLResponse) {
            try allow(request)
            return try await real.upload(request, from: file)
        }
    }

    private func call(_ method: String, _ path: String, _ body: [String: Any]? = nil) async throws -> (status: Int, json: [String: Any]) {
        let url = LiveSandbox.api.appending(path: path)
        let request = body.map { Requests.json(method, url, token: LiveSandbox.token, $0) } ?? Requests.request(method, url, token: LiveSandbox.token)
        let (data, response) = try await Transport().send(request)
        return (response.statusCode, (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:])
    }

    @Test func aClipIsPostedAndItsPublicCopyPlaysAndSaysNoPlace() async throws {
        let client = StudioClient(api: LiveSandbox.api, token: LiveSandbox.token, transport: Transport())
        guard case .bytes(let limit, let takesPoster) = await client.clipLimit() else { Issue.record("the sandbox takes no clips"); return }
        #expect(takesPoster)
        let original = try await SeededClip.make(seconds: 14, width: 1280, height: 720, noisy: true)
        #expect(try await ClipPrep.saysWhere(AVURLAsset(url: original.url)), "the original must have a place to lose")
        let source = try await ClipPrep.inspect(original), poster = source.still.flatMap(ClipPrep.poster)
        let clip = try await ClipPrep.convert(source, maxBytes: limit - (poster?.count ?? 0), removingSound: false)
        let alt = "sandbox check \(UUID().uuidString.prefix(8)) clip"

        let result = try await Poster(client: client, origin: LiveSandbox.origin)
            .post(PostDraft(photos: [.clip(clip.file, alt: alt, poster: poster)])) { _ in }
        let item = try await call("GET", "items/\(result.id)")
        let problem: Error?
        do { try await checkPublicCopy(item.json["contentMd"] as? String ?? "", html: (item.json["published"] as? [String: Any])?["contentHtml"] as? String ?? "", sent: clip); problem = nil } catch { problem = error }

        // Withdrawn whatever the check found.
        let revision = try #require(item.json["revision"] as? Int)
        #expect(try await call("POST", "items/\(result.id)/withdraw", ["expectedRevision": revision]).status == 200)
        #expect(try await call("GET", "items/\(result.id)").json["status"] as? String == "withdrawn")
        #expect(item.json["status"] as? String == "public")
        #expect(problem == nil, "\(String(describing: problem))")
    }

    /// Fetched as a reader would, with no token.
    private func checkPublicCopy(_ markdown: String, html: String, sent: PreparedClip) async throws {
        let path = try #require(markdown.firstMatch(of: /\]\(([^)\s]+\.mp4)\)/)?.1, "no clip in: \(markdown)")
        let url = try #require(URL(string: String(path), relativeTo: LiveSandbox.origin))
        #expect(html.contains("poster=\"\(url.absoluteString.replacing(".p.mp4", with: ".p.jpg"))\""), "the page shows no still: \(html)")
        let (data, response) = try await URLSession(configuration: .ephemeral).data(from: url)
        #expect((response as? HTTPURLResponse)?.statusCode == 200)
        #expect(data.count == sent.file.byteCount, "\(data.count) bytes came back of \(sent.file.byteCount)")
        let copy = TemporaryFile(extension: "mp4")
        try data.write(to: copy.url)
        let asset = AVURLAsset(url: copy.url)
        #expect(try await asset.load(.isPlayable))
        #expect(try await abs(asset.load(.duration).seconds - 14) < 0.5)
        #expect(try await !ClipPrep.saysWhere(asset), "the public copy says where it was filmed")
    }
}
