import SwiftUI
import Testing
import UIKit
@testable import Blyg

/// A change to the library that changes no post draws no row of the feed again. A plain feed's rows have a long-press menu
/// that asks the model whether there's a blyg to reply from: asked in the row, each blyg that refreshed drew all 200 rows.
@Suite(.serialized) @MainActor
struct FeedRowRedrawTests {
    /// Not a fixture's address: other suites show rows at the same time, and only this feed's are counted.
    static let feed = URL(string: "https://redraws.example/feed.xml")!

    final class Counts {
        var rows = 0
        /// A view that does watch the library: once it has been drawn after a change, the change has reached the rows too.
        var watcher = 0
    }

    struct Watcher: View {
        @Environment(LibraryModel.self) private var model
        let counts: Counts

        var body: some View {
            let _ = (model.library.blygs.count, model.loadProblem)
            let _ = counts.watcher += 1
            Color.clear.frame(height: 1)
        }
    }

    /// The feed on screen, with two entries of a plain feed among its rows, once it has stopped drawing.
    private func shown(_ model: LibraryModel, _ counts: Counts) async throws -> UIWindow {
        func scene() -> UIWindowScene? { UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first }
        await until { scene() != nil } // the tests can start before iOS has given the app one
        PostLink.drawn = { if $0.origin == Self.feed { counts.rows += 1 } }
        let window = UIWindow(windowScene: try #require(scene()))
        window.rootViewController = UIHostingController(rootView: VStack(spacing: 0) {
            Watcher(counts: counts)
            NavigationStack { TimelineScreen(showingAdd: .constant(false), addingMine: .constant(false), showingComposer: .constant(false)) }
        }.environment(model))
        window.isHidden = false
        await until { counts.rows >= 2 && counts.watcher > 0 }
        await settle(counts)
        return window
    }

    private func settle(_ counts: Counts) async {
        var last = (-1, -1)
        while last != (counts.rows, counts.watcher) {
            last = (counts.rows, counts.watcher)
            try? await Task.sleep(for: .milliseconds(200))
        }
    }

    /// Waits until SwiftUI leaves out rows that haven't changed. It works out in the background how to compare what a view is
    /// given with what it was given before, and until it has, every redraw of the screen draws every row: for seconds on a
    /// busy Mac. So the screen is told of a change to something that it shows and no row does, until that draws no row.
    /// A row that watches the library isn't let off by this: what the test then changes still draws it.
    private func rowsAreCompared(_ model: LibraryModel, _ counts: Counts) async -> Bool {
        let deadline = ContinuousClock.now + .seconds(120)
        while ContinuousClock.now < deadline {
            let (rows, watched) = (counts.rows, counts.watcher)
            model.withMutation(keyPath: \.loadProblem) {}
            await until { counts.watcher > watched }
            await settle(counts)
            if counts.rows == rows { return true }
        }
        return false
    }

    @Test func aChangeToTheLibraryDrawsNoRowOfAPlainFeedAgain() async throws {
        let fetcher = FakeFetcher.sample()
        fetcher.set(Self.feed.absoluteString, .init(body: Fixtures.plainFeed))
        let transport = FakeTransport(["GET https://sample.example/api/capabilities": (200, SandboxResponses.capabilities)])
        let model = LibraryModel(inMemoryWith: fetcher, transport: transport)
        try await model.add(Self.feed.absoluteString)
        try await model.add("sample.example")
        let counts = Counts()
        let window = try await shown(model, counts)
        defer { window.isHidden = true; PostLink.drawn = nil }
        #expect(model.timeline.filter { $0.feedLink != nil }.count == 2)
        try #require(await rowsAreCompared(model, counts), "for two minutes, each redraw of the screen drew its rows too")

        var before = counts.rows, watched = counts.watcher
        await model.refresh(Self.feed)
        await until { counts.watcher > watched }
        await settle(counts)
        #expect(counts.rows == before, "a refresh with nothing new")

        (before, watched) = (counts.rows, counts.watcher)
        try await model.connect(Fixtures.origin, token: "secret") // what the menu asks about
        await until { counts.watcher > watched }
        await settle(counts)
        #expect(!model.postingBlygs.isEmpty)
        #expect(counts.rows == before, "a blyg to post to, connected")
    }
}
