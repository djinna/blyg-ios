import Foundation
import Testing
@testable import Blyg

/// A stand-in Studio that keeps drafts, uploads and what was published by Studio's own rules (read in its source, 0.82.0): every
/// change to an item raises its revision by one and is refused at any other revision, publishing included; the same file
/// sent to the same draft again is the upload already there, first description and all. Requests can be made to fail.
final class PretendStudio: HTTPTransport, @unchecked Sendable {
    enum Fault: Equatable {
        /// The connection drops before the request is acted on, or after, so only the answer is lost.
        case lostRequest, lostAnswer
        /// Dropped, and acted on only when the next request comes in.
        case late
        /// Refused with a status, or acted on and then answered with one.
        case refused(Int), actedThen(Int)
    }
    struct Media { var id: String, alt: String, bytes: String }
    struct Item { var id: String, kind: String, stub: String, md: String, revision = 1, status = "draft", version = 0, media: [Media] = [] }

    let origin: URL
    var items: [Item] = []
    /// Everything ever published, as it read then: image addresses are written as the file and description behind them.
    var published: [(id: String, reads: String)] = []
    var requests: [String] = []
    var uploads: [String] { requests.filter { $0 == "upload" } }
    /// Asked before each request, with its name: getItem, create, upload, update or publish.
    var fault: (String) -> Fault? = { _ in nil }
    var mayRead = true
    private var waiting: [() -> Void] = []
    private var made = 0

    init(_ origin: String = "https://pretend.example/") { self.origin = URL(string: origin)! }

    var client: StudioClient { StudioClient(api: origin.appending(path: "api"), token: "t", transport: self) }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let held = waiting
        waiting = []
        held.forEach { $0() }
        let (name, act) = try route(request)
        requests.append(name)
        func answer(_ status: Int, _ body: [String: Any]) throws -> (Data, HTTPURLResponse) {
            (try JSONSerialization.data(withJSONObject: body), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }
        switch fault(name) {
        case nil: let (status, body) = act(); return try answer(status, body)
        case .lostRequest: throw URLError(.networkConnectionLost)
        case .lostAnswer: _ = act(); throw URLError(.timedOut)
        case .late: waiting.append { _ = act() }; throw URLError(.timedOut)
        case .refused(let status): return try answer(status, ["code": "http-\(status)", "message": "refused"])
        case .actedThen(let status): _ = act(); return try answer(status, ["code": "http-\(status)", "message": "broke"])
        }
    }

    private typealias Act = () -> (Int, [String: Any])

    private func route(_ request: URLRequest) throws -> (String, Act) {
        let parts = request.url!.path().split(separator: "/").drop { $0 != "api" }.dropFirst().map(String.init)
        let body = request.httpBody ?? Data()
        let json = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
        switch (request.httpMethod!, parts.first, parts.count) {
        case ("GET", "items", 2):
            return ("getItem", { self.mayRead ? self.at(parts[1]) { self.show($0) } : (403, ["code": "forbidden", "message": "no"]) })
        case ("POST", "items", 1): return ("create", { self.create(json) })
        case ("PATCH", "items", 2):
            return ("update", { self.at(parts[1], json["expectedRevision"]) { $0.md = json["contentMd"] as! String; $0.revision += 1; return self.show($0) } })
        case ("POST", "items", 3): return ("publish", { self.at(parts[1], json["expectedRevision"]) { self.publish(&$0) } })
        case ("POST", "media", 1):
            let form = String(decoding: body, as: UTF8.self)
            func field(_ name: String) -> String? {
                form.range(of: "name=\"\(name)\"").flatMap { form[$0.upperBound...].range(of: "\r\n\r\n") }
                    .map { String(form[$0.upperBound...].prefix { $0 != "\r\n" }) }
            }
            return ("upload", { self.at(field("itemId")!, Int(field("expectedRevision")!)) { item in
                let bytes = field("file")! + (field("poster").map { "+" + $0 } ?? "")
                if let same = item.media.first(where: { $0.bytes == bytes }) {
                    return (200, ["id": same.id, "url": self.address(same.id), "mime": "x", "duplicate": true, "revision": item.revision])
                }
                self.made += 1
                let media = Media(id: "m\(self.made)", alt: field("alt") ?? "", bytes: bytes)
                item.media.append(media)
                item.revision += 1
                return (201, ["id": media.id, "url": self.address(media.id), "mime": "x", "revision": item.revision])
            } })
        default: throw URLError(.badURL)
        }
    }

    private func at(_ id: String, _ revision: Any?? = nil, _ change: (inout Item) -> (Int, [String: Any])) -> (Int, [String: Any]) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return (404, ["code": "not-found", "message": "not found"]) }
        if let revision, revision as? Int != items[index].revision { return (409, ["code": "revision-conflict", "message": "item revision conflict"]) }
        return change(&items[index])
    }

    private func show(_ item: Item) -> (Int, [String: Any]) {
        (200, ["id": item.id, "revision": item.revision, "kind": item.kind, "status": item.status, "version": item.version, "contentMd": item.md])
    }

    private func create(_ json: [String: Any]) -> (Int, [String: Any]) {
        made += 1
        let source = json["source"] as? [String: String], stub = json["stubOf"] as? [String: Any]
        let quote = source.map { "![[\($0["remoteId"]!)]]\n> \(json["selection"] as! String)\n\n" }
        items.append(Item(id: "i\(made)", kind: source == nil ? json["kind"] as! String : "thread",
                          stub: source?["remoteId"] ?? stub?["id"] as? String ?? "", md: quote ?? json["contentMd"] as! String))
        return (201, show(items.last!).1)
    }

    private func publish(_ item: inout Item) -> (Int, [String: Any]) {
        item.status = "public"; item.version += 1; item.revision += 1
        published.append((item.id, reads(item)))
        return (200, ["ok": true, "version": item.version, "revision": item.revision])
    }

    private func address(_ id: String) -> String { origin.absoluteString + "media/\(id)" }

    private func reads(_ item: Item) -> String {
        var text = item.md
        for media in item.media {
            let shown = "(\(media.bytes)|\(media.alt))"
            text = text.replacingOccurrences(of: "(\(address(media.id)))", with: shown).replacingOccurrences(of: "(media/\(media.id))", with: shown)
        }
        return "\(item.kind) \(item.stub) \(item.media.map(\.bytes)) \(text)"
    }

    /// Someone at work in Studio itself.
    func inStudio(_ id: String, _ change: (inout Item) -> Void) { _ = at(id) { change(&$0); $0.revision += 1; return (200, [:]) } }
    func publishInStudio(_ id: String) { _ = at(id) { publish(&$0) } }
}

/// What the composer shows, and how it should read once published, worked out apart from the app's own code.
struct Shown: Equatable {
    struct File: Equatable { var bytes: String, alt: String, size = PhotoSize.full, clip: TemporaryFile? = nil }
    var text = "Slow mornings"
    var link: String?
    var files: [File] = []
    var replyTo: ReplyTarget?
    var quote: ReplyQuote?

    var draft: PostDraft {
        PostDraft(text: text, link: link.flatMap { URL(string: $0) }, photos: files.map { file in
            if let clip = file.clip { return .clip(clip, alt: file.alt, poster: Data("still".utf8)) }
            return MediaUpload(data: Data(file.bytes.utf8), filename: "photo.jpg", mimeType: "image/jpeg", alt: file.alt, size: file.size)
        })
    }

    var reads: String {
        let bytes = files.map { $0.clip == nil ? $0.bytes : $0.bytes + "+still" }
        let lines = zip(files, bytes).map { file, bytes in
            "![\(file.alt)](\(bytes)|\(file.alt))" + (file.size == .full ? "" : file.size == .medium ? "{width=66%}" : "{width=33%}")
        }
        let own = [text, link.map { "<\($0)>" } ?? ""].filter { !$0.isEmpty } + lines
        let quoted = quote.map { "![[r1]]\n> \($0.passage)" }
        let all = quote?.wordsAbove == false ? [quoted!] + own : own + [quoted].compactMap(\.self)
        return "\(replyTo == nil ? "fragment" : "thread") \(replyTo?.id ?? "") \(bytes) \(all.joined(separator: "\n\n"))"
    }

    static func clip(_ bytes: String) -> File {
        let file = TemporaryFile(extension: "mp4")
        try! Data(bytes.utf8).write(to: file.url)
        return File(bytes: bytes, alt: "about \(bytes)", clip: file)
    }

    static let reply = ReplyTarget(origin: URL(string: "https://other.example/")!, id: "r1", version: 2, blygTitle: "Other", excerpt: "x")
    static let photos = [File(bytes: "one", alt: "first", size: .medium), File(bytes: "two", alt: "second")]
    static let kinds: [Shown] = [
        Shown(), Shown(files: photos), Shown(link: "https://example.org/", files: photos + [clip("film")]),
        Shown(files: photos, replyTo: reply),
        Shown(files: photos, replyTo: reply, quote: ReplyQuote(subscriptionId: "s", passage: "their words", wordsAbove: true)),
        Shown(replyTo: reply, quote: ReplyQuote(subscriptionId: "s", passage: "their words", wordsAbove: false)),
    ]
}

/// Taps Post, as the composer does.
private func tap(_ shown: Shown, _ studio: PretendStudio, _ unfinished: UnfinishedPost?) async -> PostFailure? {
    do throws(PostFailure) {
        _ = try await Poster(client: studio.client, origin: studio.origin)
            .post(shown.draft, replyTo: shown.replyTo, quote: shown.quote, unfinished: unfinished)
        return nil
    } catch { return error }
}

struct UnfinishedPostTests {
    private static func isUnconfirmed(_ failure: PostFailure?) -> Bool {
        switch failure {
        case .transport, .mayBePublic: true
        default: false
        }
    }

    /// Fails request number `n` of the first try. False when that try has no such request.
    private func failing(_ n: Int, _ fault: PretendStudio.Fault, in studio: PretendStudio, tapping shown: Shown, _ unfinished: UnfinishedPost?) async -> (tried: String, failure: PostFailure)? {
        studio.fault = { [unowned studio] _ in studio.requests.count == n ? fault : nil }
        let failure = await tap(shown, studio, unfinished)
        studio.fault = { _ in nil }
        return failure.map { (studio.requests.last!, $0) }
    }

    @Test(arguments: 0..<6)
    func aFailureAtAnyRequestThenPostAgainPublishesItOnceAsShown(kind: Int) async {
        let shown = Shown.kinds[kind]
        var failed = 0
        for fault: PretendStudio.Fault in [.lostRequest, .lostAnswer, .late, .refused(413), .refused(429), .refused(500), .refused(503), .actedThen(500), .actedThen(502)] {
            for n in 1...8 {
                let studio = PretendStudio(), unfinished = UnfinishedPost()
                guard let first = await failing(n, fault, in: studio, tapping: shown, unfinished) else { continue }
                failed += 1
                let drafts = studio.items.count
                let second = await tap(shown, studio, unfinished)
                if second != nil { // a late request was acted on under this try's feet: nothing twice, and a third try settles it
                    #expect(fault == .late)
                    #expect(await tap(shown, studio, unfinished) == nil)
                }
                #expect(studio.published.map(\.reads) == [shown.reads], "\(fault) at \(first.tried)")
                // Refused or never received, and it carries on: no second draft and no file sent twice.
                if case .refused = fault, first.tried != "create" {
                    #expect(studio.items.count == drafts && drafts == 1)
                    #expect(studio.uploads.count == shown.files.count + (first.tried == "upload" ? 1 : 0))
                }
            }
        }
        #expect(failed >= 18)
    }

    @Test func withNothingKeptEveryTryStartsAgainAndALostAnswerPostsTwice() async {
        let shown = Shown.kinds[1], studio = PretendStudio()
        studio.fault = { [unowned studio] in $0 == "publish" && studio.published.isEmpty ? .lostAnswer : nil }
        #expect(Self.isUnconfirmed(await tap(shown, studio, nil)))
        #expect(await tap(shown, studio, nil) == nil)
        #expect(studio.published.count == 2 && studio.uploads.count == 4)
    }

    @Test func aLostAnswerToPublishingIsFoundOutWithoutPublishingAgain() async {
        let shown = Shown.kinds[2], studio = PretendStudio(), unfinished = UnfinishedPost()
        studio.fault = { $0 == "publish" ? .lostAnswer : nil }
        #expect(Self.isUnconfirmed(await tap(shown, studio, unfinished)))
        #expect(await tap(shown, studio, unfinished) == nil)
        #expect(studio.requests.suffix(2) == ["publish", "getItem"] && studio.published.count == 1)
        // A tap left over from before the screen closed finds it out too.
        #expect(await tap(shown, studio, unfinished) == nil)
        #expect(studio.published.count == 1)
    }

    /// Once an answer to publishing has been lost, no failure says that only a draft was saved.
    @Test(arguments: [PretendStudio.Fault.lostRequest, .refused(401), .refused(404), .refused(429), .refused(500)])
    func untilThatIsSettledItSaysItMayBePublic(fault: PretendStudio.Fault) async {
        let shown = Shown.kinds[1], studio = PretendStudio(), unfinished = UnfinishedPost()
        studio.fault = { $0 == "publish" ? .lostAnswer : nil }
        _ = await tap(shown, studio, unfinished)
        studio.fault = { _ in fault }
        let failure = await tap(shown, studio, unfinished)
        #expect(Self.isUnconfirmed(failure))
        #expect(failure.map { Poster.describe($0, blygTitle: "B").contains("may already be public. Check before posting again.") } == true)
        studio.fault = { _ in nil }
        #expect(await tap(shown, studio, unfinished) == nil)
        #expect(studio.published.count == 1)
    }

    /// A token with no read permission can post, but can't ask about the draft.
    @Test func withoutTheReadPermissionALostAnswerStillNeverPostsTwice() async {
        let shown = Shown.kinds[1]
        for fault in [PretendStudio.Fault.lostAnswer, .lostRequest] {
            let studio = PretendStudio(), unfinished = UnfinishedPost()
            studio.mayRead = false
            studio.fault = { $0 == "publish" ? fault : nil }
            _ = await tap(shown, studio, unfinished)
            studio.fault = { _ in nil }
            let second = await tap(shown, studio, unfinished)
            #expect(fault == .lostAnswer ? Self.isUnconfirmed(second) : second == nil)
            #expect(studio.published.count == 1 && studio.items.count == 1)
        }
        // Before publishing, it starts again, as it always has.
        let studio = PretendStudio(), unfinished = UnfinishedPost()
        studio.mayRead = false
        studio.fault = { $0 == "update" ? .refused(500) : nil }
        _ = await tap(shown, studio, unfinished)
        studio.fault = { _ in nil }
        #expect(await tap(shown, studio, unfinished) == nil)
        #expect(studio.items.count == 2 && studio.published.map(\.reads) == [shown.reads])
    }

    @Test(arguments: ["text", "link", "description", "size", "order", "removed", "bytes", "added", "clip", "reply", "passage", "side"])
    func anythingChangedStartsAgainAndPostsWhatIsShownNow(change: String) async {
        for step in ["upload", "update", "publish"] {
            let studio = PretendStudio(), unfinished = UnfinishedPost()
            var shown = Shown.kinds[4]
            shown.files.append(Shown.clip("film"))
            let before = shown
            studio.fault = { [unowned studio] in $0 == step && (step != "upload" || studio.uploads.count == 3) ? .refused(500) : nil }
            #expect(await tap(shown, studio, unfinished) != nil)
            studio.fault = { _ in nil }
            switch change {
            case "text": shown.text += "!"
            case "link": shown.link = "https://example.org/"
            case "description": shown.files[0].alt = "another"
            case "size": shown.files[0].size = .small
            case "order": shown.files.swapAt(0, 1)
            case "removed": shown.files.remove(at: 0)
            case "bytes": shown.files[0].bytes = "one, with a stamp"
            case "added": shown.files.append(.init(bytes: "three", alt: "third"))
            case "clip": shown.files[2] = Shown.clip("film")
            case "reply": shown.quote = nil
            case "passage": shown.quote?.passage = "other words"
            default: shown.quote?.wordsAbove = false
            }
            #expect(await tap(shown, studio, unfinished) == nil)
            #expect(studio.published.map(\.reads) == [shown.reads], "\(change) after \(step)")
            #expect(studio.items.count == 2)
            _ = before // its clip's file lasts as long as the test
        }
    }

    @Test func anotherBlygGetsItsOwnDraftAndComingBackFindsTheFirst() async {
        let shown = Shown.kinds[1], a = PretendStudio(), b = PretendStudio("https://second.example/blyg/"), unfinished = UnfinishedPost()
        for studio in [a, b] {
            studio.fault = { $0 == "publish" ? .refused(500) : nil }
            _ = await tap(shown, studio, unfinished)
            studio.fault = { _ in nil }
        }
        #expect(await tap(shown, a, unfinished) == nil)
        #expect(a.published.map(\.reads) == [shown.reads] && a.items.count == 1 && a.uploads.count == 2)
        #expect(b.published.isEmpty && b.uploads.count == 2)
    }

    @Test func aDraftChangedOrDeletedInStudioIsLeftAloneAndThePostGetsANewOne() async {
        let shown = Shown.kinds[1]
        let changes: [(PretendStudio) -> Void] = [
            { $0.inStudio("i1") { $0.md += " edited" } }, { $0.inStudio("i1") { $0.media.removeFirst() } },
            { $0.inStudio("i1") { $0.media.append(.init(id: "x", alt: "", bytes: "x")) } }, { $0.items = [] },
        ]
        for step in ["upload", "update", "publish"] {
            for change in changes {
                let studio = PretendStudio(), unfinished = UnfinishedPost()
                studio.fault = { [unowned studio] in $0 == step && (step != "upload" || studio.uploads.count == 2) ? .refused(500) : nil }
                _ = await tap(shown, studio, unfinished)
                studio.fault = { _ in nil }
                change(studio)
                let left = studio.items
                #expect(await tap(shown, studio, unfinished) == nil)
                #expect(studio.published.map(\.reads) == [shown.reads])
                #expect(left.allSatisfy { was in studio.items.contains { $0.id == was.id && $0.md == was.md && $0.revision == was.revision } })
            }
        }
    }

    /// "You can finish it there" is what the app said, so a post finished there isn't posted a second time.
    @Test func aPostFinishedInStudioIsNotPostedAgain() async {
        let shown = Shown.kinds[1]
        for change: (PretendStudio) -> Void in [
            { $0.inStudio("i1") { $0.md += " finished" }; $0.publishInStudio("i1") }, { $0.publishInStudio("i1"); $0.inStudio("i1") { $0.md += " fixed" } },
            { $0.publishInStudio("i1"); $0.inStudio("i1") { $0.status = "withdrawn" } }, { $0.inStudio("i1") { $0.status = "private" } },
        ] {
            let studio = PretendStudio(), unfinished = UnfinishedPost()
            studio.fault = { $0 == "publish" ? .refused(500) : nil }
            _ = await tap(shown, studio, unfinished)
            studio.fault = { _ in nil }
            change(studio)
            let before = studio.published.count
            #expect(await tap(shown, studio, unfinished) == .alreadyPublished)
            #expect(studio.published.count == before && studio.items.count == 1)
        }
        // Published there with a photo missing: public by one change, but not the whole post.
        let studio = PretendStudio(), unfinished = UnfinishedPost()
        studio.fault = { $0 == "update" ? .refused(500) : nil }
        _ = await tap(shown, studio, unfinished)
        studio.fault = { _ in nil }
        studio.publishInStudio("i1")
        #expect(await tap(shown, studio, unfinished) == .alreadyPublished)
        #expect(studio.published.count == 1)
    }

    /// Made-up sessions: any request may fail in any way, and between taps the post may be changed, sent to another blyg,
    /// or its draft touched in Studio. What the app publishes always reads as the composer did, and never twice.
    @Test func randomFailuresAndChangesNeverPostTwiceOrAnythingNotShown() async {
        var posted = 0
        for seed in 0..<1500 {
            var random = Seeded(state: UInt64(seed) &* 0x9E3779B97F4A7C15 &+ 1)
            var shown = Shown.kinds[Int.random(in: 0..<Shown.kinds.count, using: &random)]
            let studios = [PretendStudio(), PretendStudio("https://second.example/blyg/")]
            var target = 0, everShown: Set<String> = [], byHand: Set<String> = [], hasCrashed = [false, false]
            let unfinished = UnfinishedPost()
            let trouble = Double.random(in: 0.05...0.5, using: &random)
            let faults: [PretendStudio.Fault] = [.lostRequest, .lostAnswer, .late, .refused(413), .refused(429), .refused(500), .refused(503), .actedThen(500), .actedThen(504)]
            for _ in 0..<12 {
                let studio = studios[target]
                var dice = Seeded(state: random.next())
                var crashed = false
                studio.fault = { _ in
                    guard Double.random(in: 0..<1, using: &dice) < trouble else { return nil }
                    let fault = faults.randomElement(using: &dice)
                    if fault == .actedThen(500) { crashed = true }
                    return fault
                }
                everShown.insert(shown.reads)
                let failure = await tap(shown, studio, unfinished)
                if crashed { hasCrashed[target] = true }
                let out = studio.published.filter { !byHand.contains($0.id) }.map(\.reads)
                #expect(Set(out).count == out.count, "seed \(seed): posted twice")
                #expect(studios.allSatisfy { $0.published.allSatisfy { byHand.contains($0.id) || everShown.contains($0.reads) } }, "seed \(seed): not as shown")
                if failure == nil {
                    #expect(studio.published.contains { $0.reads == shown.reads }, "seed \(seed): said posted, wasn't")
                    posted += 1
                    break
                }
                if failure == .alreadyPublished { #expect(studio.items.contains { $0.version > 0 }); break }
                // The one time it may say "draft" of a post that's out: Studio answered 500 after publishing, as before this change.
                if !Self.isUnconfirmed(failure), !hasCrashed[target] { #expect(!out.contains(shown.reads), "seed \(seed): out, and nothing said so") }
                switch Int.random(in: 0..<14, using: &random) {
                case 0: shown.text += "!"
                case 1 where !shown.files.isEmpty: shown.files[0].alt += "."
                case 2 where shown.files.count > 1: shown.files.swapAt(0, 1)
                case 3 where !shown.files.isEmpty: shown.files.removeLast()
                case 4 where !shown.files.isEmpty && shown.files[0].clip == nil: shown.files[0].size = shown.files[0].size == .small ? .full : .small
                case 5 where shown.quote != nil: shown.quote?.wordsAbove.toggle()
                case 6: target = 1 - target
                case 7: if let last = studio.items.last, last.version == 0 { studio.inStudio(last.id) { $0.md += " edited" }; byHand.insert(last.id) }
                case 8: studio.items.removeAll { $0.version == 0 }
                case 9: if let last = studio.items.last, last.version == 0 { byHand.insert(last.id); studio.publishInStudio(last.id) }
                default: break // Post again, just as it is
                }
            }
        }
        #expect(posted > 1000)
    }
}

private struct Seeded: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}
