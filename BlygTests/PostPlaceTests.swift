import Network
import SwiftUI
import Testing
import WebKit
@testable import Blyg

/// A post's page is loaded again when its cards, its quotes' pages or its reply's page arrive. The reader keeps their
/// place through all of them, however slow the post's pictures are.
@Suite("The reader's place in a post", .serialized)
@MainActor struct PostPlaceTests {
    @Test func twoReloadsBeforeThePicturesArriveKeepThePlace() async throws {
        let pictures = try await StuckPictures(), post = OpenPost(words(1, pictures))
        try await post.opens(at: 500)
        post.reload(words(2, pictures))
        await post.shows(2)
        post.reload(words(3, pictures))
        await post.shows(3)
        await post.settles()
        #expect(post.web.isLoading, "the pictures are still on their way")
        #expect(post.y == 500)
        pictures.giveUp()
        await until { !post.web.isLoading }
        await post.settles()
        #expect(post.y == 500)
    }

    @Test func reloadsInQuickSuccessionKeepThePlace() async throws {
        let pictures = try await StuckPictures(), post = OpenPost(words(1, pictures))
        try await post.opens(at: 500)
        for version in 2...5 { post.reload(words(version, pictures)) }
        await post.shows(5)
        await post.settles()
        #expect(post.y == 500)
    }

    /// The reader's own scrolling after a reload stands, when the pictures arrive and through the next reload.
    @Test(arguments: [true, false]) func aReaderWhoScrollsAfterAReloadIsNotPulledBack(byFinger: Bool) async throws {
        let pictures = try await StuckPictures(), post = OpenPost(words(1, pictures))
        try await post.opens(at: 500)
        post.reload(words(2, pictures))
        await post.shows(2)
        await post.settles()
        await post.scroll(to: 900, byFinger: byFinger)
        await post.settles()
        #expect(post.y == 900)
        post.reload(words(3, pictures))
        await post.shows(3)
        await post.settles()
        #expect(post.y == 900)
        pictures.giveUp()
        await until { !post.web.isLoading }
        await post.settles()
        #expect(post.y == 900)
    }

    /// Going back to the top is a choice too.
    @Test func aReaderWhoGoesBackToTheTopStaysThere() async throws {
        let pictures = try await StuckPictures(), post = OpenPost(words(1, pictures))
        try await post.opens(at: 500)
        post.reload(words(2, pictures))
        await post.shows(2)
        await post.settles()
        await post.scroll(to: post.top, byFinger: true)
        pictures.giveUp()
        await until { !post.web.isLoading }
        await post.settles()
        #expect(post.y == post.top)
    }

    /// Until the page is long enough to have the place, the reader may already be reading what there is.
    @Test func aReaderWhoScrollsAShorterPageIsNotMovedWhenItGrows() async throws {
        let pictures = try await StuckPictures(), post = OpenPost(words(1, pictures))
        try await post.opens(at: 3000)
        post.reload(words(2, pictures, lines: 40))
        await post.shows(2)
        await post.settles()
        await post.scroll(to: 200, byFinger: true)
        pictures.giveUp()
        await until { !post.web.isLoading }
        await post.settles()
        #expect(post.y == 200)
    }

    @Test func aShortPageInBetweenDoesNotLoseThePlace() async throws {
        let pictures = try await StuckPictures(), post = OpenPost(words(1, pictures))
        try await post.opens(at: 3000)
        post.reload(words(2, pictures, lines: 40))
        await post.shows(2)
        await post.settles()
        #expect(post.y == post.top)
        post.reload(words(3, pictures))
        await post.shows(3)
        await post.settles()
        #expect(post.web.isLoading)
        #expect(post.y == 3000)
    }

    @Test func aPageThatTurnsOutShorterEndsAtItsEnd() async throws {
        let pictures = try await StuckPictures(), post = OpenPost(words(1, pictures))
        try await post.opens(at: 3000)
        post.reload(words(2, pictures, lines: 40))
        await post.shows(2)
        pictures.giveUp()
        await until { !post.web.isLoading }
        await post.settles()
        #expect(abs(post.y - post.bottom) < 1)
    }

    @Test func aPostNotYetScrolledStaysAtItsTop() async throws {
        let pictures = try await StuckPictures(), post = OpenPost(words(1, pictures))
        await post.shows(1)
        post.reload(words(2, pictures))
        await post.shows(2)
        await post.settles()
        #expect(post.y == post.top)
        await post.scroll(to: 700)
        pictures.giveUp()
        await until { !post.web.isLoading }
        await post.settles()
        #expect(post.y == 700)
    }

    /// A page with nothing to wait for can finish loading before it's laid out.
    @Test func aPageWithoutPicturesKeepsThePlaceEachTime() async throws {
        let pictures = try await StuckPictures()
        pictures.giveUp()
        let post = OpenPost(words(1, pictures))
        try await post.opens(at: 500)
        for version in 2...12 {
            post.reload(words(version, pictures))
            await post.shows(version)
            await post.settles()
            #expect(post.y == 500, "reload \(version)")
        }
    }

    private func words(_ version: Int, _ pictures: StuckPictures, lines: Int = 200) -> String {
        "<!doctype html><html><head><title>v\(version)</title><meta name=\"viewport\" content=\"width=device-width, initial-scale=1\"></head><body>"
            + String(repeating: "<p>Words to read, line after line, down the page.</p>", count: lines)
            + "<img src=\"\(pictures.url)?\(version)\"></body></html>"
    }
}

/// A post's web view in a window of its own.
@MainActor final class OpenPost {
    static let origin = URL(string: "https://sample.example/")!
    let window: UIWindow
    let web: WKWebView
    private let host: UIHostingController<PostWebView>

    init(_ html: String, from origin: URL = OpenPost.origin, style: UIUserInterfaceStyle = .light, open: @escaping (URL) -> Void = { _ in }) {
        host = UIHostingController(rootView: PostWebView(html: html, baseURL: origin, open: open))
        window = UIWindow(windowScene: UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first!)
        window.overrideUserInterfaceStyle = style
        window.rootViewController = host
        window.isHidden = false
        host.view.layoutIfNeeded()
        web = Self.webView(in: host.view)!
    }

    isolated deinit { window.isHidden = true }

    var y: CGFloat { web.scrollView.contentOffset.y }
    var top: CGFloat { -web.scrollView.adjustedContentInset.top }
    var bottom: CGFloat { web.scrollView.contentSize.height + web.scrollView.adjustedContentInset.bottom - web.scrollView.bounds.height }

    func reload(_ html: String) {
        host.rootView = PostWebView(html: html, baseURL: Self.origin, open: { _ in })
        host.view.layoutIfNeeded()
    }

    /// Waits for the page with this version in its title, laid out.
    func shows(_ version: Int) async {
        await until { self.web.title == "v\(version)" && self.web.scrollView.contentSize.height > self.web.bounds.height }
    }

    /// The first page, with the reader at a place in it. On a busy phone a page is laid out in parts, and WebKit moves
    /// to its top after the first of them, which would undo a scroll made before that. So this waits for it, then checks.
    func opens(at y: CGFloat) async throws {
        await shows(1)
        await settles()
        await scroll(to: y)
        try #require(self.y == y, "the reader is at their place before anything is loaded again")
    }

    /// Lets what WebKit has already begun reach the screen: two presented updates, and the main actor's own queue after
    /// them. A snapshot waits for the screen, however long a busy phone takes over it.
    func settles() async {
        let onePoint = WKSnapshotConfiguration()
        onePoint.rect = CGRect(x: 0, y: 0, width: 1, height: 1)
        for _ in 0..<2 {
            _ = try? await web.evaluateJavaScript("document.body.offsetHeight")
            _ = try? await web.takeSnapshot(configuration: onePoint)
            try? await Task.sleep(for: .milliseconds(150))
        }
    }

    /// As a finger does, or as VoiceOver and a keyboard do: with no drag.
    func scroll(to y: CGFloat, byFinger: Bool = false) async {
        if byFinger { web.scrollView.delegate?.scrollViewWillBeginDragging?(web.scrollView) }
        web.scrollView.setContentOffset(CGPoint(x: 0, y: y), animated: false)
        await settles()
    }

    static func webView(in view: UIView) -> WKWebView? {
        (view as? WKWebView) ?? view.subviews.lazy.compactMap { webView(in: $0) }.first
    }
}

/// Pictures on a server on this phone that takes the call and never answers, until it gives up.
@MainActor final class StuckPictures {
    private let listener: NWListener
    private var calls: [NWConnection] = []
    private var gaveUp = false
    private(set) var url = ""

    init() async throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [weak self] call in
            MainActor.assumeIsolated {
                guard let self, !self.gaveUp else { return call.cancel() }
                call.start(queue: .main)
                self.calls.append(call)
            }
        }
        listener.start(queue: .main)
        await until { self.listener.port.map { $0.rawValue > 0 } ?? false }
        url = "https://127.0.0.1:\(listener.port?.rawValue ?? 1)/picture.jpg"
    }

    func giveUp() {
        gaveUp = true
        calls.forEach { $0.cancel() }
        listener.cancel()
    }
}
