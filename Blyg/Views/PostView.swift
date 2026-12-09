import SwiftUI
import WebKit

struct PostView: View {
    let entry: TimelineEntry
    @Environment(LibraryModel.self) private var model
    @Environment(\.openURL) private var openURL
    @Environment(\.openEntry) private var openEntry
    @Environment(\.theme) private var theme
    @State private var replying = false
    @State private var linked: [LinkedPost]?
    @State private var replyPage: URL?
    @State private var quotePages: [LinkedPosts.Candidate: URL] = [:]
    @State private var responses: [Response] = []
    @State private var moreResponses = false
    @State private var responseLimit = Responses.batch
    @State private var answered: LinkedPost?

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

    private var pageURL: URL? { BlygURL.page(for: entry.document, origin: entry.origin) }

    /// A tapped link. The post's own address, under the post, leads out to the web: the app's link handler would
    /// only open this same post again.
    private func follow(_ url: URL) {
        // A Responses row opens its own reply, by origin and id: the reply's page address can't say which item it is.
        let ours = url.fragment.flatMap { LinkedPosts.samePage(url.withoutFragment, entry.origin) ? $0 : nil }
        if ours == PostPage.showMoreAnchor {
            responseLimit += Responses.batch
        } else if let id = ours.flatMap(PostPage.responseID) {
            if let row = responses.first(where: { $0.id == id }), let reply = model.entry(for: row, of: entry) { openEntry(reply) }
        } else if let pageURL, LinkedPosts.samePage(url, pageURL) {
            openInSafari(url)
        } else {
            openURL(url)
        }
    }

    private func quoteSource(origin: URL, id: String) -> QuoteSources.Source {
        model.quoteSource(LinkedPosts.Candidate(origin: origin, id: id, href: nil), in: entry.document, origin: entry.origin,
                          pages: quotePages)
    }

    var body: some View {
        PostWebView(html: PostPage.html(for: entry, pageURL: pageURL, theme: theme, quoteSource: quoteSource,
                                        linked: entry.isFeed ? [] : linked ?? model.savedLinkedPosts(for: entry.document, origin: entry.origin),
                                        replyPage: replyPage ?? model.knownReplyPage(for: entry.document),
                                        responses: responses, moreResponses: moreResponses,
                                        answered: answered ?? model.answeredPost(for: entry.document)),
                    baseURL: entry.origin, open: follow)
        // Cards from blygs this phone doesn't hold arrive a moment later; the web view keeps its scroll position.
        // A feed entry is never a source of cards (§13.6): its links are the feed's own, not blyg posts.
        .task(id: entry.id) { if !entry.isFeed { linked = await model.linkedPosts(for: entry.document, origin: entry.origin) } }
        .task(id: entry.id) {
            replyPage = await model.replyPage(for: entry.document)
            answered = model.answeredPost(for: entry.document)
        }
        .task(id: entry.id) { if !entry.isFeed { quotePages = await model.quotePages(for: entry.document, origin: entry.origin) } }
        .task(id: "\(entry.id) \(responseLimit)") {
            // The saved replies show at once; the Studio-checked ones join them when they've been read.
            if responses.isEmpty { responses = await model.savedResponses(to: entry) }
            let (replies, more) = await model.responses(to: entry, saved: responses, limit: responseLimit)
            responses = replies
            moreResponses = more
        }
        .accessibilityIdentifier("postWebView")
        .background(theme.page.ignoresSafeArea())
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
            if !model.postingBlygs.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { replying = true } label: { Label("Reply", systemImage: "arrowshape.turn.up.left") }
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
}

/// Builds the post page. Item HTML is arbitrary, so it's shown in a web view with JavaScript off;
/// everything this app adds around it is escaped text. Layout follows Studio's item page: the apparatus
/// (blyg, author, dates) above the post, the version history and permalink below it.
nonisolated enum PostPage {
    static func html(for entry: TimelineEntry, pageURL: URL?, theme: Theme,
                     quoteSource: (URL, String) -> QuoteSources.Source = { origin, _ in .init(title: origin.host() ?? "") },
                     linked: [LinkedPost] = [], replyPage: URL? = nil,
                     responses: [Response] = [], moreResponses: Bool = false, answered: LinkedPost? = nil) -> String {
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
            // The answered post's own opening words, when this phone has the post; else the citation's, as before.
            let own = answered.flatMap { $0.withdrawn || $0.excerpt.isEmpty ? nil : String($0.excerpt.prefix(240)) }
            let excerpt = own ?? reply.cited?.excerpt?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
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
        \(cards(linked))<footer>\(responseList(responses, more: moreResponses))\(history)\(permalink)</footer>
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

    /// The fragment of the "Show more" link: it reads another batch of replies instead of leaving the page.
    static let showMoreAnchor = "show-more-responses"

    /// Each row links to its own position in the list, not to the reply's page: two rows can share a permalink, and
    /// the app opens a row's reply by its origin and id (see `PostView.follow`).
    static let responseAnchorPrefix = "blyglet-response-"
    /// The row's own identity (its `Response.id`, percent-encoded), not its position: the list can re-sort between a tap
    /// and the page it was drawn from.
    static func responseAnchor(for reply: Response) -> String {
        responseAnchorPrefix + (reply.id.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? reply.id)
    }
    static func responseID(_ fragment: String) -> String? {
        guard fragment.hasPrefix(responseAnchorPrefix) else { return nil }
        let rest = String(fragment.dropFirst(responseAnchorPrefix.count))
        return rest.removingPercentEncoding ?? rest
    }

    /// The Responses section: replies this phone holds or has read, oldest first. Escaped text; each row has its
    /// own link (`responseAnchor(for:)`).
    static func responseList(_ responses: [Response], more: Bool = false) -> String {
        guard !responses.isEmpty || more else { return "" }
        let items = responses.map { reply -> String in
            var meta = [HTMLText.escape(reply.blygTitle)]
            if let author = reply.author, author != reply.blygTitle { meta.append(HTMLText.escape(author)) }
            if let date = reply.created?.formatted(date: .abbreviated, time: .omitted) { meta.append(date) }
            return "<a class=\"card\" href=\"#\(responseAnchor(for: reply))\"><span class=\"card-meta\">\(meta.joined(separator: " · "))</span><span class=\"card-text\">\(HTMLText.escape(reply.excerpt))</span></a>"
        }
        return "<section class=\"linked responses\" aria-label=\"Responses\"><p class=\"linked-label\">Responses</p>\(items.joined())\(more ? "<p class=\"more\"><a href=\"#\(showMoreAnchor)\">Show more replies</a></p>" : "")</section>"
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
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        config.websiteDataStore = .nonPersistent()
        config.dataDetectorTypes = []
        config.allowsInlineMediaPlayback = true
        config.setURLSchemeHandler(BundledFontSchemeHandler(), forURLScheme: BundledFonts.scheme)
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        view.isOpaque = false
        view.backgroundColor = .clear
        view.allowsLinkPreview = true
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        context.coordinator.open = open
        guard context.coordinator.loadedHTML != html else { return }
        // A reload (cards arriving, a refresh) keeps the reader where they were rather than jumping to the top.
        if context.coordinator.loadedHTML != nil { context.coordinator.restoreOffset = view.scrollView.contentOffset }
        context.coordinator.loadedHTML = html
        view.loadHTMLString(html, baseURL: baseURL)
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var open: (URL) -> Void
        var loadedHTML: String?
        var restoreOffset: CGPoint?

        init(open: @escaping (URL) -> Void) { self.open = open }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard let offset = restoreOffset else { return }
            restoreOffset = nil
            webView.scrollView.setContentOffset(offset, animated: false)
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

private extension URL {
    var withoutFragment: URL {
        guard var parts = URLComponents(url: self, resolvingAgainstBaseURL: false) else { return self }
        parts.fragment = nil
        return parts.url ?? self
    }
}
