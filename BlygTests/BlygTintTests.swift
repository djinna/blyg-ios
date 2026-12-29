import Foundation
import SwiftUI
import Testing
@testable import Blyg

/// Intent, for every test here (Jenna's ask, 2026-12-16, plan "feed tints"): feed rows get a light wash of the blyg's own
/// color, read from Blygger Studio's public `style.css` for blygs whose generator starts with `blygger-studio/`, at most
/// once a day; no theme block or Studio's default pencil means no tint; text stays at 4.5:1 on a tinted row.
private final class BundleToken {}

/// A real Studio stylesheet, as the blyg served it.
private func stylesheet(_ name: String) throws -> String {
    let url = try #require(Bundle(for: BundleToken.self).url(forResource: name, withExtension: "css"), "\(name).css isn't in the test bundle")
    return try String(contentsOf: url, encoding: .utf8)
}

@Suite("Reading a blyg's own color")
struct StudioStylesheetTests {
    // The pencils each author's theme sets, as their own published stylesheets show (BLI-37's theme-survey.txt).
    @Test(arguments: [
        ("custom-light-and-dark", 0xC71585, 0xF06BB8),
        ("solarized-light", 0x268BD2, 0x268BD2),
        ("solarized-dark", 0x6CB6E0, 0x6CB6E0),
        ("custom-dark", 0xFF9E64, 0xFF9E64),
    ] as [(String, Int, Int)])
    func aThemeBlockGivesItsLightAndDarkPencil(name: String, light: Int, dark: Int) throws {
        let found = try #require(StudioStylesheet.pencils(in: try stylesheet(name)))
        #expect(found.light == UInt32(light))
        #expect(found.dark == UInt32(dark))
    }

    // Studio's own base rules set --pencil to #23608c and #8cc0e4 near the top of every file: they aren't the author's.
    @Test func theAutoThemeHasNoThemeBlockAndNoTint() throws {
        let css = try stylesheet("auto")
        #expect(css.contains("--pencil: #23608c"))
        #expect(StudioStylesheet.pencils(in: css) == nil)
        #expect(PublicTheme(pencilLight: nil, pencilDark: nil, checkedAt: .now).tint == nil)
    }

    @Test func studiosDefaultPencilIsNoColorOfTheBlygsOwn() {
        // "Custom" in the survey: a custom theme whose pencil is Studio's own.
        #expect(PublicTheme(pencilLight: 0x23608C, pencilDark: 0x23608C, checkedAt: .now).tint == nil)
        #expect(PublicTheme(pencilLight: 0x23608C, pencilDark: 0x8CC0E4, checkedAt: .now).tint == nil)
        #expect(PublicTheme(pencilLight: 0x268BD2, pencilDark: 0x268BD2, checkedAt: .now).tint == BlygTint(light: 0x268BD2, dark: 0x268BD2))
    }

    // An author can keep Studio's default pencil for one scheme and choose a color for the other: only that one is washed.
    @Test func aMixedThemeIsWashedOnlyWhereItHasAColorOfItsOwn() {
        #expect(PublicTheme(pencilLight: 0x23608C, pencilDark: 0xF06BB8, checkedAt: .now).tint == BlygTint(light: nil, dark: 0xF06BB8))
        #expect(PublicTheme(pencilLight: 0xC71585, pencilDark: 0x8CC0E4, checkedAt: .now).tint == BlygTint(light: 0xC71585, dark: nil))
    }

    // Studio's dark default is only a default in dark: an author can choose that sky blue for the light page.
    @Test func skyBlueChosenForTheLightPageIsTheAuthorsOwn() {
        #expect(PublicTheme(pencilLight: 0x8CC0E4, pencilDark: 0x8CC0E4, checkedAt: .now).tint == BlygTint(light: 0x8CC0E4, dark: nil))
        #expect(PublicTheme(pencilLight: 0x23608C, pencilDark: 0x23608C, checkedAt: .now).tint == nil)
    }

    @Test func aRuleAfterTheThemeBlockIsNotItsDarkSide() {
        let css = """
        /* theme: Custom */
        :root {\n  --pencil: #112233;\n}
        .note { color: red; }
        @media (prefers-color-scheme: dark) {\n  :root {\n  --pencil: #445566;\n  }\n}
        """
        let found = StudioStylesheet.pencils(in: css)
        #expect(found?.light == 0x112233)
        #expect(found?.dark == 0x112233)
    }
}

/// Answers `style.css` with validators, a 304 to a request that sends them back, and records what was asked.
private final class StyleFetcher: Fetching, @unchecked Sendable {
    private let lock = NSLock()
    private var asked: [(url: String, headers: [String: String])] = []
    private(set) var generator = "sample-client/1.0"
    private var failing = false
    private var page: (type: String, body: String)?
    private var gate: Gate?
    private var hostGate: (host: String, gate: Gate)?
    private var postsGate: Gate?
    let css: String
    let origin: URL
    init(css: String, origin: URL) { self.css = css; self.origin = origin }

    func with(generator: String) -> StyleFetcher {
        lock.withLock { self.generator = generator }
        return self
    }

    /// From now on everything but `style.css` fails, as a site whose manifest or index is down would.
    func failSite() { lock.withLock { siteDown = true } }
    private var siteDown = false

    /// From now on `style.css` can't be fetched, as with a dead connection.
    func fail() { lock.withLock { failing = true } }

    /// From now on `style.css` answers 200 with this other kind of page, as a site's error page can.
    func answer(with type: String, _ body: String) { lock.withLock { page = (type, body) } }

    /// Requests to this host wait for the returned gate.
    func hold(host: String) -> Gate {
        let gate = Gate()
        lock.withLock { hostGate = (host, gate) }
        return gate
    }

    /// The next request to the blyg's own site that is neither its manifest nor its stylesheet (its index) waits.
    func holdNextPosts() -> Gate {
        let gate = Gate()
        lock.withLock { postsGate = gate }
        return gate
    }

    /// The next request for `style.css` waits for the returned gate.
    func holdStyle() -> Gate {
        let gate = Gate()
        lock.withLock { self.gate = gate }
        return gate
    }

    var styleRequests: [[String: String]] { lock.withLock { asked.filter { $0.url.hasSuffix("style.css") }.map(\.headers) } }

    func get(_ url: URL) async throws -> FetchResult { try await get(url, headers: [:]) }

    func get(_ url: URL, headers: [String: String]) async throws -> FetchResult {
        if lock.withLock({ siteDown }), !url.absoluteString.hasSuffix("style.css") { throw URLError(.cannotConnectToHost) }
        let (generator, failing, page, gate) = lock.withLock { () -> (String, Bool, (type: String, body: String)?, Gate?) in
            asked.append((url.absoluteString, headers))
            return (self.generator, self.failing, self.page, url.absoluteString.hasSuffix("style.css") ? self.gate : nil)
        }
        if url == BlygURL.manifest(origin: origin) {
            let body = Fixtures.manifest.replacingOccurrences(of: "sample-client/1.0", with: generator)
            return FetchResult(data: Data(body.utf8), finalURL: url, status: 200, contentType: "application/json")
        }
        guard url == origin.appending(path: "style.css") else {
            let (byHost, once) = lock.withLock { () -> (Gate?, Gate?) in
                defer { if url.host == origin.host { postsGate = nil } }
                return (hostGate.flatMap { $0.host == url.host ? $0.gate : nil }, url.host == origin.host ? postsGate : nil)
            }
            await byHost?.wait()
            await once?.wait()
            return try await FakeFetcher.sample().get(url)
        }
        await gate?.wait()
        if failing { throw URLError(.notConnectedToInternet) }
        if let page {
            return FetchResult(data: Data(page.body.utf8), finalURL: url, status: 200, contentType: page.type,
                               etag: "\"error\"", lastModified: nil)
        }
        if headers["If-None-Match"] == "\"v1\"" { return FetchResult(data: Data(), finalURL: url, status: 304, contentType: nil) }
        return FetchResult(data: Data(css.utf8), finalURL: url, status: 200, contentType: "text/css",
                           etag: "\"v1\"", lastModified: "Thu, 17 Dec 2026 09:00:00 GMT")
    }
}

@Suite("Refreshing a blyg's color")
struct PublicThemeRefreshTests {
    let now = Date(timeIntervalSince1970: 2_000_000_000)
    static let studio = "blygger-studio/0.80.0"

    private func fetcher(generator: String, css: String) -> StyleFetcher {
        StyleFetcher(css: css, origin: Fixtures.origin).with(generator: generator)
    }

    /// The theme as a refresh reads it: the manifest the blyg served names `generator`.
    private func read(_ fetcher: StyleFetcher, known: PublicTheme? = nil, at date: Date) async throws -> PublicTheme? {
        let manifest = try decode(Manifest.self, Fixtures.manifest.replacingOccurrences(of: "sample-client/1.0", with: fetcher.generator))
        return await Syncer(fetcher: fetcher).readTheme(origin: Fixtures.origin, manifest: manifest, known: known, now: date)
    }

    @Test func aStudiosThemeIsReadAndSavedWithItsValidators() async throws {
        let fetcher = fetcher(generator: Self.studio, css: try stylesheet("custom-light-and-dark"))
        let theme = try #require(try await read(fetcher, at: now))
        #expect(theme.pencilLight == 0xC71585)
        #expect(theme.pencilDark == 0xF06BB8)
        #expect(theme.etag == "\"v1\"")
        #expect(theme.checkedAt == now)
        #expect(theme.tint == BlygTint(light: 0xC71585, dark: 0xF06BB8))
    }

    @Test func itIsAskedForAtMostOnceADayThenAsksWhetherItChanged() async throws {
        let fetcher = fetcher(generator: Self.studio, css: try stylesheet("solarized-light"))
        let first = try await read(fetcher, at: now)
        #expect(fetcher.styleRequests == [[:]])

        let sameDay = try await read(fetcher, known: first, at: now.addingTimeInterval(86_400 - 60))
        #expect(fetcher.styleRequests.count == 1)
        #expect(sameDay == first)

        let nextDay = try await read(fetcher, known: sameDay, at: now.addingTimeInterval(86_400))
        #expect(fetcher.styleRequests.count == 2)
        #expect(fetcher.styleRequests[1]["If-None-Match"] == "\"v1\"")
        #expect(fetcher.styleRequests[1]["If-Modified-Since"] == "Thu, 17 Dec 2026 09:00:00 GMT")
        #expect(nextDay?.pencilLight == 0x268BD2) // a 304 keeps what was read
        #expect(nextDay?.checkedAt == now.addingTimeInterval(86_400))
    }

    @Test func aBlygThatIsNotAStudioNeverAsksForItsStylesheet() async throws {
        let fetcher = fetcher(generator: "hugo-blyg/0.4.0", css: try stylesheet("custom-light-and-dark"))
        let known = PublicTheme(pencilLight: 0xC71585, pencilDark: 0xF06BB8, checkedAt: now)
        #expect(try await read(fetcher, known: known, at: now.addingTimeInterval(9 * 86_400)) == nil)
        #expect(fetcher.styleRequests.isEmpty)
    }

    @Test func aStudioOnTheAutoThemeHasNoTint() async throws {
        let fetcher = fetcher(generator: Self.studio, css: try stylesheet("auto"))
        let theme = try await read(fetcher, at: now)
        #expect(theme?.pencilLight == nil)
        #expect(theme?.tint == nil)
        #expect(fetcher.styleRequests.count == 1)
    }

    @Test func aStylesheetThatCantBeReadKeepsTheColorAndWaitsTheDayOut() async throws {
        let fetcher = fetcher(generator: Self.studio, css: try stylesheet("custom-dark"))
        let first = try await read(fetcher, at: now)
        fetcher.fail()
        let later = now.addingTimeInterval(2 * 86_400)
        let second = try await read(fetcher, known: first, at: later)
        #expect(second?.pencilLight == 0xFF9E64)
        #expect(second?.etag == first?.etag)
        #expect(second?.checkedAt == later)
    }

    // A site's error page can answer 200: it must neither clear the color nor replace the file's validators.
    @Test func aPageThatIsNotAStylesheetChangesNothing() async throws {
        let fetcher = fetcher(generator: Self.studio, css: try stylesheet("custom-dark"))
        let first = try await read(fetcher, at: now)
        let later = now.addingTimeInterval(2 * 86_400)
        for (type, body) in [("text/html; charset=utf-8", "<html><body>Maintenance</body></html>"), ("text/plain", "oops"),
                             ("text/css", "<html>Maintenance served as css</html>")] {
            fetcher.answer(with: type, body)
            let second = try await read(fetcher, known: first, at: later)
            #expect(second?.pencilLight == 0xFF9E64, "\(type)")
            #expect(second?.etag == "\"v1\"", "\(type)")
        }
    }

    @Test func aFileSavedBeforeColorsStillReads() throws {
        let blyg = try SavedBlyg.sample()
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(blyg)) as? [String: Any])
        #expect(json.removeValue(forKey: "publicTheme") == nil) // nil is never written
        let old = try JSONSerialization.data(withJSONObject: json)
        #expect(try JSONDecoder().decode(SavedBlyg.self, from: old).publicTheme == nil)
    }

    @Test func aSavedColorSurvivesTheLibraryFile() throws {
        var blyg = try SavedBlyg.sample()
        blyg.publicTheme = PublicTheme(pencilLight: 0xC71585, pencilDark: 0xF06BB8, checkedAt: now, etag: "\"v1\"", lastModified: nil)
        let library = try JSONDecoder().decode(Library.self, from: JSONEncoder().encode(Library(blygs: [blyg])))
        #expect(library.blygs.first?.publicTheme == blyg.publicTheme)
    }

    /// A saved Studio blyg with no posts yet, in a real store, so a refresh brings new posts to show and to save.
    @MainActor private func openedStudio(_ fetcher: StyleFetcher, due: Bool = true) throws -> (LibraryModel, CountingStore, URL) {
        var blyg = try SavedBlyg.sample()
        blyg.manifest = try decode(Manifest.self, Fixtures.manifest.replacingOccurrences(of: "sample-client/1.0", with: Self.studio))
        if !due { blyg.publicTheme = PublicTheme(pencilLight: nil, pencilDark: nil, checkedAt: now) }
        let store = CountingStore()
        try store.store.save(Library(blygs: [blyg]))
        return (LibraryModel(store: store, fetcher: fetcher, buildTimeline: { $0.timeline(now: feedNow, reusing: $1) }), store, blyg.origin)
    }

    /// Whether `work` returned within a bound. A caller holding a gate releases it in a `defer`, so a regression that
    /// makes `work` wait for the held stylesheet fails the test instead of hanging the suite.
    @MainActor private func finishes(_ work: @escaping @MainActor () async -> Void) async -> Bool {
        let done = Flag()
        Task { await work(); done.set() }
        let deadline = ContinuousClock.now + .seconds(20)
        while !done.isSet, ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(5)) }
        return done.isSet
    }

    private final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var raised = false
        var isSet: Bool { lock.withLock { raised } }
        func set() { lock.withLock { raised = true } }
    }

    // Adding a blyg returns with its new posts showing while its stylesheet is still being waited for; the color follows.
    @MainActor @Test func addingABlygReturnsWithItsPostsWhileTheStylesheetIsHeld() async throws {
        let fetcher = fetcher(generator: Self.studio, css: try stylesheet("custom-light-and-dark"))
        let gate = fetcher.holdStyle()
        defer { gate.release() }
        let model = LibraryModel(inMemoryWith: fetcher)
        var added: URL?
        let returned = await finishes { added = try? await model.add("https://sample.example/") }
        #expect(returned)
        let origin = try #require(added)
        #expect(model.blyg(origin)?.publicTheme == nil)
        #expect(!(model.blyg(origin)?.items.isEmpty ?? true))
        #expect(!model.timeline.isEmpty)
        #expect(model.timeline.allSatisfy { $0.tint == nil })
        gate.release()
        await model.themesSettled()
        #expect(model.timeline.first?.tint == BlygTint(light: 0xC71585, dark: 0xF06BB8))
    }

    // Pull to refresh, alone and among several: the call returns, and the new posts are showing and written to the
    // file, while the stylesheet is held.
    @MainActor @Test(arguments: [false, true]) func aRefreshReturnsWithItsPostsSavedWhileTheStylesheetIsHeld(batch: Bool) async throws {
        let fetcher = fetcher(generator: Self.studio, css: try stylesheet("custom-light-and-dark"))
        let (model, store, origin) = try openedStudio(fetcher)
        defer { store.removeFiles() }
        let gate = fetcher.holdStyle()
        defer { gate.release() }
        let returned = await finishes { if batch { await model.refreshAll() } else { await model.refresh(origin) } }
        #expect(returned)
        await model.saveFinished()
        await until { gate.wasReached } // it did ask, and is still held
        #expect(model.blyg(origin)?.publicTheme == nil)
        #expect(!model.timeline.isEmpty)
        #expect(model.timeline.allSatisfy { $0.tint == nil })
        let onDisk = try #require(store.store.load().0.blygs.first)
        #expect(!onDisk.items.isEmpty)
        gate.release()
        await model.themesSettled()
        #expect(model.timeline.first?.tint == BlygTint(light: 0xC71585, dark: 0xF06BB8))
        await model.saveFinished()
        #expect(store.store.load().0.blygs.first?.publicTheme?.pencilLight == 0xC71585)
    }

    // Launch, foreground and pull can refresh the same blyg at once: its stylesheet is asked for once.
    @MainActor @Test func overlappingRefreshesAskForTheStylesheetOnce() async throws {
        let fetcher = fetcher(generator: Self.studio, css: try stylesheet("custom-light-and-dark"))
        let (model, store, origin) = try openedStudio(fetcher)
        defer { store.removeFiles() }
        let gate = fetcher.holdStyle()
        defer { gate.release() }
        let returned = await finishes {
            async let first: Void = model.refresh(origin)
            async let second: Void = model.refreshAll()
            _ = await (first, second)
            await model.refresh(origin)
        }
        #expect(returned)
        gate.release()
        await model.themesSettled()
        #expect(fetcher.styleRequests.count == 1)
        #expect(model.blyg(origin)?.publicTheme?.pencilLight == 0xC71585)
    }

    // A refresh that failed (or was skipped) says nothing about the stylesheet: no request, the saved color stays.
    @MainActor @Test func aFailedRefreshDoesNotAskForTheStylesheet() async throws {
        let fetcher = fetcher(generator: Self.studio, css: try stylesheet("custom-light-and-dark"))
        let (model, store, origin) = try openedStudio(fetcher)
        defer { store.removeFiles() }
        fetcher.failSite()
        await model.refresh(origin)
        await model.themesSettled()
        #expect(fetcher.styleRequests.isEmpty)
        #expect(model.blyg(origin)?.publicTheme == nil)
        #expect(model.blyg(origin)?.lastError != nil)
    }

    // Unfollowed and followed again while the stylesheet was out: the new subscription doesn't inherit its color.
    @MainActor @Test func aColorReadForAReplacedFollowIsDiscarded() async throws {
        let fetcher = fetcher(generator: "hugo-blyg/0.4.0", css: try stylesheet("custom-light-and-dark"))
        let model = LibraryModel(inMemoryWith: fetcher)
        let origin = try await model.add("https://sample.example/")
        _ = fetcher.with(generator: Self.studio)
        let gate = fetcher.holdStyle()
        defer { gate.release() }
        #expect(await finishes { await model.refresh(origin) })
        await until { gate.wasReached }
        model.remove(origin)
        _ = fetcher.with(generator: "hugo-blyg/0.4.0")
        #expect(await finishes { _ = try? await model.add("https://sample.example/") })
        gate.release()
        await model.themesSettled()
        #expect(model.blyg(origin)?.publicTheme == nil)
        #expect(model.timeline.allSatisfy { $0.tint == nil })
    }

    // A replacement that is a Studio gets its own read, though the old follow's is still waiting on the stylesheet.
    @MainActor @Test func aReplacementStudioFollowGetsItsOwnRead() async throws {
        let fetcher = fetcher(generator: "hugo-blyg/0.4.0", css: try stylesheet("custom-light-and-dark"))
        let model = LibraryModel(inMemoryWith: fetcher)
        let origin = try await model.add("https://sample.example/")
        _ = fetcher.with(generator: Self.studio)
        let gate = fetcher.holdStyle()
        defer { gate.release() }
        #expect(await finishes { await model.refresh(origin) })
        await until { gate.wasReached }
        model.remove(origin)
        #expect(await finishes { _ = try? await model.add("https://sample.example/") }) // a Studio now: its read is its own
        gate.release()
        await model.themesSettled()
        #expect(fetcher.styleRequests.count == 2)
        #expect(model.blyg(origin)?.publicTheme?.pencilLight == 0xC71585)
    }

    // The old follow's posts, still on their way when it was replaced, don't land on the replacement.
    @MainActor @Test func postsOfAReplacedFollowAreNotMergedIntoItsReplacement() async throws {
        let fetcher = fetcher(generator: Self.studio, css: try stylesheet("custom-light-and-dark"))
        let (model, store, origin) = try openedStudio(fetcher)
        defer { store.removeFiles() }
        let oldFollow = try #require(model.blyg(origin)?.addedAt)
        let gate = fetcher.holdNextPosts()
        defer { gate.release() }
        let refreshing = Task { await model.refresh(origin) }
        await until { gate.wasReached }
        model.remove(origin)
        _ = try await model.add("https://sample.example/")
        let replacement = try #require(model.blyg(origin)?.addedAt)
        gate.release()
        await refreshing.value
        await model.themesSettled()
        #expect(replacement != oldFollow)
        #expect(model.blyg(origin)?.addedAt == replacement)
        #expect(fetcher.styleRequests.count == 1) // the replacement's own read; the old refresh asked for none
    }

    // A blyg that stops saying it is a Studio loses its wash, and an older answer still out can't bring it back.
    @MainActor @Test func aBlygThatStopsBeingAStudioLosesItsWashForGood() async throws {
        let fetcher = fetcher(generator: Self.studio, css: try stylesheet("custom-light-and-dark"))
        var blyg = try SavedBlyg.sample()
        blyg.manifest = try decode(Manifest.self, Fixtures.manifest.replacingOccurrences(of: "sample-client/1.0", with: Self.studio))
        blyg.publicTheme = PublicTheme(pencilLight: 0x268BD2, pencilDark: 0x268BD2, checkedAt: .distantPast)
        let store = CountingStore()
        defer { store.removeFiles() }
        try store.store.save(Library(blygs: [blyg]))
        let model = LibraryModel(store: store, fetcher: fetcher, buildTimeline: { $0.timeline(now: feedNow, reusing: $1) })
        let gate = fetcher.holdStyle()
        defer { gate.release() }
        #expect(await finishes { await model.refresh(blyg.origin) }) // a read is out, held
        await until { gate.wasReached }
        _ = fetcher.with(generator: "hugo-blyg/0.4.0")
        #expect(await finishes { await model.refresh(blyg.origin) })
        #expect(model.blyg(blyg.origin)?.publicTheme == nil)
        #expect(model.timeline.allSatisfy { $0.tint == nil })
        gate.release()
        await model.themesSettled()
        #expect(model.blyg(blyg.origin)?.publicTheme == nil) // the held answer was for a Studio
        #expect(model.timeline.allSatisfy { $0.tint == nil })
    }

    // In a batch the colors wait for the batch's own save and publication: while one blyg's posts are still
    // coming, none has been asked for, and when they have come the color follows.
    @MainActor @Test func aBatchReadsColorsOnlyAfterEveryBlygHasAnswered() async throws {
        let fetcher = fetcher(generator: Self.studio, css: try stylesheet("custom-light-and-dark"))
        var studio = try SavedBlyg.sample()
        studio.manifest = try decode(Manifest.self, Fixtures.manifest.replacingOccurrences(of: "sample-client/1.0", with: Self.studio))
        let slow = SavedBlyg(origin: Fixtures.elsewhereOrigin, manifest: try decode(Manifest.self, Fixtures.elsewhereManifest),
                             addedAt: Date(timeIntervalSince1970: 1))
        let store = CountingStore()
        defer { store.removeFiles() }
        try store.store.save(Library(blygs: [studio, slow]))
        let model = LibraryModel(store: store, fetcher: fetcher, buildTimeline: { $0.timeline(now: feedNow, reusing: $1) })
        let gate = fetcher.hold(host: "elsewhere.example")
        defer { gate.release() }
        let refreshing = Task { await model.refreshAll() }
        await until { gate.wasReached && model.blyg(studio.origin)?.lastRefresh != nil }
        try await Task.sleep(for: .milliseconds(100))
        #expect(fetcher.styleRequests.isEmpty)
        gate.release()
        await refreshing.value
        await model.themesSettled()
        #expect(fetcher.styleRequests.count == 1)
        #expect(model.timeline.contains { $0.tint == BlygTint(light: 0xC71585, dark: 0xF06BB8) })
    }
}

/// The stylesheet's request and its redirects stay on the blyg's own site, through the real fetcher.
@Suite("Reading a blyg's color stays on its site")
struct ThemeConfinementTests {
    private func read(from origin: String) async throws -> PublicTheme? {
        let config = URLSessionFetcher.defaultConfiguration()
        config.protocolClasses = [RedirectingNetwork.self]
        let manifest = try decode(Manifest.self, Fixtures.manifest.replacingOccurrences(of: "sample-client/1.0", with: PublicThemeRefreshTests.studio))
        return await Syncer(fetcher: URLSessionFetcher(configuration: config))
            .readTheme(origin: URL(string: origin)!, manifest: manifest, known: nil, now: .now)
    }

    /// Hosts of this run's own: the stand-in network keeps every request it has seen, across repeats of a test too.
    private func hosts() -> (home: String, away: String) {
        let run = UUID().uuidString.prefix(8).lowercased()
        return ("home-\(run).test", "away-\(run).test")
    }

    @Test func aRedirectToAnotherSiteIsNotFollowed() async throws {
        let (home, away) = hosts()
        RedirectingNetwork.set(["https://\(home)/style.css": .redirect(302, to: "https://\(away)/style.css")])
        let theme = try await read(from: "https://\(home)/")
        #expect(RedirectingNetwork.requests(toHostsEnding: home) == ["GET https://\(home)/style.css"])
        #expect(RedirectingNetwork.requests(toHostsEnding: away).isEmpty)
        #expect(theme?.pencilLight == nil)
    }

    @Test func aRedirectDownToPlainHttpIsNotFollowed() async throws {
        let (home, _) = hosts()
        RedirectingNetwork.set(["https://\(home)/style.css": .redirect(302, to: "http://\(home)/style.css")])
        _ = try await read(from: "https://\(home)/")
        #expect(RedirectingNetwork.requests(toHostsEnding: home) == ["GET https://\(home)/style.css"])
    }

    @Test func aRedirectWithinTheSiteIsFollowed() async throws {
        let (home, _) = hosts()
        RedirectingNetwork.set(["https://\(home)/style.css": .redirect(301, to: "https://\(home)/css/style.css"),
                                "https://\(home)/css/style.css": .body(200, "")])
        _ = try await read(from: "https://\(home)/")
        #expect(RedirectingNetwork.requests(toHostsEnding: home) == ["GET https://\(home)/style.css", "GET https://\(home)/css/style.css"])
    }
}

@Suite("The row wash")
struct RowWashTests {
    // Typed from the sums: red at 8% over white, and at 14% over a near-black page.
    @Test func mixesTheTintOverThePageAtItsOpacity() {
        #expect(RowWash.blend(0xFF0000, over: 0xFFFFFF, dark: false) == 0xFFEBEB) // 255, 0.08*0 + 0.92*255 = 234.6
        #expect(RowWash.blend(0xFF0000, over: 0x000000, dark: true) == 0x240000)  // 0.14*255 = 35.7
        #expect(RowWash.blend(0x123456, over: 0x123456, dark: false) == 0x123456)
    }

    @Test func textThatAlreadyPassesIsLeftAlone() {
        #expect(RowWash.legible(0x1B2426, on: 0xEEF2F6) == 0x1B2426)
    }

    // The gray of iPhone's secondary label on a pale pink wash is 3.3:1; the nearest color on the way to black holds 4.5.
    @Test func textThatFailsMovesTowardTheEndThatReadsBetter() {
        let ground = RowWash.blend(0xC71585, over: 0xFFFFFF, dark: false)
        let fixed = RowWash.legible(0x8E8E93, on: ground)
        #expect(fixed != 0x8E8E93)
        #expect(ThemeTests.contrast(fixed, ground) >= 4.5)
        #expect(ThemeTests.contrast(fixed, ground) < 5.5) // as near the original as can be
        let night = RowWash.blend(0xF06BB8, over: 0x000000, dark: true)
        let lifted = RowWash.legible(0x555555, on: night)
        #expect(lifted & 0xFF > 0x55) // toward white
        #expect(ThemeTests.contrast(lifted, night) >= 4.5)
    }

    // Every pencil a real blyg in the directory survey chose for itself, in light and in dark.
    static let pencils: [UInt32] = [0xC71585, 0xF06BB8, 0xB16DC6, 0x0061FF, 0x4A8DFF, 0x1A4C8A, 0xFF9E64, 0x8C3B2E, 0x8A5A2B,
                                    0x88C0D0, 0x268BD2, 0x6CB6E0, 0x6CB6E0]

    /// The colors the screen draws for `theme`'s text and page in one scheme, as resolved by iOS, not as a palette says.
    /// Colors with their own alpha, as "r,g,b,a", so two readings compare; and what is read once laid over a ground.
    private struct Drawn {
        let page: UInt32
        let text: [String: UIColor]
        var components: [String: String] {
            text.mapValues { color in
                var (r, g, b, a) = (CGFloat(0), CGFloat(0), CGFloat(0), CGFloat(0))
                color.getRed(&r, green: &g, blue: &b, alpha: &a)
                return [r, g, b, a].map { String(format: "%.3f", $0) }.joined(separator: ",")
            }
        }

        /// The text colors as the eye gets them on `ground`: a translucent color mixes with what is behind it.
        func read(on ground: UInt32) -> [String: UInt32] {
            text.mapValues { color in
                var (r, g, b, a) = (CGFloat(0), CGFloat(0), CGFloat(0), CGFloat(0))
                color.getRed(&r, green: &g, blue: &b, alpha: &a)
                func channel(_ v: CGFloat, _ shift: UInt32) -> UInt32 {
                    let behind = CGFloat((ground >> shift) & 0xFF) / 255
                    return UInt32(((v * a + behind * (1 - a)) * 255).rounded())
                }
                return channel(r, 16) << 16 | channel(g, 8) << 8 | channel(b, 0)
            }
        }
    }

    private func drawn(_ theme: Theme, dark: Bool) -> Drawn {
        let traits = UITraitCollection(userInterfaceStyle: dark ? .dark : .light)
        func resolved(_ color: Color) -> UIColor { UIColor(color).resolvedColor(with: traits) }
        return Drawn(page: resolved(theme.page).hex,
                     text: ["ink": resolved(theme.ink), "soft": resolved(theme.soft), "pencil": resolved(theme.pencil)])
    }

    // The words of a tinted row in the colors iOS draws: every look, theme and scheme the row can show in, on the
    // strongest pencils real blygs chose. The System look's link blue and secondary label are the ones that failed.
    @Test(arguments: Appearance.allCases, ColorTheme.allCases)
    func textStaysAt4_5OnEveryTintedRowAsDrawn(_ look: Appearance, _ colors: ColorTheme) {
        for dark in [false, true] where colors.scheme != (dark ? .light : .dark) {
            for tint in Self.pencils {
                let wash = BlygTint(light: tint, dark: tint)
                let shown = drawn(Theme(appearance: look, colors: colors).washed(wash), dark: dark)
                let ground = RowWash.blend(tint, over: shown.page, dark: dark)
                for (name, text) in shown.read(on: ground) {
                    let ratio = ThemeTests.contrast(text, ground)
                    #expect(ratio >= 4.5, "\(look) \(colors) \(dark ? "dark" : "light") \(name) \(String(text, radix: 16)) on \(String(ground, radix: 16)): \(ratio)")
                }
            }
        }
    }

    @Test func aRowWithNoWashKeepsTheThemesOwnColors() {
        let plain = Theme(appearance: .system)
        for dark in [false, true] {
            #expect(drawn(plain, dark: dark).components == drawn(plain.washed(BlygTint(light: nil, dark: nil)), dark: dark).components)
        }
    }

    // A mixed theme washes one scheme only: the other keeps the theme's own colors.
    @Test func aSchemeWithNoColorOfItsOwnKeepsTheThemesText() {
        let plain = Theme(appearance: .system)
        let mixed = plain.washed(BlygTint(light: nil, dark: 0xF06BB8))
        #expect(drawn(mixed, dark: false).components == drawn(plain, dark: false).components)
    }
}
