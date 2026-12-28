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

/// A folder of its own for one test's pictures.
final class PictureFolder {
    let url = FileManager.default.temporaryDirectory.appending(path: "blyg pictures \(UUID().uuidString)")
    deinit { try? FileManager.default.removeItem(at: url) }

    var files: [URL] {
        (FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey])?.allObjects as? [URL] ?? [])
            .filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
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

    @Test func aPictureWithTooManyPixelsIsntUnpacked() {
        let gray = CGContext(data: nil, width: 7200, height: 7200, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)!
        #expect(made(UIImage(cgImage: gray.makeImage()!).pngData()!) == nil)
        #expect(RowImage.mostPixels(UTType.heic.identifier) >= 8064 * 6048) // a phone's 48 MP photo still shows
        #expect(RowImage.mostPixels(UTType.jpeg.identifier) >= 12_000 * 9000)
    }

    @Test func aSavedCopyKeepsWhatIsSeeThrough() throws {
        let picture = try #require(made(madePicture(1600, 1200, as: .png, seeThrough: true)))
        let file = try #require(picture.encoded)
        let again = try #require(made(file))
        #expect(pixel(again.image, 1000, 400)[3] == 0 && pixel(again.image, 100, 400)[3] == 255)
    }

    @Test(arguments: [
        ("public, max-age=31536000, immutable", 30 * 86_400.0), ("max-age=7200", 7200), ("max-age=60", 3600), ("no-cache", 3600), (nil, 86_400), ("public", 86_400),
    ] as [(String?, Double)]) func aPictureIsAskedAboutAgainWhenTheServerSaysWithinReason(_ header: String?, _ seconds: Double) {
        let now = Date(timeIntervalSince1970: 1_798_000_000)
        #expect(PictureFreshness(FetchResult(data: Data(), finalURL: Fixtures.origin, status: 200, cacheControl: header), now: now).until == now + seconds)
    }
}

@MainActor @Suite("The feed's pictures are downloaded once and kept small")
struct PictureLoaderTests {
    static let a = "https://sample.example/a.jpg"
    static let place = PicturePlace.blyg(Fixtures.origin)
    static let photo = madePicture(1600, 1200)

    let server = PictureServer()
    let folder = PictureFolder()
    let clock = Clock()
    /// Its own, as the suites run side by side and a warning empties every loader that hears it.
    let warnings = NotificationCenter()

    final class Clock {
        var now = Date(timeIntervalSince1970: 1_798_000_000)
        var waits: [Double] = []
    }

    init() { server.set(Self.a, Self.photo) }

    /// A loader whose waits pass at once, on a clock of the test's own.
    func loader(mostInMemory: Int = 48 << 20) -> PictureLoader {
        let loader = PictureLoader(fetcher: server, directory: folder.url, mostInMemory: mostInMemory, warnings: warnings)
        loader.now = { [clock] in clock.now }
        loader.pause = { [clock] seconds in clock.waits.append(seconds); clock.now += seconds }
        return loader
    }

    @discardableResult
    func load(_ loader: PictureLoader, _ url: String = a, width: Int = 1086, keeping: PictureKeeping = .saved(place)) async -> [RowImage] {
        var shown: [RowImage] = []
        await loader.load(URL(string: url)!, width: width, keeping: keeping) { shown.append($0) }
        return shown
    }

    func warnOfMemory() { warnings.post(name: UIApplication.didReceiveMemoryWarningNotification, object: nil) }

    // MARK: Once

    @Test func scrollingBackDownloadsNothing() async {
        let loader = loader()
        #expect(await load(loader).count == 1)
        #expect(await load(loader).count == 1)
        await loader.written()
        warnOfMemory()
        #expect(loader.inMemory(URL(string: Self.a)!) == nil)
        #expect(await load(loader).first?.image.cgImage?.width == 1086) // from disk
        #expect(await load(self.loader()).count == 1) // the next launch
        #expect(server.requests == [Self.a])
        #expect(folder.files.count == 1)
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
        await until { loader.inMemory(URL(string: Self.a)!) != nil }
        await loader.written()
        #expect(folder.files.count == 1)
        #expect(await load(loader).count == 1)
        #expect(server.requests.count == 1)
    }

    /// Of the rows waiting for a place in line, the last to appear is on screen: it goes first. One that left is dropped.
    @Test func theRowsOnScreenComeFirst() async {
        let loader = loader()
        let gates = (0..<4).map { server.delay("https://sample.example/busy\($0).jpg") }
        let busy = (0..<4).map { n in Task { await load(loader, "https://sample.example/busy\(n).jpg") } }
        await until { gates.allSatisfy(\.wasReached) }
        let names = ["left", "first", "second"].map { "https://sample.example/\($0).jpg" }
        for name in names { server.set(name, Self.photo) }
        var rows: [Task<[RowImage], Never>] = []
        for name in names {
            rows.append(Task { await load(loader, name) })
            for _ in 0..<20 { await Task.yield() } // each gets in line before the next
            try? await Task.sleep(for: .milliseconds(20))
        }
        rows[0].cancel()
        #expect(await rows[0].value.isEmpty)
        #expect(server.requests.count == 4) // no more than four at once from one server
        gates[0].release()
        #expect(await rows[2].value.count == 1)
        #expect(await rows[1].value.count == 1)
        #expect(Array(server.requests.dropFirst(4).prefix(2)) == [names[2], names[1]])
        #expect(!server.requests.contains(names[0]))
        for gate in gates { gate.release() }
        for row in busy { _ = await row.value }
        #expect(server.mostAtOnce == 4)
    }

    // MARK: Widths

    @Test func aWiderRowGetsASharperPictureAndANarrowerOneNeedsNone() async {
        server.set(Self.a, madePicture(4000, 3000))
        let loader = loader()
        await load(loader)
        let turned = await load(loader, width: 2370)
        #expect(turned.map(\.width) == [1086, 2370]) // what's kept shows meanwhile
        #expect(turned.last?.image.cgImage?.width == 2370)
        #expect(await load(loader).count == 1)
        await loader.written()
        warnOfMemory()
        #expect(await load(loader).first?.image.cgImage?.width == 1086) // made smaller from the wider copy
        warnOfMemory()
        #expect(await load(loader, width: 2370).count == 1)
        #expect(server.requests.count == 2)
    }

    /// The view itself: it asks for its own width in pixels, and again when the phone is turned or unfolded.
    @Test func aRowAsksForItsOwnWidthAgainWhenThePhoneIsTurned() async throws {
        server.set(Self.a, madePicture(4000, 3000))
        let loader = loader(), url = try #require(URL(string: Self.a))
        let model = LibraryModel(store: nil, fetcher: FakeFetcher.sample(), pictures: loader)
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 362, height: 400)
        window.rootViewController = UIHostingController(rootView: RowPicture(url: url, keeping: .saved(Self.place)).ignoresSafeArea().environment(model))
        window.isHidden = false
        defer { window.isHidden = true }
        let scale = window.traitCollection.displayScale
        await until { loader.inMemory(url)?.width == Int(362 * scale) }
        window.frame.size.width = 700
        await until { loader.inMemory(url)?.width == Int(700 * scale) }
        #expect(loader.inMemory(url)?.image.cgImage?.width == Int(700 * scale))
        #expect(server.requests.count == 2)
    }

    // MARK: Failures

    @Test func aFailedPictureIsAskedForOnceMoreAndAgainWhenItsRowComesBack() async {
        let loader = loader()
        server.fail(with: URLError(.networkConnectionLost))
        #expect(await load(loader).isEmpty)
        #expect(server.requests.count == 2 && clock.waits == [3])
        server.fail(with: nil)
        #expect(await load(loader).count == 1)
        #expect(server.requests.count == 3 && clock.waits == [3, 6])
    }

    @Test func aRowThatLeavesWhileItWaitsDoesntAskAgain() async {
        let loader = loader()
        server.fail(with: URLError(.networkConnectionLost))
        var row: Task<[RowImage], Never>?
        loader.pause = { _ in row?.cancel() }
        row = Task { await load(loader) }
        _ = await row?.value
        #expect(server.requests.count == 1)
    }

    @Test func aDeadServerIsAskedLessAndLess() async {
        let loader = loader()
        server.fail(with: URLError(.cannotConnectToHost))
        for _ in 0..<100 { await load(loader) } // scrolled past again and again, on a clock that stands still but for the waits
        #expect(server.requests.count < 8)
        clock.now += 61
        await load(loader)
        #expect(server.requests.count < 9)
        #expect(clock.waits.allSatisfy { $0 <= PictureLoader.longestWait })
    }

    @Test func beingOfflineDoesntMakeTheWaitGrow() async {
        let loader = loader()
        server.fail(with: URLError(.notConnectedToInternet))
        for _ in 0..<10 { await load(loader) }
        #expect(Set(clock.waits) == [3])
    }

    @Test(arguments: [FetchError.tooLarge as Error?, nil]) func whatCantBeShownIsntDownloadedAgain(_ error: Error?) async {
        let loader = loader()
        server.set(Self.a, Data("not a picture".utf8))
        server.fail(with: error)
        for _ in 0..<3 { #expect(await load(loader).isEmpty) }
        #expect(server.requests.count == 1 && clock.waits.isEmpty)
        #expect(folder.files.isEmpty)
    }

    @Test func aDownloadStopsAtItsLimit() { #expect(PictureLoader.fetcher().limit == 32 * 1024 * 1024) }

    // MARK: The server's own copy

    @Test func aPictureReplacedAtItsAddressIsNoticed() async {
        server.set(Self.a, .init(data: Self.photo, etag: "1", cacheControl: "max-age=7200"))
        let loader = loader()
        await load(loader)
        clock.now += 7100
        await load(loader)
        #expect(server.requests.count == 1)
        clock.now += 200
        #expect(await load(loader).count == 2) // the kept one at once, then the server's word that it's the same
        #expect(server.headers.last == ["If-None-Match": "1"])
        await loader.written()
        #expect(await load(self.loader()).count == 1) // that word is saved too
        #expect(server.requests.count == 2)
        clock.now += 7300
        server.set(Self.a, .init(data: madePicture(800, 200), etag: "2"))
        let replaced = await load(loader)
        #expect(replaced.count == 2 && replaced[0].image.cgImage!.height > 800 && replaced[1].image.cgImage!.height == 200)
        await loader.written()
        #expect(await load(self.loader()).first?.image.cgImage?.height == 200)
    }

    @Test func aPictureThatCantBeCheckedStaysAndOneTakenDownGoes() async {
        let loader = loader()
        await load(loader)
        await loader.written()
        clock.now += 90_000
        server.fail(with: URLError(.timedOut))
        #expect(await load(loader).count == 1)
        #expect(server.requests.count == 2) // once, not twice
        server.fail(with: nil)
        server.set(Self.a, .init(status: 410))
        clock.now += 90_000
        #expect(await load(loader).count == 1)
        await loader.written()
        #expect(folder.files.isEmpty && loader.inMemory(URL(string: Self.a)!) == nil)
    }

    // MARK: Memory and disk

    @Test func memoryHoldsNoMoreThanItsLimit() async {
        let loader = loader(mostInMemory: 10 << 20)
        let urls = (0..<20).map { "https://sample.example/\($0).jpg" }
        for url in urls {
            server.set(url, Self.photo)
            await load(loader, url)
        }
        let held = urls.compactMap { loader.inMemory(URL(string: $0)!)?.cost }
        #expect(!held.isEmpty && held.reduce(0, +) <= 10 << 20)
    }

    @Test func diskHoldsNoMoreThanItsLimitAndTheLongestUnusedGo() async throws {
        let picture = try #require(RowImage(data: Self.photo, width: 1086, freshness: RowImageTests.fresh))
        let size = try #require(picture.encoded).count + 500 // with what's kept beside it
        let files = PictureFiles(folder: folder.url, mostBytes: size * 10)
        let urls = (0..<10).map { URL(string: "https://sample.example/\($0).jpg")! }
        for url in urls { await files.write(picture, for: url, in: Self.place) }
        #expect(await files.read(urls[0], in: Self.place) != nil)
        for n in 10..<14 { await files.write(picture, for: URL(string: "https://sample.example/\(n).jpg")!, in: Self.place) }
        let bytes = try folder.files.reduce(0) { $0 + (try $1.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) }
        #expect(bytes <= size * 10 && folder.files.count >= 6)
        #expect(await files.read(urls[0], in: Self.place) != nil) // shown since the others
        #expect(await files.read(urls[1], in: Self.place) == nil)
    }

    @Test func aPictureNobodyHasSeenForAMonthGoesAtLaunch() async throws {
        let files = PictureFiles(folder: folder.url)
        let picture = try #require(RowImage(data: Self.photo, width: 1086, freshness: RowImageTests.fresh))
        await files.write(picture, for: URL(string: Self.a)!, in: Self.place)
        await files.tidy(keeping: [Self.place], studios: [], now: .now + 29 * 86_400)
        #expect(folder.files.count == 1)
        await files.tidy(keeping: [Self.place], studios: [], now: .now + 31 * 86_400)
        #expect(folder.files.isEmpty)
    }

    // MARK: What must never be saved

    /// No cache of the system's own, no cookies, and nothing of the phone's sent along.
    @Test func thePicturesConnectionKeepsNothingOfItsOwn() {
        for config in [PictureLoader.configuration(), PictureLoader.fetcher().session.configuration] {
            #expect(config.urlCache == nil)
            #expect(!config.httpShouldSetCookies)
            #expect(config.httpAdditionalHeaders as? [String: String] == ["Accept": "*/*"])
            #expect(config.urlCredentialStorage != URLCredentialStorage.shared)
            #expect(config.httpCookieStorage != HTTPCookieStorage.shared)
        }
    }

    @Test(arguments: [PictureKeeping.secret, .shown]) func aPictureOfAPostThatIsntSavedStaysInMemory(_ keeping: PictureKeeping) async {
        let loader = loader()
        #expect(await load(loader, keeping: keeping).count == 1)
        await loader.written()
        #expect(folder.files.isEmpty)
        #expect(await load(loader, keeping: keeping).count == 1)
        #expect(server.requests.count == 1)
        #expect(await load(self.loader(), keeping: keeping).count == 1)
        #expect(server.requests.count == 2) // a relaunch has nothing to show it from
    }

    /// A public post made private again, or one picture in both: private wins, whichever row came first.
    @Test func aPrivatePostsPictureIsntSavedForAPublicOneEither() async {
        let loader = loader()
        await load(loader)
        await loader.written()
        #expect(folder.files.count == 1)
        await load(loader, keeping: .secret)
        await loader.written()
        #expect(folder.files.isEmpty)
        warnOfMemory()
        await load(loader)
        await loader.written()
        #expect(folder.files.isEmpty)

        // Both on their way together, the public row's first.
        let b = "https://sample.example/b.jpg"
        server.set(b, Self.photo)
        let gate = server.delay(b)
        async let open = load(loader, b)
        await until { gate.wasReached }
        async let secret = load(loader, b, keeping: .secret)
        try? await Task.sleep(for: .milliseconds(50))
        gate.release()
        _ = await (open, secret)
        await loader.written()
        #expect(folder.files.isEmpty && server.requests.count { $0 == b } == 1)
    }

    @Test func aServerThatAsksForNoSavingIsHeeded() async {
        server.set(Self.a, .init(data: Self.photo, cacheControl: "private, no-store"))
        let loader = loader()
        #expect(await load(loader).count == 1)
        await loader.written()
        #expect(folder.files.isEmpty)
    }

    @Test func aPictureWrittenOutInThePostShowsWithoutARequestOrAFile() async {
        let loader = loader()
        #expect(await load(loader, "data:image/jpeg;base64,\(madePicture(80, 60).base64EncodedString())").count == 1)
        #expect(await load(loader, "file:///etc/hosts").isEmpty)
        await loader.written()
        #expect(server.requests.isEmpty && folder.files.isEmpty)
    }

    // MARK: Unfollowing

    @Test func unfollowingABlygDeletesItsPicturesAndNoOthers() async throws {
        let loader = loader(), other = PicturePlace.blyg(URL(string: "https://other.example/")!)
        let model = LibraryModel(store: nil, fetcher: FakeFetcher.sample(), pictures: loader)
        try await model.add("sample.example")
        loader.isKept = { [kept = loader.isKept] in $0 == other || kept($0) }
        server.set("https://other.example/b.jpg", Self.photo)
        await load(loader)
        await load(loader, "https://other.example/b.jpg", keeping: .saved(other))
        await loader.written()
        #expect(folder.files.count == 2)

        // One still arriving when its blyg goes isn't saved.
        let late = "https://sample.example/late.jpg"
        server.set(late, Self.photo)
        let gate = server.delay(late)
        let row = Task { await load(loader, late) }
        await until { gate.wasReached }
        model.remove(Fixtures.origin)
        gate.release()
        _ = await row.value
        await loader.written()
        #expect(folder.files.count == 1)
        #expect(loader.inMemory(URL(string: Self.a)!) == nil)
        await load(loader) // a row not gone yet
        await loader.written()
        #expect(folder.files.count == 1)
    }

    @Test func theNextLaunchDeletesPicturesOfABlygThatIsGone() async throws {
        let store = CountingStore()
        defer { store.removeFiles() }
        try store.save({ var library = Library(); library.blygs = [try SavedBlyg.sample()]; return library }())
        let files = PictureFiles(folder: folder.url)
        let picture = try #require(RowImage(data: Self.photo, width: 1086, freshness: RowImageTests.fresh))
        for place in [Self.place, .blyg(URL(string: "https://gone.example/")!), .studio(Fixtures.origin, subscription: "own")] {
            await files.write(picture, for: URL(string: Self.a)!, in: place)
        }
        #expect(folder.files.count == 3)
        let loader = loader()
        _ = LibraryModel(store: store, fetcher: FakeFetcher.sample(), pictures: loader)
        await loader.written()
        #expect(folder.files.count == 1)
        #expect(await files.read(URL(string: Self.a)!, in: Self.place) != nil)
    }

    /// The same post with a picture in it.
    static func pictured(_ entry: String, _ name: String) -> String {
        entry.replacingOccurrences(of: #""contentHtml":"<p>"#, with: #""contentHtml":"<p><img src=\"https://media.example/\#(name).jpg\"></p>\n<p>"#)
    }

    /// Studio's feed at sample.example with these entries, its pictures served, and every row's picture loaded as its row does it.
    func studio(_ entries: [String], loader: PictureLoader, extra: [String: (Int, String)] = [:]) async throws -> LibraryModel {
        var answers = StudioFeedsTests.answers(manage: true, extra)
        if !entries.isEmpty { answers[StudioFeedsTests.readingKey] = (200, StudioAnswers.page(entries)) }
        let model = LibraryModel(store: nil, fetcher: FakeFetcher.sample(), transport: FakeTransport(answers), studioFollowPace: .zero, pictures: loader)
        model.reader.looksAgainAfter = []
        try await model.add("sample.example")
        try await model.connect(Fixtures.origin, token: "secret")
        await model.sourceChange?.value
        for row in model.reader.feed?.rows ?? [] {
            guard let url = row.imageURL else { continue }
            server.set(url.absoluteString, Self.photo)
            await load(loader, url.absoluteString, keeping: PictureKeeping(for: row))
        }
        await loader.written()
        return model
    }

    /// docs/privacy.md: drafts and private posts "are shown but never saved".
    @Test func aStudiosDraftsAndPrivatePostsLeaveNoPictureOnDisk() async throws {
        func own(_ id: String, _ fields: String) -> String {
            StudioAnswers.ownDraft.replacingOccurrences(of: "16fbvzsxbc5hc4mzj5pynf54qb", with: id).replacingOccurrences(of: #""draft":true"#, with: fields)
        }
        let loader = loader()
        let model = try await studio([
            Self.pictured(StudioAnswers.own, "public"), Self.pictured(StudioAnswers.oak, "oak"), Self.pictured(StudioAnswers.ownDraft, "draft"),
            Self.pictured(own("private", #""private":true"#), "private"), Self.pictured(own("odd", #""private":"yes""#), "odd"),
            Self.pictured(own("null", #""private":null"#), "null"),
        ], loader: loader)
        #expect(model.reader.feed?.rows.map(\.isSaved) == [true, true, false, false, false, false])
        #expect(server.requests.count == 6) // all shown
        #expect(folder.files.count == 2)
        let files = PictureFiles(folder: folder.url)
        for (name, subscription) in [("public", ReplyQuote.ownSubscription), ("oak", "2rnatd0jeqrmqvwdqghb98b02m")] {
            let url = try #require(URL(string: "https://media.example/\(name).jpg"))
            #expect(await files.read(url, in: .studio(Fixtures.origin, subscription: subscription)) != nil)
        }
        model.disconnect(Fixtures.origin)
        await loader.written()
        #expect(folder.files.isEmpty)
    }

    /// Unfollowed here or on another device, a subscription's pictures go with its posts.
    @Test func aSubscriptionLetGoTakesItsPicturesWithIt() async throws {
        let loader = loader()
        let model = try await studio([Self.pictured(StudioAnswers.oak, "oak"), Self.pictured(StudioAnswers.radio2, "radio")], loader: loader,
                                     extra: ["DELETE \(StudioFeedsTests.api)/subscriptions/\(StudioFeedsTests.radio)": (200, StudioAnswers.deleted)])
        #expect(folder.files.count == 2)
        try await model.studioUnfollow(StudioFeedsTests.radio)
        await loader.written()
        #expect(folder.files.count == 1)
        await load(loader, "https://media.example/radio.jpg", keeping: .saved(.studio(Fixtures.origin, subscription: StudioFeedsTests.radio)))
        await loader.written()
        #expect(folder.files.count == 1)
    }

    /// The first 200 posts of a Studio's feed are saved, so the pictures of those after them aren't.
    @Test func aStudioFeedsPicturesAreSavedAsFarAsItsPostsAre() async throws {
        let model = try await studio([], loader: loader(), extra: StudioAnswers.pages(of: 250, path: "reading?limit=50"))
        await model.reader.feed?.loadMore()
        let rows = try #require(model.reader.feed?.rows)
        #expect(rows.count == 250 && rows.prefix(200).allSatisfy(\.isSaved) && !rows.dropFirst(200).contains(where: \.isSaved))
        #expect(PictureKeeping(for: rows[200]) == .shown)
    }
}
