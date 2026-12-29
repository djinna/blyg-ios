import SwiftUI
import Testing
import WebKit
@testable import Blyg

/// The next post's web view is made ahead, and used once. Whatever a post was promised before, it still has.
@Suite("The next post's web view, made ahead", .serialized)
@MainActor struct SparePostPageTests {
    private let center = NotificationCenter()

    private func ready() async -> SparePostPage {
        let page = SparePostPage(delay: .zero, center: center)
        page.start()
        await waitForSpare(page)
        return page
    }

    private func waitForSpare(_ page: SparePostPage) async {
        await until { page.spare.map { self.process($0) > 0 && !$0.isLoading } ?? false }
    }

    /// The web process behind a view, 0 when it has none.
    private func process(_ view: WKWebView) -> Int32 { (view.value(forKey: "_webProcessIdentifier") as? Int32) ?? 0 }

    @Test func everyPostHasAViewAStoreAndAProcessOfItsOwn() async {
        let page = await ready()
        var posts: [WKWebView] = []
        for _ in 0..<3 {
            await waitForSpare(page)
            let spare = page.spare, post = page.take()
            #expect(post === spare, "the view made ahead is the one used")
            #expect(page.spare == nil, "and it's used once")
            posts.append(post)
        }
        #expect(Set(posts.map(ObjectIdentifier.init)).count == 3)
        #expect(Set(posts.map { ObjectIdentifier($0.configuration.websiteDataStore) }).count == 3)
        #expect(posts.allSatisfy { !$0.configuration.websiteDataStore.isPersistent })
        #expect(Set(posts.map(process)).count == 3)
    }

    @Test func aPostOpenedBeforeTheSpareIsReadyGetsANewView() async {
        let page = SparePostPage(delay: .seconds(600), center: center)
        page.start()
        let first = page.take(), second = page.take()
        #expect(first !== second)
        #expect(!first.configuration.websiteDataStore.isPersistent)
    }

    @Test func theSpareIsNeverOnScreenOrInTheAccessibilityTree() async {
        let page = await ready()
        #expect(page.spare?.superview == nil)
        #expect(page.spare?.window == nil)
    }

    @Test(arguments: [UIApplication.didReceiveMemoryWarningNotification, UIApplication.didEnterBackgroundNotification])
    func theSpareIsLetGo(on notice: Notification.Name) async {
        let page = await ready()
        weak let view = page.spare
        center.post(name: notice, object: nil)
        #expect(page.spare == nil)
        await until { view == nil }
        try? await Task.sleep(for: .milliseconds(200))
        #expect(page.spare == nil, "nothing makes another until it's needed")
        if notice == UIApplication.didEnterBackgroundNotification {
            _ = page.take()
            try? await Task.sleep(for: .milliseconds(200))
            #expect(page.spare == nil, "nor in the background")
            center.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        } else {
            _ = page.take()
        }
        await waitForSpare(page)
    }

    @Test func aSpareWhoseProcessIOSEndsIsNotHandedOut() async throws {
        let page = await ready()
        let view = try #require(page.spare)
        kill(process(view), SIGKILL)
        await until { page.spare == nil }
        #expect(page.take() !== view)
    }

    @Test func aPostOpenedWhileTheSpareIsStillStartingShows() async {
        let shared = SparePostPage.shared
        _ = shared.take()
        await until { shared.spare != nil }
        let spare = shared.spare, post = OpenPost(page("x"))
        #expect(post.web === spare)
        await post.shows(1)
        #expect(post.web.url == OpenPost.origin)
        #expect(post.web.backForwardList.backList.isEmpty)
    }

    /// The process can end just as the post is opened, before WebKit has said so.
    @Test func aPostOpenedAsTheSparesProcessEndsStillShows() async throws {
        let shared = SparePostPage.shared
        shared.start()
        await waitForSpare(shared)
        kill(process(try #require(shared.spare)), SIGKILL)
        let post = OpenPost(page("x"))
        await post.shows(1)
        #expect(post.web.url == OpenPost.origin)
    }

    /// The same for a post being read, which stayed blank before (it starts again from its top). A page that ends its process again at once is left alone.
    @Test func aPostWhoseProcessEndsComesBackOnce() async throws {
        let post = OpenPost(page("x"))
        await post.shows(1)
        let first = process(post.web)
        kill(first, SIGKILL)
        await until { self.process(post.web) > 0 && self.process(post.web) != first && post.web.title == "v1" && !post.web.isLoading }
        let second = process(post.web)
        try #require(second > 0 && second != first) // 0 would end the tests themselves
        kill(second, SIGKILL)
        try await Task.sleep(for: .seconds(2))
        #expect(post.web.title != "v1")
    }

    // MARK: What a post opened with the spare may and may not do

    /// Opens a post in the app's own spare, once there is one.
    private func openWarm(_ html: String, from origin: URL = OpenPost.origin, style: UIUserInterfaceStyle = .light, open: @escaping (URL) -> Void = { _ in }) async -> OpenPost {
        let shared = SparePostPage.shared
        shared.start()
        await waitForSpare(shared)
        let spare = shared.spare, post = OpenPost(html, from: origin, style: style, open: open)
        #expect(post.web === spare)
        return post
    }

    private func page(_ body: String, css: String = "") -> String {
        "<!doctype html><html><head><title>v1</title><meta name=\"viewport\" content=\"width=device-width, initial-scale=1\"><style>\(css)</style></head><body>\(body)"
            + String(repeating: "<p>Words to read, line after line, down the page.</p>", count: 60) + "</body></html>"
    }

    @Test func scriptsFramesAndStoredCookiesStayOff() async throws {
        let post = await openWarm(page("<script>document.title = 'ran'</script><iframe srcdoc=\"<p>frame</p>\"></iframe><p id=\"a\" onclick=\"document.title='ran'\">x</p>"))
        await post.shows(1)
        #expect(!post.web.configuration.defaultWebpagePreferences.allowsContentJavaScript)
        #expect(post.web.title == "v1")
        #expect(await post.web.configuration.websiteDataStore.httpCookieStore.allCookies().isEmpty)
        #expect(try await post.web.evaluateJavaScript("document.querySelector('iframe').contentDocument?.body?.innerText ?? ''") as? String == "")
    }

    /// The spare had an empty page in it first, which the reader can't go back to and which gives the post no more room.
    @Test func theNavigationRulesAreTheSame() async throws {
        var opened: [URL] = []
        let post = await openWarm(page("<a id=\"out\" href=\"https://other.example/x\">out</a><a id=\"tel\" href=\"tel:123\">call</a>")) { opened.append($0) }
        await post.shows(1)
        #expect(post.web.url == OpenPost.origin)
        #expect(!post.web.canGoBack && post.web.backForwardList.backList.isEmpty)
        _ = try await post.web.evaluateJavaScript("document.getElementById('out').click(); 1")
        await until { !opened.isEmpty }
        _ = try await post.web.evaluateJavaScript("document.getElementById('tel').click(); 1")
        for elsewhere in ["https://other.example/", "about:blank"] {
            _ = try await post.web.evaluateJavaScript("location.href = '\(elsewhere)'; 1")
            await post.settles()
        }
        #expect(opened == [URL(string: "https://other.example/x")!])
        #expect(post.web.url == OpenPost.origin)
        #expect(post.web.title == "v1")
    }

    /// Seen by the width of a line, which is a fixed-width font's until the app's own arrives. The size is set because WebKit
    /// draws "monospace" on its own smaller than "monospace" after another font, and the widths would always differ.
    /// The page is an http one: WebKit doesn't ask for these fonts from an https page, in a new web view either.
    @Test func fontsComeFromTheApp() async throws {
        let post = await openWarm(page("<span id=\"ours\">William</span><br><span id=\"plain\">William</span>",
                                       css: BundledFonts.fontFace(for: .geist) + "span { font: 16px monospace } #ours { font-family: '\(BundledFonts.cssFamily)', monospace }"),
                                  from: URL(string: "http://sample.example/")!)
        await post.shows(1)
        var widths: [Double] = [0, 0]
        for _ in 0..<100 where widths[0] == widths[1] {
            widths = try await post.web.evaluateJavaScript("['ours', 'plain'].map(id => document.getElementById(id).getBoundingClientRect().width)") as? [Double] ?? widths
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(widths[0] != widths[1])
    }

    /// The spare is made in light, and the post opened in dark.
    @Test func darkModeIsReadWhenThePostIsOpened() async throws {
        let post = await openWarm(page("x", css: "body{color:rgb(1,2,3)} @media (prefers-color-scheme: dark){body{color:rgb(4,5,6)}}"), style: .dark)
        await post.shows(1)
        #expect(try await post.web.evaluateJavaScript("getComputedStyle(document.body).color") as? String == "rgb(4, 5, 6)")
    }

    @Test func aPostNotYetReadHasNoBackgroundOfItsOwn() async {
        let shared = SparePostPage.shared
        shared.start()
        await waitForSpare(shared)
        #expect(shared.spare?.isOpaque == false)
        #expect(shared.spare?.backgroundColor == .clear)
    }

    @Test func nothingIsKeptOfAClosedPost() async {
        let page = await ready()
        weak var view: WKWebView?
        do {
            let post = page.take()
            view = post
            post.loadHTMLString(self.page("x"), baseURL: OpenPost.origin)
        }
        await until { view == nil }
    }
}
