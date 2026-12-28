import Foundation
import SwiftUI
import Testing
import UIKit
@testable import Blyg

/// A blyg's own page used to show a spinner until it had made a row for every saved post. It now shows the newest
/// 30 first, and the full list takes their place.
@Suite("A blyg's own page shows its newest posts at once") @MainActor
struct BlygPageTests {
    static let origin = FeedWindowTests.origin
    static let now = FeedWindowTests.now

    /// `count` posts an hour apart, the newest first by name: p0, p1...
    static func blyg(_ count: Int) throws -> SavedBlyg {
        FeedWindowTests.blyg(try (0..<count).map { try FeedWindowTests.post("p\($0)", updated: now.addingTimeInterval(-Double($0) * 3_600)) })
    }

    // MARK: The rows

    /// Main's own `posts()` from before this change, to compare with.
    private func before(_ blyg: SavedBlyg) -> [TimelineEntry] {
        blyg.items.values.compactMap { item -> TimelineEntry? in
            guard item.isShowable, let document = item.document else { return nil }
            return TimelineEntry(blyg: blyg, document: document, sortDate: item.sortDate(of: document))
        }
        .sorted { $0.sortDate != $1.sortDate ? $0.sortDate > $1.sortDate : $0.id < $1.id }
    }

    @Test func theRowsAndTheirOrderAreAsBefore() throws {
        var blyg = try Self.blyg(70)
        func add(_ id: String, updated: Date, seen: Date? = nil) throws { blyg.items[id] = try FeedWindowTests.post(id, updated: updated, seen: seen) }
        // Ties, on both sides of the 30th row, with ids that sort differently as numbers and as text.
        for id in ["t10", "t9", "T1", "é", "e\u{301}2", "z"] {
            try add("new-" + id, updated: Self.now.addingTimeInterval(-3_600))
            try add("mid-" + id, updated: Self.now.addingTimeInterval(-20 * 3_600))
            try add("old-" + id, updated: Self.now.addingTimeInterval(-60 * 3_600))
        }
        // Dated in the future: they sort where they were first seen, tied with p5.
        for id in ["f2", "f1"] { try add(id, updated: Self.now.addingTimeInterval(90 * 86_400), seen: Self.now.addingTimeInterval(-5 * 3_600)) }
        // Not a date at all, withdrawn, and a newer version not fetched yet.
        blyg.items["p7"]?.document?.updated = "last Tuesday"
        blyg.items["p1"]?.document = nil
        blyg.items["p2"]?.version = 2

        let expected = before(blyg)
        #expect(expected.count == 70 + 18 + 2 - 2)
        #expect(blyg.posts() == expected)
        for limit in [0, 1, 5, 29, 30, 31, expected.count, 1_000] {
            #expect(blyg.posts(first: limit) == Array(expected.prefix(limit)), "the first \(limit)")
        }
    }

    @Test func onlyTheRowsAskedForAreMade() throws {
        let blyg = try Self.blyg(500)
        var made = 0
        let rows = blyg.posts(first: 30) { made += 1; return TimelineEntry(blyg: $0, document: $1, sortDate: $2) }
        #expect(rows.count == 30)
        #expect(made == 30)
    }

    // MARK: The page

    /// Makes a page's rows as the app does, noting what was asked for, and able to hold chosen builds.
    final class Builds: @unchecked Sendable {
        private let lock = NSLock()
        private var limits: [Int] = []
        private var holds: [Int: Hold] = [:]
        var asked: [Int] { lock.withLock { limits } }
        /// The `n`th build from the start, once it has read the posts, waits until the returned hold is released.
        func hold(_ n: Int) -> Hold {
            let hold = Hold()
            lock.withLock { holds[n] = hold }
            return hold
        }
        func build(_ blyg: SavedBlyg, _ limit: Int) -> [TimelineEntry] {
            let hold = lock.withLock { () -> Hold? in limits.append(limit); return holds[limits.count] }
            let rows = blyg.posts(first: limit)
            hold?.wait()
            return rows
        }
    }

    @Observable @MainActor final class Path { var routes: [Route] = [] }

    struct Host: View {
        @Bindable var path: Path
        var body: some View {
            NavigationStack(path: $path.routes) {
                BlygPostsView(origin: BlygPageTests.origin)
                    .navigationDestination(for: Route.self) { _ in Text("A post") }
            }
        }
    }

    /// The page of a saved blyg, on screen.
    @MainActor final class Page {
        let model: LibraryModel, builds = Builds(), fetcher = FakeFetcher(), path = Path()
        private let store = CountingStore()
        private let window: UIWindow

        init(_ blyg: SavedBlyg, holding: Int? = nil) async throws {
            try store.store.save(Library(blygs: [blyg]))
            let now = BlygPageTests.now
            model = LibraryModel(store: store, fetcher: fetcher, buildTimeline: { $0.timeline(now: now, reusing: $1) })
            let builds = self.builds
            hold = holding.map { builds.hold($0) }
            model.buildPosts = { builds.build($0, $1) }
            func scene() -> UIWindowScene? { UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first }
            await until { scene() != nil } // the tests can start before iOS has given the app one
            window = UIWindow(windowScene: try #require(scene()))
            window.rootViewController = UIHostingController(rootView: Host(path: path).environment(model))
            window.isHidden = false
        }

        var textSize: UIContentSizeCategory {
            get { window.traitCollection.preferredContentSizeCategory }
            set { window.traitOverrides.preferredContentSizeCategory = newValue }
        }

        /// The build held from the start, if any.
        let hold: Hold?

        /// What the blyg answers at its next refresh: nothing its phone doesn't have, or one post with these words.
        func publish(_ words: String? = nil, id: String = "fresh", version: Int = 1, title: String = "Window") {
            let stamp = BlygPageTests.now.addingTimeInterval(3_600).formatted(.iso8601)
            fetcher.set("https://window.example/blyg.json", .init(body: #"{"blyg":"0.4","title":"\#(title)"}"#))
            let entry = #"{"id":"\#(id)","kind":"fragment","version":\#(version),"updated":"\#(stamp)"}"#
            fetcher.set("https://window.example/items/index.json", .init(body: #"{"items":[\#(words == nil ? "" : entry)]}"#))
            fetcher.set("https://window.example/items/\(id).json", .init(body: """
                {"id":"\(id)","kind":"fragment","version":\(version),"page":"f/\(id)/","created":"\(stamp)","updated":"\(stamp)",\
                "content_html":"<p>\(words ?? "")</p><p><img src=\\"media/\(id).png\\"></p>"}
                """))
        }

        func close() async {
            window.isHidden = true
            window.rootViewController = nil
            await model.saveFinished()
            store.removeFiles()
        }

        private func views<T: UIView>(_ type: T.Type, in view: UIView) -> [T] {
            (view as? T).map { [$0] } ?? view.subviews.flatMap { views(type, in: $0) }
        }
        var list: UICollectionView? { views(UICollectionView.self, in: window).first }
        /// The posts listed: every row but the last, which is the end line or, until it's known, a spinner.
        var rows: Int { list.map { $0.numberOfSections == 0 ? 0 : $0.numberOfItems(inSection: 0) - 1 } ?? -1 }
        enum Ending { case spinner, count }
        /// What the last row is. Scrolls there to see it, so ask until it answers: rows take their real heights on the way.
        var ending: Ending? {
            guard let list, rows > 0 else { return nil }
            let last = IndexPath(item: rows, section: 0)
            list.scrollToItem(at: last, at: .bottom, animated: false)
            list.layoutIfNeeded()
            return list.cellForItem(at: last).map { views(UIActivityIndicatorView.self, in: $0).isEmpty ? .count : .spinner }
        }
    }

    /// None, one, a post short of a screenful, exactly one, and one more.
    @Test(arguments: [0, 1, 29, 30, 31]) func aPageOfAnySizeEndsWithEveryPost(count: Int) async throws {
        let page = try await Page(try Self.blyg(count))
        // With no posts, the one row says so, and there's no end line.
        await until { page.rows == count && (count == 0 || page.ending == .count) }
        #expect(page.rows == count)
        // A short list is known to be whole, and isn't made twice.
        #expect(page.builds.asked == (count < 30 ? [30] : [30, .max]))
        await page.close()
    }

    @Test func theRestTakeTheirPlaceWithoutMovingWhatIsBeingRead() async throws {
        let page = try await Page(try Self.blyg(200), holding: 2)
        await until { page.rows == 30 }
        // Until every post is there, the list ends in a spinner and gives no count.
        await until { page.ending == .spinner }

        let list = try #require(page.list)
        list.scrollToItem(at: IndexPath(item: 12, section: 0), at: .top, animated: false)
        list.layoutIfNeeded()
        await until { list.cellForItem(at: IndexPath(item: 12, section: 0)) != nil }
        let reading = list.indexPathsForVisibleItems.sorted()
        // The cells on screen are what a finger is on and what VoiceOver is reading: they must be the same ones after.
        let cells = reading.map { list.cellForItem(at: $0).map(ObjectIdentifier.init) }
        let offset = list.contentOffset
        let places = reading.map { list.layoutAttributesForItem(at: $0)?.frame }
        #expect(offset.y > 500)

        page.hold?.release()
        await until { page.rows == 200 }
        list.layoutIfNeeded()
        #expect(page.list === list)
        #expect(list.contentOffset == offset)
        #expect(list.indexPathsForVisibleItems.sorted() == reading)
        #expect(reading.map { list.cellForItem(at: $0).map(ObjectIdentifier.init) } == cells)
        #expect(reading.map { list.layoutAttributesForItem(at: $0)?.frame } == places)
        await until { page.ending == .count }
        #expect(page.hold?.gaveUp == false)
        await page.close()
    }

    /// A post opened from the first rows stays open when the rest are made, and they're there on the way back.
    @Test func aPostOpenedFromTheFirstRowsStaysOpen() async throws {
        let blyg = try Self.blyg(200)
        let page = try await Page(blyg, holding: 2)
        await until { page.rows == 30 }
        let post = Route.post(try #require(blyg.posts(first: 1).first))
        page.path.routes = [post]
        try await Task.sleep(for: .seconds(1)) // the push
        page.hold?.release()
        try await Task.sleep(for: .milliseconds(300))
        #expect(page.path.routes == [post])
        page.path.routes = []
        await until { page.rows == 200 }
        await until { page.ending == .count }
        #expect(page.hold?.gaveUp == false)
        await page.close()
    }

    /// A refresh brings a post while a build is under way: the first screenful (1) or the rest (2). The held build ends
    /// last, with its older posts, and must not replace the newer list.
    @Test(arguments: [1, 2]) func anOldBuildNeverLandsOnANewerOne(held: Int) async throws {
        let page = try await Page(try Self.blyg(200), holding: held)
        await until { page.hold?.wasReached == true && (held == 1 || page.rows == 30) }
        page.publish("Fresh.")
        await page.model.refresh(Self.origin)
        #expect(page.model.blyg(Self.origin)?.items.count == 201)
        await until { page.rows == 201 }
        page.hold?.release()
        try await Task.sleep(for: .milliseconds(300))
        #expect(page.rows == 201)
        #expect(page.hold?.gaveUp == false)
        #expect(page.builds.asked == (held == 1 ? [30, 30, .max] : [30, .max, .max]))
        await page.close()
    }

    /// Once every post is there, a refresh keeps them on screen until the new list is ready.
    @Test func aRefreshOfAnOpenPageKeepsItsRowsUntilTheNewOnesAreMade() async throws {
        let page = try await Page(try Self.blyg(200), holding: 3)
        await until { page.rows == 200 && page.ending == .count }
        page.publish("Fresh.")
        await page.model.refresh(Self.origin)
        await until { page.hold?.wasReached == true }
        #expect(page.rows == 200)
        await until { page.ending == .count }
        page.hold?.release()
        await until { page.rows == 201 }
        #expect(page.builds.asked == [30, .max, .max])
        #expect(page.hold?.gaveUp == false)
        await page.close()
    }

    /// The rows aren't made again for nothing: not on the way back from a post, which is to the same place in a long
    /// list, and not after a refresh that brings nothing or fails. A new name for the blyg is on every row, so it does.
    @Test func theRowsAreMadeAgainOnlyWhenTheBlygChanged() async throws {
        let blyg = try Self.blyg(200)
        let page = try await Page(blyg)
        await until { page.rows == 200 && page.ending == .count }
        let list = try #require(page.list)
        await until {
            list.scrollToItem(at: IndexPath(item: 150, section: 0), at: .top, animated: false)
            list.layoutIfNeeded()
            return list.cellForItem(at: IndexPath(item: 150, section: 0)) != nil
        }
        let offset = list.contentOffset
        page.path.routes = [.post(blyg.posts()[150])]
        try await Task.sleep(for: .seconds(1)) // the push
        page.path.routes = []
        try await Task.sleep(for: .seconds(1)) // and back
        #expect(page.list === list)
        #expect(list.contentOffset == offset)
        #expect(page.builds.asked == [30, .max])

        page.publish()
        await page.model.refresh(Self.origin)
        let refreshed = try #require(page.model.blyg(Self.origin)?.lastRefresh)
        page.fetcher.fail("window.example", with: .timedOut)
        await page.model.refresh(Self.origin)
        #expect(page.model.blyg(Self.origin)?.lastError != nil)
        #expect(page.model.blyg(Self.origin)?.lastRefresh == refreshed)
        try await Task.sleep(for: .milliseconds(300))
        #expect(page.builds.asked == [30, .max])
        #expect(list.contentOffset == offset)

        page.fetcher.fail("window.example", with: nil)
        page.publish(title: "Renamed")
        await page.model.refresh(Self.origin)
        await until { page.builds.asked == [30, .max, .max] }
        await page.close()
    }

    /// A row on screen is drawn again when its post changes, and when the text size does: it's skipped only while it's the same.
    @Test func aRowOnScreenFollowsItsPostAndTheTextSize() async throws {
        let page = try await Page(try Self.blyg(3)) // so that all are on screen, wherever the changed one sorts
        await until { page.rows == 3 }
        let list = try #require(page.list)
        func height(_ row: Int) -> CGFloat { list.layoutIfNeeded(); return list.cellForItem(at: IndexPath(item: row, section: 0))?.frame.height ?? 0 }
        await until { height(0) > 0 && height(1) > 0 }
        let before = height(0)
        #expect(height(1) == before)

        page.publish(String(repeating: "Now with much more to say. ", count: 20), id: "p0", version: 2)
        await page.model.refresh(Self.origin)
        await until { page.model.blyg(Self.origin)?.items["p0"]?.document?.version == 2 }
        // More words: its row grows, and the others don't.
        let changed = try #require(page.model.blyg(Self.origin)?.posts().firstIndex { $0.document.id == "p0" })
        let other = changed == 0 ? 1 : 0
        await until { height(changed) > before + 40 }
        #expect(height(other) == before)

        page.textSize = .accessibilityExtraLarge
        await until { height(other) > before + 10 }
        await page.close()
    }
}
