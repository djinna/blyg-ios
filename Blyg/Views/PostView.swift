import SwiftUI
import WebKit

struct PostView: View {
    /// The row that was opened.
    let row: TimelineEntry
    /// The same post whole, when the row is from a Studio's feed, which shows less than a post's page does.
    @State private var whole: ItemDocument?
    @Environment(LibraryModel.self) private var model
    @Environment(\.openURL) private var openURL
    @Environment(\.theme) private var theme
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var replying = false
    @State private var linked: [LinkedPost]?
    @State private var replyPage: URL?
    @State private var quotePages: [LinkedPosts.Candidate: URL] = [:]
    /// The owner's own post from Studio's feed couldn't be read whole, which alone carries the version a reply names.
    @State private var wholeUnread = false

    init(entry: TimelineEntry) { row = entry }

    private var entry: TimelineEntry {
        var entry = row
        if let whole { entry.document = whole }
        return entry
    }

    /// The post as a reply target: what Reply sends as `stubOf`.
    private var replyTarget: ReplyTarget {
        ReplyTarget(origin: entry.origin, id: entry.document.id, version: entry.document.version,
                    blygTitle: entry.blygTitle, excerpt: entry.excerpt, page: pageURL, byURL: entry.isFeed)
    }

    /// `-quotePassage <words>` with -openReply (DEBUG): the reply opens quoting those words, for screenshots.
    private static var launchPassage: String? {
        #if DEBUG
        LaunchFlags.value(after: LaunchFlags.quotePassage)
        #else
        nil
        #endif
    }

    /// Nil for a draft or a private post of the owner's: nobody can open one.
    private var pageURL: URL? { entry.notPublic == nil ? BlygURL.page(for: entry.document, origin: entry.origin) : nil }

    /// Asked only when the row doesn't hold the whole post already. Its versions come last: Studio asks the post's blyg for them.
    private func loadWhole() async {
        guard let found = await model.fullDocument(for: row) else {
            wholeUnread = !Task.isCancelled && entry.document.version < 1
            return
        }
        wholeUnread = false
        if found.version != whole?.version || found.contentHTML != whole?.contentHTML { whole = found }
        guard found.version > 1, found.changelog.isEmpty else { return }
        let versions = await model.versionHistory(of: row)
        if !versions.isEmpty { whole?.changelog = versions }
    }

    /// A tapped link. The post's own address, under the post, leads out to the web: the app's link handler would
    /// only open this same post again.
    private func follow(_ url: URL) {
        if let pageURL, LinkedPosts.samePage(url, pageURL) { openInSafari(url) } else { openURL(url) }
    }

    private func quoteSource(origin: URL, id: String) -> QuoteSources.Source {
        model.quoteSource(LinkedPosts.Candidate(origin: origin, id: id, href: nil), in: entry.document, origin: entry.origin,
                          pages: quotePages)
    }

    var body: some View {
        PostWebView(html: PostPage.html(for: entry, pageURL: pageURL, theme: theme, quoteSource: quoteSource,
                                        linked: entry.isFeed ? [] : linked ?? model.savedLinkedPosts(for: entry.document, origin: entry.origin),
                                        replyPage: replyPage ?? model.knownReplyPage(for: entry.document)),
                    baseURL: entry.origin, open: follow)
        // Cards from blygs this phone doesn't hold arrive a moment later; the web view keeps its scroll position.
        // A feed entry is never a source of cards (§13.6): its links are the feed's own, not blyg posts.
        .task(id: entry.document.contentHTML) { if !entry.isFeed { linked = await model.linkedPosts(for: entry.document, origin: entry.origin) } }
        .task(id: entry.document.stubOf) { replyPage = await model.replyPage(for: entry.document) }
        .task(id: entry.document.contentHTML) { if !entry.isFeed { quotePages = await model.quotePages(for: entry.document, origin: entry.origin) } }
        .task(id: row.id) { await loadWhole() }
        .accessibilityIdentifier("postWebView")
        .background(theme.page.ignoresSafeArea())
        .safeAreaInset(edge: .bottom) {
            if wholeUnread, !model.postingBlygs.isEmpty, entry.notPublic == nil, entry.document.version < 1 { whyNoReply }
        }
        .sheet(isPresented: $replying) {
            // The author's own words: a quote baked into the post (§10) is someone else's, so it isn't offered.
            // A feed entry's reply is a {url} stub (§13.6), and Studio quotes only from a blyg it subscribes to.
            ComposerView(replyTo: replyTarget,
                         passageText: entry.isFeed ? "" : HTMLText.textContent(from: HTMLText.withoutTransclusions(entry.document.contentHTML).html),
                         passage: Self.launchPassage)
        }
        #if DEBUG
        .task { if LaunchFlags.has(LaunchFlags.openReply) { replying = true } }
        #endif
        .navigationTitle(entry.blygTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !model.postingBlygs.isEmpty && entry.notPublic == nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { replying = true } label: { Label("Reply", systemImage: "arrowshape.turn.up.left") }
                        // A reply names the version it answers, which the owner's own post in Studio's feed has only once it's read whole.
                        .disabled(entry.document.version < 1)
                        .accessibilityIdentifier("replyButton")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    if let pageURL {
                        ShareLink(item: pageURL)
                        Button { openInSafari(pageURL) } label: { Label("Open in Safari", systemImage: "safari") }
                    }
                    if model.isConnected(entry.origin) {
                        // Studio's own editor does what this app doesn't: edits, threads, pins, withdrawal.
                        Button { openURL(BlygURL.studioEditor(id: entry.document.id, origin: entry.origin)) } label: {
                            Label("Edit in Studio", systemImage: "slider.horizontal.3")
                        }
                    }
                } label: {
                    Label("More", systemImage: "ellipsis")
                }
                .accessibilityIdentifier("postMoreMenu")
            }
        }
    }

    private var whyNoReply: some View {
        // Beside the words, the button leaves them a column one word wide at the largest sizes.
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
        return layout {
            Text("Reply is off: your Studio didn't send this post whole, and a reply names the version it answers.")
                .font(.footnote)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Try again") {
                wholeUnread = false
                Task { await loadWhole() }
            }
            .font(.footnote.weight(.semibold))
            .accessibilityIdentifier("retryWholePost")
        }
        .padding(12)
        .background(.bar)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("replyNeedsWholePost")
    }
}

/// Builds the post page. Item HTML is arbitrary, so it's shown in a web view with JavaScript off;
/// everything this app adds around it is escaped text. Layout follows Studio's item page: the apparatus
/// (blyg, author, dates) above the post, the version history and permalink below it.
nonisolated enum PostPage {
    static func html(for entry: TimelineEntry, pageURL: URL?, theme: Theme,
                     quoteSource: (URL, String) -> QuoteSources.Source = { origin, _ in .init(title: origin.host() ?? "") },
                     linked: [LinkedPost] = [], replyPage: URL? = nil) -> String {
        let document = entry.document
        let posted = formatted(document.created)
        let updated = formatted(document.updated)
        var byline: [String] = []
        if let name = document.author?.name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            byline.append(HTMLText.escape(name))
        }
        if let posted { byline.append(posted) }
        if document.version > 1, let updated, updated != posted { byline.append("updated \(updated)") }
        let kind = document.kind == ItemKind.thread.rawValue ? "<span class=\"kind\">Thread</span> · " : ""
        var replying = ""
        if let reply = document.stubOf {
            // The citation is the replier's own label, frozen when they replied (§5.9): shown as theirs, never as verified.
            let label = HTMLText.escape(reply.label)
            let target = (replyPage ?? reply.link).map { "<a href=\"\(HTMLText.escape($0.absoluteString))\">\(label)</a>" } ?? label
            let excerpt = reply.cited?.excerpt?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            replying = "<p class=\"replying\">Replying to \(target)</p>" + (excerpt.isEmpty ? "" : "<p class=\"cited\">\(HTMLText.escape(excerpt))</p>")
        }

        var history = ""
        if document.version > 1 || !document.pinnedVersions.isEmpty {
            let latestNote = document.changelog.first { $0.version == document.version }?.note?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let rows = document.changelog.sorted { $0.version > $1.version }.map { change -> String in
                var line = "v\(change.version)"
                if let at = formatted(change.at) { line += " · \(at)" }
                if let note = change.note?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty {
                    line += " — <em>\(HTMLText.escape(note))</em>"
                }
                if change.pinned == true { line += " · pinned" }
                return "<li>\(line)</li>"
            }.joined()
            // Notes are text only. Older versions aren't linked: only pinned ones are ever served (§8.4).
            let note = latestNote.flatMap { $0.isEmpty ? nil : "<p class=\"note\">\(HTMLText.escape($0))</p>" } ?? ""
            history = "<section class=\"history\" aria-label=\"Versions\"><p>Version \(document.version) of \(document.version)</p>\(note)<ol>\(rows)</ol></section>"
        }

        let permalink = pageURL.map { url -> String in
            let shown = (url.host() ?? "") + url.path()
            return "<p class=\"permalink\"><a href=\"\(HTMLText.escape(url.absoluteString))\">\(HTMLText.escape(shown))</a></p>"
        } ?? ""

        return """
        <!doctype html><html><head><meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <meta http-equiv="Content-Security-Policy" content="script-src 'none'; object-src 'none'; frame-src 'none'; form-action 'none'">
        <style>\(theme.css)</style></head><body>
        <header class="apparatus"><p class="blyg">\(kind)\(HTMLText.escape(entry.blygTitle))</p><p>\(byline.joined(separator: " · "))</p>\(replying)</header>
        <article>\(QuoteSources.annotate(document.contentHTML, ownOrigin: entry.origin, describe: quoteSource))</article>
        \(cards(linked))<footer>\(history)\(permalink)</footer>
        </body></html>
        """
    }

    /// Quote cards for the blyg posts this one links to: plain, escaped text only, never the linked post's HTML or images.
    static func cards(_ posts: [LinkedPost]) -> String {
        guard !posts.isEmpty else { return "" }
        let items = posts.map { post -> String in
            var meta: [String] = []
            if post.kind == ItemKind.thread.rawValue { meta.append("<span class=\"kind\">Thread</span>") }
            meta.append(HTMLText.escape(post.blygTitle))
            if let author = post.author, author != post.blygTitle { meta.append(HTMLText.escape(author)) }
            if let date = BlygDate.parse(post.updated)?.formatted(date: .abbreviated, time: .omitted) { meta.append(date) }
            let text = post.withdrawn ? "<span class=\"card-text gone\">Withdrawn by its author.</span>"
                : "<span class=\"card-text\">\(HTMLText.escape(post.excerpt))</span>"
            return "<a class=\"card\" href=\"\(HTMLText.escape(post.link.absoluteString))\"><span class=\"card-meta\">\(meta.joined(separator: " · "))</span>\(text)</a>"
        }
        return "<section class=\"linked\" aria-label=\"Linked posts\"><p class=\"linked-label\">Links to</p>\(items.joined())</section>"
    }

    static func formatted(_ timestamp: String?) -> String? {
        BlygDate.parse(timestamp)?.formatted(date: .abbreviated, time: .shortened)
    }
}

/// A locked-down web view: no JavaScript, no frames, no stored cookies. Tapping a link hands it to `open`.
struct PostWebView: UIViewRepresentable {
    let html: String
    let baseURL: URL
    let open: (URL) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(open: open) }

    func makeUIView(context: Context) -> WKWebView {
        let view = SparePostPage.shared.take()
        view.navigationDelegate = context.coordinator
        context.coordinator.watch(view)
        return view
    }

    /// Everything a post's web view is, before it has a post.
    static func newView() -> WKWebView {
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        config.websiteDataStore = .nonPersistent()
        config.dataDetectorTypes = []
        config.allowsInlineMediaPlayback = true
        config.setURLSchemeHandler(BundledFontSchemeHandler(), forURLScheme: BundledFonts.scheme)
        let view = WKWebView(frame: .zero, configuration: config)
        view.isOpaque = false
        view.backgroundColor = .clear
        view.allowsLinkPreview = true
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        context.coordinator.open = open
        guard context.coordinator.loadedHTML != html else { return }
        // A reload (cards arriving, a refresh) keeps the reader where they were rather than jumping to the top.
        context.coordinator.loadedHTML = html
        context.coordinator.baseURL = baseURL
        view.loadHTMLString(html, baseURL: baseURL)
    }

    final class Coordinator: NSObject, WKNavigationDelegate, UIScrollViewDelegate {
        var open: (URL) -> Void
        var loadedHTML: String?
        var baseURL: URL?
        private var broughtBack: ContinuousClock.Instant?
        /// Where the reader was when the page was replaced, until the new one has finished loading or the reader scrolls it.
        /// Another reload in between keeps it, as the page that one replaces may still be at its top.
        private(set) var place: CGPoint?
        /// WebKit has put the new page at its top, which it does a moment after the page arrives.
        private var isAtTop = false
        private var isFinished = false
        private var height: NSKeyValueObservation?

        init(open: @escaping (URL) -> Void) { self.open = open }

        func watch(_ view: WKWebView) {
            view.scrollView.delegate = self
            // The new page may reach the reader's place long before its last picture arrives.
            height = view.scrollView.observe(\.contentSize) { [weak self] scrollView, _ in
                MainActor.assumeIsolated { self?.putBack(scrollView) }
            }
        }

        private static func top(of scrollView: UIScrollView) -> CGFloat { -scrollView.adjustedContentInset.top }

        /// Returns the reader to their place once the page is long enough to have it, or has finished without growing that long.
        private func putBack(_ scrollView: UIScrollView) {
            guard let place, isAtTop else { return }
            let last = scrollView.contentSize.height + scrollView.adjustedContentInset.bottom - scrollView.bounds.height
            guard isFinished || place.y <= last else { return }
            if isFinished { self.place = nil }
            scrollView.setContentOffset(place, animated: false)
        }

        func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
            // The old page's place, still: WebKit moves to the top with the new page's first layout.
            let scrollView = webView.scrollView
            isFinished = false
            isAtTop = scrollView.contentOffset.y <= Self.top(of: scrollView)
            if place == nil, !isAtTop { place = scrollView.contentOffset }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            // A short page can finish before WebKit has moved to its top, which would undo this: then it waits for that.
            isFinished = true
            putBack(webView.scrollView)
        }

        /// iOS ended the page's process, for its memory or for a page that broke it. Without this the post is blank from
        /// then on. Not twice in ten seconds: a page that breaks its process each time isn't loaded for ever.
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            guard let loadedHTML, broughtBack.map({ .now - $0 > .seconds(10) }) ?? true else { return }
            broughtBack = .now
            webView.loadHTMLString(loadedHTML, baseURL: baseURL)
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            guard let place else { return }
            if scrollView.contentOffset.y <= Self.top(of: scrollView) {
                isAtTop = true
                putBack(scrollView)
            } else if isAtTop, abs(scrollView.contentOffset.y - place.y) >= 1 {
                self.place = nil // the reader, by VoiceOver or a keyboard, or with a finger already down
            }
        }

        func scrollViewWillBeginDragging(_ scrollView: UIScrollView) { place = nil }

        func scrollViewShouldScrollToTop(_ scrollView: UIScrollView) -> Bool {
            place = nil
            return true
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            // Only the page this app loaded may render here. Frames and every other navigation are refused;
            // a tapped link opens outside the app.
            guard action.targetFrame?.isMainFrame ?? true else { return .cancel }
            if action.navigationType == .other, action.request.url == webView.url || webView.url == nil {
                return .allow
            }
            if action.navigationType == .linkActivated, let url = action.request.url,
               let scheme = url.scheme?.lowercased(), ["http", "https", "mailto"].contains(scheme) {
                open(url)
            }
            return .cancel
        }
    }
}
