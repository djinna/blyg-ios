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
        ("custom-blue", 0x0061FF, 0x4A8DFF),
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
        let theme = PublicTheme(pencilLight: nil, pencilDark: nil, checkedAt: .now)
        #expect(theme.tint == nil)
    }

    @Test func studiosDefaultPencilIsNoColorOfTheBlygsOwn() {
        // "Custom" in the survey: a custom theme whose pencil is Studio's own.
        #expect(PublicTheme(pencilLight: 0x23608C, pencilDark: 0x23608C, checkedAt: .now).tint == nil)
        #expect(PublicTheme(pencilLight: 0x23608C, pencilDark: 0x8CC0E4, checkedAt: .now).tint == nil)
        #expect(PublicTheme(pencilLight: 0x268BD2, pencilDark: 0x268BD2, checkedAt: .now).tint == BlygTint(light: 0x268BD2, dark: 0x268BD2))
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
    let css: String
    let origin: URL
    private var generator = "sample-client/1.0"
    private var failing = false
    init(css: String, origin: URL) { self.css = css; self.origin = origin }

    func with(generator: String) -> StyleFetcher {
        lock.withLock { self.generator = generator }
        return self
    }

    /// From now on `style.css` can't be fetched, as with a dead connection.
    func fail() { lock.withLock { failing = true } }

    var styleRequests: [[String: String]] { lock.withLock { asked.filter { $0.url.hasSuffix("style.css") }.map(\.headers) } }

    func get(_ url: URL) async throws -> FetchResult { try await get(url, headers: [:]) }

    func get(_ url: URL, headers: [String: String]) async throws -> FetchResult {
        let (generator, failing) = lock.withLock { () -> (String, Bool) in
            asked.append((url.absoluteString, headers))
            return (self.generator, self.failing)
        }
        if url == BlygURL.manifest(origin: origin) {
            let body = Fixtures.manifest.replacingOccurrences(of: "sample-client/1.0", with: generator)
            return FetchResult(data: Data(body.utf8), finalURL: url, status: 200, contentType: "application/json")
        }
        guard url == origin.appending(path: "style.css") else { return try await FakeFetcher.sample().get(url) }
        if failing { throw URLError(.notConnectedToInternet) }
        if headers["If-None-Match"] == "\"v1\"" { return FetchResult(data: Data(), finalURL: url, status: 304, contentType: nil) }
        return FetchResult(data: Data(css.utf8), finalURL: url, status: 200, contentType: "text/css",
                           etag: "\"v1\"", lastModified: "Thu, 17 Dec 2026 09:00:00 GMT")
    }
}

@Suite("Refreshing a blyg's color")
struct PublicThemeRefreshTests {
    let now = Date(timeIntervalSince1970: 2_000_000_000)

    /// The blyg's manifest, as the refresh reads it, names this generator.
    private func fetcher(generator: String, css: String) -> StyleFetcher {
        StyleFetcher(css: css, origin: Fixtures.origin).with(generator: generator)
    }

    @Test func aStudiosThemeIsReadAndSavedWithItsValidators() async throws {
        let fetcher = fetcher(generator: "blygger-studio/0.80.0", css: try stylesheet("custom-light-and-dark"))
        let blyg = try await Syncer(fetcher: fetcher).refresh(try .sample(), now: now)
        #expect(blyg.publicTheme?.pencilLight == 0xC71585)
        #expect(blyg.publicTheme?.pencilDark == 0xF06BB8)
        #expect(blyg.publicTheme?.etag == "\"v1\"")
        #expect(blyg.publicTheme?.checkedAt == now)
        #expect(blyg.publicTheme?.tint == BlygTint(light: 0xC71585, dark: 0xF06BB8))
        let entry = try #require(Library(blygs: [blyg]).timeline(now: feedNow).first)
        #expect(entry.tint == BlygTint(light: 0xC71585, dark: 0xF06BB8))
    }

    @Test func itIsAskedForAtMostOnceADayThenAsksWhetherItChanged() async throws {
        let fetcher = fetcher(generator: "blygger-studio/0.80.0", css: try stylesheet("solarized-light"))
        let first = try await Syncer(fetcher: fetcher).refresh(try .sample(), now: now)
        #expect(fetcher.styleRequests == [[:]])

        let sameDay = try await Syncer(fetcher: fetcher).refresh(first, now: now.addingTimeInterval(86_400 - 60))
        #expect(fetcher.styleRequests.count == 1)
        #expect(sameDay.publicTheme == first.publicTheme)

        let nextDay = try await Syncer(fetcher: fetcher).refresh(sameDay, now: now.addingTimeInterval(86_400))
        #expect(fetcher.styleRequests.count == 2)
        #expect(fetcher.styleRequests[1]["If-None-Match"] == "\"v1\"")
        #expect(fetcher.styleRequests[1]["If-Modified-Since"] == "Thu, 17 Dec 2026 09:00:00 GMT")
        #expect(nextDay.publicTheme?.pencilLight == 0x268BD2) // a 304 keeps what was read
        #expect(nextDay.publicTheme?.checkedAt == now.addingTimeInterval(86_400))
    }

    @Test func aBlygThatIsNotAStudioNeverAsksForItsStylesheet() async throws {
        let fetcher = fetcher(generator: "hugo-blyg/0.4.0", css: try stylesheet("custom-light-and-dark"))
        let blyg = try await Syncer(fetcher: fetcher).refresh(try .sample(), now: now)
        #expect(fetcher.styleRequests.isEmpty)
        #expect(blyg.publicTheme == nil)
        #expect(Library(blygs: [blyg]).timeline(now: feedNow).allSatisfy { $0.tint == nil })
    }

    @Test func aStudioOnTheAutoThemeHasNoTint() async throws {
        let fetcher = fetcher(generator: "blygger-studio/0.80.0", css: try stylesheet("auto"))
        let blyg = try await Syncer(fetcher: fetcher).refresh(try .sample(), now: now)
        #expect(blyg.publicTheme?.pencilLight == nil)
        #expect(blyg.publicTheme?.tint == nil)
        #expect(fetcher.styleRequests.count == 1)
    }

    @Test func aStylesheetThatCantBeReadKeepsTheColorAndWaitsTheDayOut() async throws {
        let fetcher = fetcher(generator: "blygger-studio/0.80.0", css: try stylesheet("custom-dark"))
        let first = try await Syncer(fetcher: fetcher).refresh(try .sample(), now: now)
        fetcher.fail()
        let later = now.addingTimeInterval(2 * 86_400)
        let second = try await Syncer(fetcher: fetcher).refresh(first, now: later)
        #expect(second.publicTheme?.pencilLight == 0xFF9E64)
        #expect(second.publicTheme?.checkedAt == later)
        #expect(second.lastError == nil)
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
}

@Suite("The row wash")
struct RowWashTests {
    // Typed from the sums: red at 8% over white, and at 14% over a near-black page.
    @Test func mixesTheTintOverThePageAtItsOpacity() {
        #expect(RowWash.blend(0xFF0000, over: 0xFFFFFF, dark: false) == 0xFFEBEB) // 255, 0.08*0 + 0.92*255 = 234.6
        #expect(RowWash.blend(0xFF0000, over: 0x000000, dark: true) == 0x240000)  // 0.14*255 = 35.7
        #expect(RowWash.blend(0x123456, over: 0x123456, dark: false) == 0x123456)
    }

    // Every pencil a real blyg in the directory survey chose for itself, in light and in dark.
    static let pencils: [UInt32] = [0xC71585, 0xF06BB8, 0xB16DC6, 0x0061FF, 0x4A8DFF, 0x1A4C8A, 0xFF9E64, 0x8C3B2E, 0x8A5A2B,
                                    0x88C0D0, 0x268BD2, 0x6CB6E0]

    @Test(arguments: ColorTheme.allCases)
    func textStaysAt4_5OnEveryTintedRow(_ colors: ColorTheme) {
        let worst = (name: "", ratio: Double.infinity)
        var low = worst
        // Paper is always light and Ink always dark: the wash is never the other scheme's over their page.
        for (palette, dark) in [(colors.light, false), (colors.dark, true)] where colors.scheme != (dark ? .light : .dark) {
            for tint in Self.pencils {
                let ground = RowWash.blend(tint, over: palette.page, dark: dark)
                for (name, text) in [("ink", palette.ink), ("soft", palette.soft), ("pencil", palette.pencil)] {
                    let ratio = ThemeTests.contrast(text, ground)
                    if ratio < low.ratio { low = (name: "\(name) \(String(text, radix: 16)) on \(String(ground, radix: 16))", ratio: ratio) }
                }
            }
        }
        #expect(low.ratio >= 4.5, "\(colors): \(low.name) is \(low.ratio)")
    }

    // The System look keeps iPhone's own page and text (label, secondary label), plus the theme's pencil.
    @Test(arguments: ColorTheme.allCases)
    func textStaysAt4_5OnATintedRowInTheSystemLook(_ colors: ColorTheme) {
        var low = Double.infinity
        let schemes: [(page: UInt32, ink: UInt32, soft: UInt32, dark: Bool)] = [
            (0xFFFFFF, 0x000000, 0x6B6B70, false), (0x000000, 0xFFFFFF, 0x98989F, true)]
        for scheme in schemes where colors.scheme != (scheme.dark ? .light : .dark) {
            let pencil = scheme.dark ? colors.dark.pencil : colors.light.pencil
            for tint in Self.pencils {
                let ground = RowWash.blend(tint, over: scheme.page, dark: scheme.dark)
                for text in [scheme.ink, scheme.soft, pencil] { low = min(low, ThemeTests.contrast(text, ground)) }
            }
        }
        #expect(low >= 4.5, "\(colors): \(low)")
    }
}
