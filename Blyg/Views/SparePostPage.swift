import UIKit
import WebKit

/// The next post's web view, made ahead. WebKit starts up to three processes behind a new web view (one for the page, one
/// for the network, one that draws), and a post's words used to wait for them. Each view made here is used once, so every
/// post still has a web view, a data store and a web process of its own, and nothing passes from one post to the next.
final class SparePostPage: NSObject, WKNavigationDelegate {
    static let shared = SparePostPage()

    /// Never in a window, so never on screen or in the accessibility tree.
    private(set) var spare: WKWebView?
    /// How long to leave the app to itself first: after it comes to the front, and after a post is opened.
    private let delay: Duration
    private var coming: Task<Void, Never>?
    private var isInFront = false

    init(delay: Duration = .seconds(1), center: NotificationCenter = .default) {
        self.delay = delay
        super.init()
        center.addObserver(self, selector: #selector(cameToFront), name: UIApplication.didBecomeActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(wentToBackground), name: UIApplication.didEnterBackgroundNotification, object: nil)
        center.addObserver(self, selector: #selector(shortOfMemory), name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
    }

    /// Once, when the app's first screen is up.
    func start() {
        if UIApplication.shared.applicationState == .active { cameToFront() }
    }

    /// The spare, or a new web view, as when there's no spare yet.
    func take() -> WKWebView {
        let view = spare ?? PostWebView.newView()
        spare = nil
        view.navigationDelegate = nil
        makeSoon()
        return view
    }

    @objc private func cameToFront() {
        isInFront = true
        makeSoon()
    }

    @objc private func wentToBackground() {
        isInFront = false
        drop()
    }

    /// The next one is made when a post is opened or the app comes back to the front.
    @objc private func shortOfMemory() { drop() }

    private func drop() {
        coming?.cancel()
        spare = nil
    }

    private func makeSoon() {
        guard isInFront else { return }
        coming?.cancel()
        coming = Task { [weak self, delay] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            // The default mode doesn't run while a finger is scrolling, so this never makes a scroll stutter.
            RunLoop.main.perform(inModes: [.default]) { MainActor.assumeIsolated { self?.make() } }
        }
    }

    private func make() {
        guard isInFront, spare == nil else { return }
        let view = PostWebView.newView()
        view.navigationDelegate = self
        view.frame = CGRect(x: 0, y: 0, width: 100, height: 100) // any size will do: a view without one draws nothing
        view.loadHTMLString("", baseURL: nil) // an empty page, which is what starts the processes
        spare = view
    }

    /// Drawing one point of the empty page ties the process that draws to the spare. It would otherwise end when no post
    /// is open, and the next post would wait a third of a second for a new one.
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        let onePoint = WKSnapshotConfiguration()
        onePoint.rect = CGRect(x: 0, y: 0, width: 1, height: 1)
        webView.takeSnapshot(with: onePoint) { _, _ in }
    }

    /// iOS may end an idle page's process to have its memory. A spare without one is no quicker than a new view.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        if webView === spare { spare = nil }
    }
}
