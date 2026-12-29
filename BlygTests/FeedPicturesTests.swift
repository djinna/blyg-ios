import ImageIO
import SwiftUI
import Testing
import UIKit
import UniformTypeIdentifiers
@testable import Blyg

/// A made-up picture: red across the top quarter, blue below, see-through on its right half when asked.
func madePicture(_ width: Int, _ height: Int, as type: UTType = .jpeg, orientation: Int = 1, seeThrough: Bool = false, frames: Int = 1) -> Data {
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: (seeThrough ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast).rawValue)!
    context.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
    context.fill(CGRect(x: 0, y: height - height / 4, width: width, height: height / 4))
    if seeThrough { context.clear(CGRect(x: width / 2, y: 0, width: width, height: height)) }
    let data = NSMutableData()
    let file = CGImageDestinationCreateWithData(data, type.identifier as CFString, frames, nil)!
    for _ in 0..<frames { CGImageDestinationAddImage(file, context.makeImage()!, [kCGImagePropertyOrientation: orientation] as CFDictionary) }
    CGImageDestinationFinalize(file)
    return data as Data
}

/// The red, green, blue and alpha of one pixel, counted from the top left.
func pixel(_ image: UIImage, _ x: Int, _ y: Int) -> [Int] {
    var bytes = [UInt8](repeating: 0, count: 4)
    let picture = image.cgImage!
    let context = CGContext(data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.draw(picture, in: CGRect(x: -x, y: y + 1 - picture.height, width: picture.width, height: picture.height))
    return bytes.map(Int.init)
}

/// Answers for pictures, counting what was asked and how, and able to keep one waiting.
final class PictureServer: Fetching, @unchecked Sendable {
    struct Answer { var data = Data(), status = 200, etag: String?, cacheControl: String? }

    private let lock = NSLock()
    private var answers: [String: Answer] = [:]
    private var asked: [(url: String, headers: [String: String])] = []
    private var gates: [String: Gate] = [:]
    private var error: Error?
    private var most = 0, now = 0

    var requests: [String] { lock.withLock { asked.map(\.url) } }
    var headers: [[String: String]] { lock.withLock { asked.map(\.headers) } }
    /// The most requests under way at the same time.
    var mostAtOnce: Int { lock.withLock { most } }

    func set(_ url: String, _ answer: Answer) { lock.withLock { answers[url] = answer } }
    func set(_ url: String, _ data: Data) { set(url, Answer(data: data)) }
    /// Every request fails with this, until nil.
    func fail(with error: Error?) { lock.withLock { self.error = error } }
    func delay(_ url: String) -> Gate {
        let gate = Gate()
        lock.withLock { gates[url] = gate }
        return gate
    }

    func get(_ url: URL) async throws -> FetchResult { try await get(url, headers: [:]) }

    func get(_ url: URL, headers: [String: String]) async throws -> FetchResult {
        let gate = lock.withLock { () -> Gate? in
            asked.append((url.absoluteString, headers))
            now += 1
            most = max(most, now)
            return gates[url.absoluteString]
        }
        await gate?.wait()
        let (answer, error) = lock.withLock { now -= 1; return (answers[url.absoluteString], self.error) }
        if let error { throw error }
        guard let answer else { return FetchResult(data: Data(), finalURL: url, status: 404) }
        if let etag = answer.etag, headers["If-None-Match"] == etag {
            return FetchResult(data: Data(), finalURL: url, status: 304, cacheControl: answer.cacheControl)
        }
        return FetchResult(data: answer.data, finalURL: url, status: answer.status, etag: answer.etag, cacheControl: answer.cacheControl)
    }
}

@Suite("A feed row's picture is made at the row's size")
struct RowImageTests {
    static let fresh = PictureFreshness(FetchResult(data: Data(), finalURL: Fixtures.origin, status: 200), now: .now)

    func made(_ data: Data, width: Int = 1086) -> RowImage? { RowImage(data: data, width: width, freshness: Self.fresh) }

    @Test func aPhotoTakesTheMemoryOfItsRowNotOfTheWholePhoto() throws {
        let picture = try #require(made(madePicture(4032, 3024)))
        #expect(picture.image.cgImage?.width == 1086 && (814...815).contains(picture.image.cgImage?.height ?? 0))
        #expect(picture.cost < 4_000_000) // 48,771,072 unpacked whole
        #expect(picture.fills(1086) && !picture.fills(1087) && !picture.isWhole)
    }

    /// A row shows the top 180 points, so that much of a tall picture is kept, sharp across the whole width.
    @Test(arguments: [(1200, 1600), (1179, 12_000), (3000, 9000)]) func aTallPictureKeepsItsTopAtTheRowsFullWidth(_ width: Int, _ height: Int) throws {
        let picture = try #require(made(madePicture(width, height, as: .png)))
        let image = try #require(picture.image.cgImage)
        #expect((1086...1087).contains(image.width) && (814...816).contains(image.height))
        // The red quarter is at its top, and reaches down as far as it does in the original at that width.
        #expect(pixel(picture.image, 500, 2)[0] > 200)
        let red = min(1, Double(height) / 4 / (Double(width) * 0.75))
        #expect(pixel(picture.image, 500, Int(Double(image.height) * red * 0.95))[0] > 200)
        if red < 1 { #expect(pixel(picture.image, 500, Int(Double(image.height) * red * 1.05))[2] > 200) }
    }

    @Test func aNarrowPictureKeepsEveryPixelItHasAcross() throws {
        let picture = try #require(made(madePicture(120, 1600, as: .png)))
        #expect(picture.image.cgImage?.width == 120 && picture.isWhole && picture.fills(5000))
    }

    @Test func aWidePictureKeepsItsShape() throws {
        let image = try #require(made(madePicture(6000, 700))?.image.cgImage)
        #expect(image.width == 1086 && (126...127).contains(image.height))
    }

    /// Turned by its EXIF orientation: 6 is a phone held upright, 3 upside down.
    @Test func aPhotoTakenSidewaysStandsUpright() throws {
        let turned = try #require(made(madePicture(1600, 1200, orientation: 6)))
        #expect((1086...1087).contains(turned.image.cgImage?.width ?? 0) && (814...816).contains(turned.image.cgImage?.height ?? 0))
        #expect(pixel(turned.image, 1070, 400)[0] > 200 && pixel(turned.image, 20, 400)[2] > 200) // its top is now on the right
        let over = try #require(made(madePicture(1600, 1200, orientation: 3)))
        #expect(pixel(over.image, 500, 5)[2] > 200 && pixel(over.image, 500, 805)[0] > 200)
    }

    @Test(arguments: [UTType.heic, .png, .gif, .jpeg]) func eachFormatStillShows(_ type: UTType) throws {
        let picture = try #require(made(madePicture(1600, 1200, as: type, frames: type == .gif ? 2 : 1)))
        #expect(picture.image.cgImage?.width == 1086)
        #expect(pixel(picture.image, 500, 5)[0] > 200 && pixel(picture.image, 500, 700)[2] > 200)
    }

    /// The same as `AsyncImage`, which shows its placeholder for these.
    @Test func whatIsntAPictureHereIsNone() {
        #expect(made(Data("<svg xmlns='http://www.w3.org/2000/svg' width='40' height='30'><rect width='40' height='30' fill='red'/></svg>".utf8)) == nil)
        #expect(made(Data("<!doctype html><p>Not found</p>".utf8)) == nil)
        #expect(made(Data()) == nil)
        #expect(made(madePicture(400, 300).prefix(40)) == nil)
    }

    /// One that says it's larger than any phone's photo isn't unpacked to find out. The same file with its true size is.
    @Test func aPictureWithTooManyPixelsIsntUnpacked() throws {
        func claiming(_ width: Int, _ height: Int) throws -> Data {
            var gif = madePicture(400, 300, as: .gif)
            let size = [UInt8(400 & 255), 1, UInt8(300 & 255), 1], claimed = [width & 255, width >> 8, height & 255, height >> 8].map(UInt8.init)
            for place in gif.ranges(of: size).reversed() { gif.replaceSubrange(place, with: claimed) }
            return gif
        }
        #expect(try made(claiming(400, 300)) != nil)
        #expect(try made(claiming(12_100, 10_000)) == nil)
        #expect(RowImage.mostPixels >= 12_000 * 9000) // a phone's 108 MP photo still shows
    }

    /// What's kept packed comes back the same size and very nearly the same colors, see-through parts included.
    @Test(arguments: [(1600, 1200, false), (1600, 1200, true), (1179, 12_000, false), (120, 1600, false), (6000, 700, false)])
    func aPackedPictureComesBackAsItWas(_ width: Int, _ height: Int, _ seeThrough: Bool) async throws {
        let picture = try #require(made(madePicture(width, height, as: .png, seeThrough: seeThrough)))
        let packed = try #require(PackedRowImage(picture)), again = try #require(await packed.unpacked())
        #expect(again.image.size == picture.image.size && again.isWhole == picture.isWhole && again.width == picture.width)
        #expect(again.freshness == picture.freshness && packed.data.count < picture.cost / 4)
        for (x, y) in [(5, 5), (60, 40), (Int(picture.image.size.width) - 5, Int(picture.image.size.height) - 5)] {
            #expect(zip(pixel(picture.image, x, y), pixel(again.image, x, y)).allSatisfy { abs($0 - $1) < 12 })
        }
    }

    /// An hour at most, however long the server says; and asked each time, as `AsyncImage` asks, where it says nothing.
    @Test(arguments: [
        ("public, max-age=31536000, immutable", 3600), ("max-age=600", 600), ("Max-Age=60, public", 60), ("max-age=0", 0), ("max-age=-5", 0),
        ("no-cache", 0), ("private, no-store, max-age=600", 0), ("max-age=soon", 0), ("s-maxage=600", 0), (nil, 0), ("public", 0),
    ] as [(String?, Double)]) func aPictureIsAskedAboutAgainWhenTheServerSaysAndWithinTheHour(_ header: String?, _ seconds: Double) {
        let now = Date(timeIntervalSince1970: 1_798_000_000)
        #expect(PictureFreshness(FetchResult(data: Data(), finalURL: Fixtures.origin, status: 200, cacheControl: header), now: now).until == now + seconds)
    }
}

@MainActor @Suite("The feed's pictures are downloaded once and kept small")
struct PictureLoaderTests {
    static let a = "https://sample.example/a.jpg", url = URL(string: a)!
    static let photo = madePicture(1600, 1200)

    let server = PictureServer()
    let clock = Clock()
    /// Its own, as the suites run side by side and a warning empties every loader that hears it.
    let warnings = NotificationCenter()

    final class Clock {
        var now = Date(timeIntervalSince1970: 1_798_000_000)
        var waits = 0
    }

    init() { server.set(Self.a, .init(data: Self.photo, cacheControl: "max-age=3600")) }

    /// A loader whose waits pass at once, on a clock of the test's own.
    func loader(mostReady: Int = 16 << 20, mostPacked: Int = 32 << 20) -> PictureLoader {
        let loader = PictureLoader(fetcher: server, mostReady: mostReady, mostPacked: mostPacked, warnings: warnings)
        loader.now = { [clock] in clock.now }
        loader.pause = { [clock] in clock.waits += 1; clock.now += 3 }
        return loader
    }

    @discardableResult
    func load(_ loader: PictureLoader, _ url: String = a, width: Int = 1086) async -> [RowImage] {
        var shown: [RowImage] = []
        await loader.load(URL(string: url)!, width: width) { shown.append($0) }
        return shown
    }

    // MARK: Once

    /// Far more rows than are kept ready to draw: the rest come back from their packed copies.
    @Test func scrollingBackDownloadsNothing() async {
        let loader = loader(mostReady: 8 << 20)
        let urls = (0..<20).map { "https://sample.example/\($0).jpg" }
        for url in urls { server.set(url, .init(data: Self.photo, cacheControl: "max-age=3600")) }
        for url in urls { #expect(await load(loader, url).count == 1) }
        let ready = urls.compactMap { loader.inMemory(URL(string: $0)!)?.cost }
        #expect(!ready.isEmpty && ready.reduce(0, +) <= 8 << 20)
        for url in urls.reversed() { #expect(await load(loader, url).map { $0.image.cgImage?.width } == [1086]) }
        #expect(server.requests == urls)
    }

    @Test func aMemoryWarningEmptiesItAndTheRowsDownloadAgain() async {
        let loader = loader()
        await load(loader)
        warnings.post(name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
        #expect(loader.inMemory(Self.url) == nil)
        #expect(await load(loader).count == 1)
        #expect(server.requests.count == 2)
    }

    @Test func packedPicturesTakeNoMoreThanTheirLimit() async {
        let loader = loader(mostReady: 1, mostPacked: 1)
        await load(loader)
        #expect(await load(loader).count == 1)
        #expect(server.requests.count == 2)
    }

    @Test func twoRowsWithOnePictureShareItsDownload() async {
        let loader = loader(), gate = server.delay(Self.a)
        async let one = load(loader)
        async let two = load(loader)
        await until { gate.wasReached }
        gate.release()
        #expect(await one.count == 1)
        #expect(await two.count == 1)
        #expect(server.requests.count == 1)
    }

    @Test func aRowThatLeavesDoesntWasteItsDownload() async {
        let loader = loader(), gate = server.delay(Self.a)
        let row = Task { await load(loader) }
        await until { gate.wasReached }
        row.cancel()
        #expect(await row.value.isEmpty) // it returns without waiting for the server
        gate.release()
        await until { loader.inMemory(Self.url) != nil }
        #expect(await load(loader).count == 1)
        #expect(server.requests.count == 1)
    }

    /// A server that never answers holds every place, and its rows have scrolled away: the rows on screen still get theirs.
    @Test func rowsThatLeftDontHoldUpTheRowsOnScreen() async {
        let loader = loader()
        let names = (0..<PictureLoader.mostAtOnce).map { "https://slow.example/\($0).jpg" }, gates = names.map { server.delay($0) }
        let left = names.map { name in Task { await load(loader, name) } }
        await until { gates.allSatisfy(\.wasReached) }
        // All of them still on screen: one more waits its turn, and goes if its row does.
        let waiting = Task { await load(loader, "https://sample.example/waiting.jpg") }
        for _ in 0..<50 { await Task.yield() }
        waiting.cancel()
        #expect(await waiting.value.isEmpty)
        for row in left { row.cancel() }
        for row in left { #expect(await row.value.isEmpty) }
        var shown = 0
        let onScreen = Task { shown = await load(loader).count }
        await until { shown == 1 }
        for gate in gates { gate.release() }
        await onScreen.value
        #expect(server.requests.count == names.count + 1 && !server.requests.contains("https://sample.example/waiting.jpg"))
    }

    // MARK: The right picture

    /// Rows appear, leave, turn into other posts' rows and change width at random, over a server that's slow, cut off or in
    /// trouble at random. A row is only ever shown pictures of its own address, and one that stays ends up with the newest.
    @Test(arguments: 1...12) func aRowNeverShowsAnotherRowsPicture(_ seed: UInt64) async {
        var dice = Dice(state: seed)
        let loader = loader(mostReady: 6 << 20, mostPacked: 400_000)
        // Told apart by their shape: the nth is 400 by 100 + 20n.
        let urls = (0..<10).map { "https://sample.example/\($0).jpg" }
        func height(_ n: Int) -> Int { 100 + 20 * n }
        for (n, url) in urls.enumerated() { server.set(url, .init(data: madePicture(400, height(n)), etag: "\(n)", cacheControl: n % 2 == 0 ? "max-age=60" : nil)) }
        var rows: [Task<Void, Never>] = [], wrong = 0
        for _ in 0..<150 {
            let n = Int.random(in: 0..<urls.count, using: &dice), width = [300, 400, 1086].randomElement(using: &dice)!
            rows.append(Task { await loader.load(URL(string: urls[n])!, width: width) { shown in
                let size = shown.image.size
                if abs(size.height / size.width - Double(height(n)) / 400) > 0.02 { wrong += 1 }
            } })
            switch Int.random(in: 0..<8, using: &dice) {
            case 0: rows.randomElement(using: &dice)?.cancel()
            case 1: server.fail(with: URLError(.networkConnectionLost))
            case 2, 3: server.fail(with: nil)
            case 4: clock.now += 61
            case 5: warnings.post(name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
            case 6: try? await Task.sleep(for: .milliseconds(1))
            default: await Task.yield()
            }
        }
        server.fail(with: nil)
        for row in rows { await row.value }
        #expect(wrong == 0)
        for (n, url) in urls.enumerated() { #expect(await load(loader, url).last?.image.size.height == CGFloat(height(n))) }
    }

    struct Dice: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var x = state
            x = (x ^ (x >> 30)) &* 0xBF58_476D_1CE4_E5B9
            x = (x ^ (x >> 27)) &* 0x94D0_49BB_1331_11EB
            return x ^ (x >> 31)
        }
    }

    // MARK: Widths

    @Test func aWiderRowGetsASharperPictureAndANarrowerOneNeedsNone() async {
        server.set(Self.a, .init(data: madePicture(4000, 3000), cacheControl: "max-age=3600"))
        let loader = loader()
        await load(loader)
        let turned = await load(loader, width: 2370)
        #expect(turned.map(\.width) == [1086, 2370]) // what's kept shows meanwhile
        #expect(turned.last?.image.cgImage?.width == 2370)
        #expect(await load(loader).count == 1)
        #expect(server.requests.count == 2)
    }

    /// The phone is turned while the picture is on its way for the narrower row.
    @Test func aRowThatGrowsMeanwhileStillEndsUpSharp() async {
        server.set(Self.a, .init(data: madePicture(4000, 3000), cacheControl: "max-age=3600"))
        let loader = loader(), gate = server.delay(Self.a)
        let before = Task { await load(loader) }
        await until { gate.wasReached }
        before.cancel()
        let after = Task { await load(loader, width: 2370) }
        for _ in 0..<50 { await Task.yield() }
        gate.release()
        #expect(await after.value.last?.width == 2370)
        #expect(server.requests.count == 1 && clock.waits == 0)
    }

    /// The same, but the server was only being asked whether the narrow one is still good.
    @Test func aRowThatGrowsWhileItsPictureIsCheckedStillEndsUpSharp() async {
        server.set(Self.a, .init(data: madePicture(4000, 3000), etag: "1"))
        let loader = loader()
        await load(loader)
        let gate = server.delay(Self.a)
        let before = Task { await load(loader) }
        await until { gate.wasReached }
        let after = Task { await load(loader, width: 2370) }
        for _ in 0..<50 { await Task.yield() }
        gate.release()
        #expect(await after.value.last?.width == 2370)
        _ = await before.value
        #expect(server.headers == [[:], ["If-None-Match": "1"], [:]] && clock.waits == 0)
    }

    /// The view itself: it asks for its own width in pixels, and again when the phone is turned or unfolded.
    @Test func aRowAsksForItsOwnWidthAgainWhenThePhoneIsTurned() async throws {
        server.set(Self.a, .init(data: madePicture(4000, 3000), cacheControl: "max-age=3600"))
        let loader = loader()
        let window = try Self.window(RowPicture(url: Self.url, loader: loader), width: 362)
        defer { window.isHidden = true }
        let scale = window.traitCollection.displayScale
        await until { loader.inMemory(Self.url)?.width == Int(362 * scale) }
        window.frame.size.width = 700
        await until { loader.inMemory(Self.url)?.width == Int(700 * scale) }
        #expect(loader.inMemory(Self.url)?.image.cgImage?.width == Int(700 * scale))
        #expect(server.requests.count == 2)
    }

    @Observable final class Post { var url: URL; init(url: URL) { self.url = url } }
    struct ReusedRow: View {
        let post: Post, loader: PictureLoader
        var body: some View { VStack(spacing: 0) { RowPicture(url: post.url, loader: loader); Spacer(minLength: 0) } }
    }

    /// The list uses a row again for another post. The last one's picture is gone at once, and an answer that comes late for it
    /// changes nothing.
    @Test func aRowUsedForAnotherPostNeverShowsTheLastOnesPicture() async throws {
        let loader = loader(), b = "https://sample.example/b.jpg", late = "https://sample.example/late.jpg"
        server.set(b, madePicture(1600, 1200, orientation: 3)) // blue at the top, where the first is red
        server.set(late, Self.photo)
        let gate = server.delay(b), lateGate = server.delay(late)
        let post = Post(url: Self.url)
        let window = try Self.window(ReusedRow(post: post, loader: loader), width: 300)
        defer { window.isHidden = true }
        func top() -> [Int] { pixel(RowLookTests.draw(window), 20, 5) }
        func isRed(_ color: [Int]) -> Bool { color[0] > 200 && color[2] < 60 }
        func isBlue(_ color: [Int]) -> Bool { color[2] > 200 && color[0] < 60 }
        await until { isRed(top()) }
        post.url = URL(string: late)!
        await until { lateGate.wasReached }
        #expect(!isRed(top()) && !isBlue(top()))
        post.url = URL(string: b)!
        await until { gate.wasReached }
        #expect(!isRed(top()) && !isBlue(top()))
        gate.release()
        await until { isBlue(top()) }
        lateGate.release()
        await until { loader.inMemory(URL(string: late)!) != nil }
        for _ in 0..<10 { try await Task.sleep(for: .milliseconds(5)); #expect(isBlue(top())) }
    }

    static func window(_ view: some View, width: CGFloat) throws -> UIWindow {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: width, height: 400)
        window.rootViewController = UIHostingController(rootView: view.ignoresSafeArea())
        window.isHidden = false
        return window
    }

    // MARK: Failures

    @Test func aFailedPictureIsAskedForOnceMoreAndAgainEachTimeItsRowComesBack() async {
        let loader = loader()
        server.fail(with: URLError(.networkConnectionLost))
        #expect(await load(loader).isEmpty)
        #expect(server.requests.count == 2 && clock.waits == 1)
        for _ in 0..<5 { await load(loader) }
        #expect(server.requests.count == 12)
        server.fail(with: nil)
        #expect(await load(loader).count == 1) // at once, however often it failed
        #expect(server.requests.count == 13 && clock.waits == 6)
    }

    @Test func aServerInTroubleIsAskedOnceMoreAndOneThatSaysNoIsnt() async {
        let loader = loader()
        for (status, requests) in [(503, 2), (404, 1), (403, 1), (429, 1)] {
            server.set(Self.a, .init(status: status))
            let before = server.requests.count
            #expect(await load(loader).isEmpty)
            #expect(server.requests.count == before + requests, "\(status)")
        }
    }

    /// A Wi-Fi sign-in page in place of the picture, say: nothing to show, and nothing remembered against the picture.
    @Test(arguments: [FetchError.tooLarge as Error?, nil]) func whatIsntAPictureIsAskedForAgainOnlyWhenTheRowComesBack(_ error: Error?) async {
        let loader = loader()
        server.set(Self.a, Data("<p>Sign in</p>".utf8))
        server.fail(with: error)
        #expect(await load(loader).isEmpty)
        #expect(server.requests.count == 1 && clock.waits == 0)
        server.fail(with: nil)
        server.set(Self.a, Self.photo)
        #expect(await load(loader).count == 1)
    }

    @Test func aRowThatLeavesWhileItWaitsDoesntAskAgain() async {
        let loader = loader()
        server.fail(with: URLError(.networkConnectionLost))
        var row: Task<[RowImage], Never>?
        loader.pause = { row?.cancel() }
        row = Task { await load(loader) }
        _ = await row?.value
        #expect(server.requests.count == 1)
    }

    // MARK: The server's own copy

    /// Where the server doesn't say how long, a picture replaced at its address shows as soon as its row comes back.
    @Test func aPictureReplacedAtItsAddressShowsWhenItsRowComesBack() async {
        server.set(Self.a, .init(data: Self.photo, etag: "1"))
        let loader = loader()
        await load(loader)
        #expect(await load(loader).count == 2) // the kept one at once, then the server's word that it's the same
        #expect(server.headers.last == ["If-None-Match": "1"])
        server.set(Self.a, .init(data: madePicture(800, 200), etag: "2"))
        let replaced = await load(loader)
        #expect(replaced.count == 2 && replaced[0].image.size.height > 800 && replaced[1].image.size.height == 200)
        #expect(await load(loader).first?.image.size.height == 200)
    }

    /// Kept packed or ready, it's asked about again after an hour, and "not changed" is good for as long again.
    @Test(arguments: [1, 16 << 20]) func aPictureTheServerSaysToKeepIsAskedAboutAfterAnHour(_ mostReady: Int) async {
        server.set(Self.a, .init(data: Self.photo, etag: "1", cacheControl: "public, max-age=31536000, immutable"))
        let loader = loader(mostReady: mostReady)
        await load(loader)
        for requests in 2...4 {
            clock.now += 3590
            await load(loader)
            #expect(server.requests.count == requests - 1)
            clock.now += 20
            #expect(await load(loader).count == 2)
            #expect(server.requests.count == requests)
        }
        #expect(server.headers.dropFirst().allSatisfy { $0 == ["If-None-Match": "1"] })
    }

    @Test func aPictureThatCantBeCheckedStaysAndOneTakenDownGoes() async {
        server.set(Self.a, Self.photo)
        let loader = loader()
        await load(loader)
        server.fail(with: URLError(.timedOut))
        #expect(await load(loader).count == 1)
        #expect(server.requests.count == 2) // once, not twice
        server.fail(with: nil)
        server.set(Self.a, .init(status: 410))
        await load(loader)
        #expect(await load(loader).isEmpty && loader.inMemory(Self.url) == nil)
    }

    // MARK: Nothing on disk

    /// No cache of the system's own, no cookies, and it waits as long for an answer as `AsyncImage` does.
    @Test func thePicturesConnectionLeavesNothingOnDisk() {
        let config = PictureLoader.configuration(), usual = URLSessionConfiguration.default
        #expect(config.urlCache == nil && !config.httpShouldSetCookies)
        #expect(config.httpCookieStorage != HTTPCookieStorage.shared && config.urlCredentialStorage != URLCredentialStorage.shared)
        #expect(config.timeoutIntervalForRequest == usual.timeoutIntervalForRequest && config.timeoutIntervalForResource == usual.timeoutIntervalForResource)
    }

    @Test func aPictureWrittenOutInThePostShowsWithoutARequest() async {
        let loader = loader()
        #expect(await load(loader, "data:image/jpeg;base64,\(madePicture(80, 60).base64EncodedString())").count == 1)
        #expect(await load(loader, "file:///etc/hosts").isEmpty)
        #expect(server.requests.isEmpty)
    }
}

/// `main`'s row as it was, next to the new one: the same height and the same picture in it, for each kind of picture and width.
@MainActor @Suite("A row looks as it did with AsyncImage")
struct RowLookTests {
    struct Before: View {
        let url: URL
        @Environment(\.theme) private var theme
        var body: some View {
            AsyncImage(url: url) { phase in
                if let picture = phase.image {
                    picture.resizable().scaledToFill()
                } else {
                    theme.sunk.frame(height: 180)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: 180, alignment: .top)
        }
    }

    static let pictures: [(name: String, data: Data)] = [
        ("photo", madePicture(1600, 1200)), ("sideways", madePicture(1600, 1200, orientation: 6)), ("mirrored", madePicture(1600, 1200, orientation: 2)),
        ("upside down", madePicture(1200, 1600, orientation: 3)), ("heic", madePicture(1600, 1200, as: .heic)), ("gif", madePicture(900, 500, as: .gif, frames: 3)),
        ("see-through", madePicture(1600, 1200, as: .png, seeThrough: true)), ("tiny", madePicture(3, 2, as: .png)), ("one pixel", madePicture(1, 1, as: .png)),
        ("very tall", madePicture(1179, 9000, as: .png)), ("very wide", madePicture(6000, 200)), ("a line", madePicture(2, 3000, as: .png)),
    ]
    static let notPictures: [(name: String, data: Data)] = [
        ("a page", Data("<p>Not found</p>".utf8)),
        ("svg", Data("<svg xmlns='http://www.w3.org/2000/svg' width='40' height='30'><rect width='40' height='30'/></svg>".utf8)),
    ]

    /// The row's height as each view last had it, `main`'s first.
    final class Heights { var rows: [[CGFloat]] = [] }

    @Test(arguments: [320, 700] as [CGFloat]) func itLooksTheSame(_ width: CGFloat) async throws {
        let all = Self.pictures + Self.notPictures, heights = Heights(), room: CGFloat = 200
        heights.rows = all.map { _ in [0, 0] }
        let urls = all.map { URL(string: "data:application/octet-stream;base64,\($0.data.base64EncodedString())")! }
        let loader = PictureLoader(fetcher: PictureServer())
        func measured(_ view: some View, _ n: Int, _ side: Int) -> some View {
            view.clipped().onGeometryChange(for: CGFloat.self) { $0.size.height } action: { heights.rows[n][side] = $0 }
                .fixedSize(horizontal: false, vertical: true) // as tall as it likes, as in a list
                .frame(width: width, height: room, alignment: .top)
        }
        let page = VStack(spacing: 0) {
            ForEach(all.indices, id: \.self) { n in
                HStack(spacing: 0) { measured(Before(url: urls[n]), n, 0); measured(RowPicture(url: urls[n], loader: loader), n, 1) }
            }
        }.background(.white)
        let window = try PictureLoaderTests.window(page, width: width * 2)
        window.frame.size.height = room * CGFloat(all.count)
        defer { window.isHidden = true }

        // Every picture is there once its row's corner is no longer the pale placeholder: each is red or blue.
        var image = Self.draw(window)
        func hasArrived(_ n: Int, _ side: Int) -> Bool {
            let corner = pixel(image, Int(width) * side + 10, Int(room) * n + 3)
            return corner[0...2].max()! - corner[0...2].min()! > 150
        }
        let deadline = ContinuousClock.now + .seconds(30)
        while ContinuousClock.now < deadline, !Self.pictures.indices.allSatisfy({ hasArrived($0, 0) && hasArrived($0, 1) }) {
            try await Task.sleep(for: .milliseconds(100))
            image = Self.draw(window)
        }
        for (n, picture) in all.enumerated() {
            let isPicture = n < Self.pictures.count
            #expect(hasArrived(n, 0) == isPicture && hasArrived(n, 1) == isPicture, "\(picture.name)")
            #expect(abs(heights.rows[n][0] - heights.rows[n][1]) <= 0.5, "\(picture.name): \(heights.rows[n])")
            for x in [10, Int(width) / 2 - 7, Int(width) - 10] {
                for y in [3, 20, 52, 75, 110, 150, 174, 190] { // clear of the line between red and blue
                    let was = pixel(image, x, Int(room) * n + y), now = pixel(image, Int(width) + x, Int(room) * n + y)
                    #expect(zip(was, now).allSatisfy { abs($0 - $1) <= 24 }, "\(picture.name) at \(x), \(y): \(was) and \(now)")
                }
            }
        }
    }

    static func draw(_ window: UIWindow) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { window.layer.render(in: $0.cgContext) }
    }
}
