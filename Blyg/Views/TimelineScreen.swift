import SwiftUI

struct TimelineScreen: View {
    @Environment(LibraryModel.self) private var model
    @Environment(\.theme) private var theme
    @Binding var showingAdd: Bool
    @Binding var addingMine: Bool
    @Binding var showingComposer: Bool
    /// "Have a blyg of your own?" in the feed, until a blyg is connected or the person says not now.
    @AppStorage("connectNudgeDismissed") private var nudgeDismissed = false
    /// Replying to a feed entry, from its row's long press.
    @State private var replyingTo: ReplyTarget?
    /// Moving this phone's own follows to the Studio it now reads from.
    @State private var offering = false

    var body: some View {
        content
            .navigationTitle("Blyglet")
            // With the feed showing, the masthead row carries the name, so the bar stays small.
            .navigationBarTitleDisplayMode(showsFeed ? .inline : .large)
            .toolbar {
                if showsFeed {
                    ToolbarItem(placement: .principal) { Text(verbatim: "").accessibilityHidden(true) }
                }
            }
            .toolbar {
                if !model.library.blygs.isEmpty {
                    ToolbarItem(placement: .topBarLeading) {
                        NavigationLink(value: Route.blygs) {
                            Label("Your blygs", systemImage: "list.bullet")
                        }
                        .accessibilityIdentifier("blygsButton")
                    }
                }
                // Always shown, so Settings is one tap away, even before any blyg is followed (Jenna, 2026-11-29).
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink(value: Route.settings) { Label("Settings", systemImage: "gearshape") }
                        .accessibilityIdentifier("settingsButton")
                }
                // Before any blyg is connected, adding one is the main thing to do. After that, posting is,
                // and it sits at the bottom (below) where a thumb reaches it; adding a blyg lives in Your blygs.
                if model.postingBlygs.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { showingAdd = true } label: { Label("Add a blyg", systemImage: "plus") }
                            .accessibilityIdentifier("addBlygButton")
                    }
                }
            }
    }

    /// The feed is shown once any post is saved, even when none is recent enough to be in it: then it says so,
    /// and New post and pull to refresh stay where they are.
    private var showsFeed: Bool { model.readsFromStudio || !model.timeline.isEmpty || model.library.hasPosts }

    @ViewBuilder private var content: some View {
        if !model.readsFromStudio && model.library.blygs.isEmpty {
            ScrollingIfNeeded { ContentUnavailableView {
                Label("No blygs yet", systemImage: "text.quote")
            } description: {
                Text("Read the blygs you follow, and post to your own from your phone. Blygs are public, so reading needs no account.")
            } actions: {
                Button { showingAdd = true } label: { Text("Add a blyg to read").foregroundStyle(theme.onPencil) }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("emptyAddBlygButton")
                Button("Connect my blyg") { addingMine = true }
                    .accessibilityIdentifier("emptyConnectMineButton")
            } }
        } else if !showsFeed {
            if model.isRefreshingAny {
                ProgressView("Loading posts…")
            } else {
                ScrollingIfNeeded { ContentUnavailableView {
                    Label("No posts yet", systemImage: "tray")
                } description: {
                    Text(problemSummary ?? "The blygs you follow haven't published anything yet.")
                } actions: {
                    Button("Try again") { Task { await model.refreshAll() } }
                } }
            }
        } else {
            List {
                masthead
                if model.postingBlygs.isEmpty && !nudgeDismissed { connectNudge }
                if model.loadProblem != nil {
                    notice("Your saved copy couldn't be read, so Blyglet loaded its backup.", systemImage: "exclamationmark.triangle")
                }
                if model.readsFromStudio {
                    studioRows
                } else {
                    ForEach(model.library.blygs.filter { $0.lastError != nil }) { blyg in
                        notice("Couldn't refresh \(blyg.title). \(blyg.lastError ?? "") Showing the saved copy.", systemImage: "wifi.exclamationmark")
                    }
                    ForEach(model.timeline) { entry in
                        PostLink(entry: entry, identifier: "timelineRow", tinted: true) { replyingTo = $0 }
                    }
                    feedEnd
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(theme.page)
            .refreshable { await model.refreshAll() }
            .sheet(item: $replyingTo) { ComposerView(replyTo: $0) }
            .sheet(isPresented: $offering) { FollowsOfferView() }
            // One-handed posting (tester request, build 2): a bar of its own, so it never sits over a post.
            .safeAreaInset(edge: .bottom) {
                if !model.postingBlygs.isEmpty {
                    Button { showingComposer = true } label: {
                        Label("New post", systemImage: "square.and.pencil")
                            .frame(maxWidth: .infinity)
                            .foregroundStyle(theme.onPencil)
                    }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .controlSize(.large)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 10)
                    .background(.bar)
                    .accessibilityIdentifier("composeButton")
                }
            }
        }
    }

    /// Studio's masthead: the name at display size, then one apparatus line.
    private var masthead: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Blyglet")
                .font(theme.masthead)
                .foregroundStyle(theme.ink)
                .accessibilityAddTraits(.isHeader)
            if model.readsFromStudio {
                FeedPicker().padding(.vertical, 6)
                Text(studioLine)
                    .font(theme.apparatus)
                    .foregroundStyle(theme.soft)
            } else {
                Text(followingLine)
                    .font(theme.apparatus)
                    .foregroundStyle(theme.soft)
            }
        }
        .listRowSeparator(.hidden)
        .listRowBackground(theme.page)
        .listRowInsets(EdgeInsets(top: 0, leading: 24, bottom: 12, trailing: 16))
    }

    /// Posting is what Blyglet began as, so it's offered once, gently, without guessing which blyg is yours:
    /// most you follow won't be.
    private var connectNudge: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Have a blyg of your own? Connect it to post from your phone.")
                .font(theme.apparatus)
                .foregroundStyle(theme.soft)
            HStack(spacing: 20) {
                Button("Connect my blyg") { addingMine = true }
                    .accessibilityIdentifier("nudgeConnectButton")
                Button("Not now") { nudgeDismissed = true }
                    .foregroundStyle(theme.soft)
                    .accessibilityIdentifier("nudgeDismissButton")
            }
            .buttonStyle(.borderless)
            .font(theme.apparatus.weight(.semibold))
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("connectNudge")
        .listRowBackground(theme.page)
        .listRowSeparatorTint(theme.rule)
        .listRowInsets(EdgeInsets(top: 10, leading: 24, bottom: 12, trailing: 16))
    }

    /// The feed has an end: a line saying so and how far back it goes, then where the older posts are.
    private var feedEnd: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(FeedWindow.endLine(shown: model.timeline.count, oldest: model.timeline.last?.sortDate))
            Text(FeedWindow.olderLine)
        }
        .font(theme.apparatus)
        .foregroundStyle(theme.soft)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("feedEnd")
        .listRowSeparator(.hidden, edges: .bottom)
        .listRowBackground(theme.page)
        .listRowSeparatorTint(theme.rule)
        .listRowInsets(EdgeInsets(top: 18, leading: 24, bottom: 28, trailing: 16))
    }

    /// What Studio's feed shows and when it was read.
    private var studioLine: String {
        var line = "From \(model.studio?.title ?? "your Studio")"
        if model.reader.feed?.loading == true { line += " · updating…" }
        else if let updated = model.reader.feed?.updated { line += " · updated \(updated.formatted(.relative(presentation: .named)))" }
        return line
    }

    @ViewBuilder private var studioRows: some View {
        if let studio = model.studio {
            tokenNotice(studio)
            if !model.waitingForManage.isEmpty {
                NavigationLink(value: Route.connect(studio.origin)) {
                    notice("Not followed yet: \(model.waitingForManage.joined(separator: ", ")), from the share sheet. This token can't change what your Studio follows. Connect again with one that has “\(StudioBoxes.manage.firstWords)” ticked.",
                           systemImage: "person.badge.clock")
                }
                .accessibilityIdentifier("followsWaiting")
            }
        }
        let offered = model.offerPutOff ? [] : model.followsToOffer
        if !offered.isEmpty {
            Button { offering = true } label: {
                Label("This phone's own list has \(FollowedLine.count(offered)) your Studio doesn't. Add \(offered.count == 1 ? "it" : "them") to your Studio?",
                      systemImage: "arrow.right.circle")
                    .font(theme.apparatus)
            }
            .accessibilityIdentifier("offerBanner")
            .listRowBackground(theme.page)
            .listRowInsets(EdgeInsets(top: 10, leading: 24, bottom: 10, trailing: 16))
        }
        if let feed = model.reader.feed {
            ForEach(feed.rows) { entry in
                PostLink(entry: entry, identifier: "timelineRow", tinted: true) { replyingTo = $0 }
            }
            StudioFeedEnd(feed: feed, name: model.reader.title(of: feed.lens))
        }
    }

    /// The token's end, from five days before it; after it, the saved posts stay below. Else why the feed couldn't be read.
    @ViewBuilder private func tokenNotice(_ studio: SavedBlyg) -> some View {
        switch model.studioNotice() {
        case .endsSoon(let ends):
            NavigationLink(value: Route.connect(studio.origin)) {
                notice("Your token for \(studio.title) ends \(ends.formatted(date: .abbreviated, time: .omitted)). Connect again before then.",
                       systemImage: "clock.badge.exclamationmark")
            }
            .accessibilityIdentifier("tokenEndsSoon")
            readFailure
        case .ended(let ended):
            NavigationLink(value: Route.connect(studio.origin)) {
                notice("Your token for \(studio.title) ended \(ended.formatted(date: .abbreviated, time: .omitted)). Connect again to refresh. Saved posts stay below.",
                       systemImage: "key.slash")
            }
            .accessibilityIdentifier("tokenEnded")
        case .none:
            readFailure
        }
    }

    @ViewBuilder private var readFailure: some View {
        if let failure = model.reader.feed?.failure {
            notice(failure, systemImage: "wifi.exclamationmark").accessibilityIdentifier("studioFailure")
        }
    }

    private var followingLine: String {
        let count = model.library.blygs.count
        var line = count == 1 ? "Following 1 blyg" : "Following \(count) blygs"
        if model.isRefreshingAny {
            line += " · updating…"
        } else if let latest = model.library.blygs.compactMap(\.lastRefresh).max() {
            line += " · updated \(latest.formatted(.relative(presentation: .named)))"
        }
        return line
    }

    private func notice(_ text: String, systemImage: String) -> some View {
        Label(text, systemImage: systemImage)
            .font(theme.apparatus)
            .foregroundStyle(theme.soft)
            .listRowBackground(theme.page)
            .listRowSeparatorTint(theme.rule)
            .listRowInsets(EdgeInsets(top: 10, leading: 24, bottom: 10, trailing: 16))
    }

    private var problemSummary: String? {
        let errors = model.library.blygs.compactMap { blyg in blyg.lastError.map { "\(blyg.title): \($0)" } }
        return errors.isEmpty ? nil : errors.joined(separator: "\n")
    }
}

/// A post's row as a link to the post, for the feed and for a blyg's own list of posts. An entry of a plain feed
/// (§13.6) is a summary and a link: it opens in Safari, and a long press offers Reply, Share and Open in Safari.
struct PostLink: View {
    let entry: TimelineEntry
    let identifier: String
    /// The main feed washes a row with its blyg's own color; a blyg's own list is all one blyg and doesn't.
    var tinted = false
    /// Replying to a feed entry: the list showing the row presents the composer, once for all its rows.
    var reply: (ReplyTarget) -> Void = { _ in }
    @AppStorage(RowWash.storageKey) private var tintPosts = true
    @Environment(\.theme) private var theme
    @Environment(\.openURL) private var openURL

    private var wash: BlygTint? { tinted && tintPosts ? entry.tint : nil }
    private var name: String {
        #if DEBUG
        if LaunchFlags.has(LaunchFlags.namedRows), let item = entry.studioItem { return "\(identifier) \(item.subscription)/\(item.id)" }
        #endif
        return identifier
    }

    #if DEBUG
    /// Told each time a row is drawn, for `FeedRowRedrawTests`.
    static var drawn: ((TimelineEntry) -> Void)?
    #endif

    var body: some View {
        #if DEBUG
        let _ = Self.drawn?(entry)
        #endif
        Group {
            if let link = entry.feedLink {
                Button { openURL(link) } label: {
                    TimelineRow(entry: entry)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens in Safari")
                .contextMenu { FeedEntryMenu(entry: entry, link: link, reply: reply) }
            } else {
                NavigationLink(value: Route.post(entry)) {
                    TimelineRow(entry: entry)
                }
            }
        }
        .environment(\.theme, theme.washed(wash))
        .accessibilityIdentifier(name)
        .listRowBackground(RowBackground(tint: wash))
        .listRowSeparatorTint(theme.rule)
        .listRowInsets(EdgeInsets(top: 0, leading: 24, bottom: 0, trailing: 16))
    }
}

/// What a long press on a plain feed's entry offers. A view of its own because it asks the model whether there's a blyg
/// to reply from: asked in the row, every change to the library drew every row of the feed again (`FeedRowRedrawTests`).
private struct FeedEntryMenu: View {
    let entry: TimelineEntry
    let link: URL
    let reply: (ReplyTarget) -> Void
    @Environment(LibraryModel.self) private var model

    var body: some View {
        if !model.postingBlygs.isEmpty {
            Button { reply(ReplyTarget(feedEntry: entry, page: link)) } label: {
                Label("Reply", systemImage: "arrowshape.turn.up.left")
            }
            .accessibilityIdentifier("feedReplyButton")
        }
        ShareLink(item: link)
        Button { openInSafari(link) } label: { Label("Open in Safari", systemImage: "safari") }
    }
}

extension ReplyTarget: Identifiable {
    /// A reply to an entry of a plain feed: named by its page (a `{url}` stub), never by this app's own id for it.
    init(feedEntry entry: TimelineEntry, page: URL) {
        self.init(origin: entry.origin, id: entry.document.id, version: entry.document.version,
                  blygTitle: entry.blygTitle, excerpt: entry.excerpt, page: page, byURL: true)
    }
}

struct TimelineRow: View {
    let entry: TimelineEntry
    @Environment(\.theme) private var theme
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            apparatusLine
            if let reply = entry.document.stubOf {
                Label("Replying to \(reply.label)", systemImage: "arrowshape.turn.up.left")
                    .font(theme.apparatus.italic())
                    .foregroundStyle(theme.soft)
            }
            if !entry.excerpt.isEmpty {
                FeedExcerpt(entry: entry, lineLimit: typeSize.isAccessibilitySize ? 12 : 8)
                    .font(theme.prose())
                    .lineSpacing(theme.proseLineSpacing)
                    .foregroundStyle(theme.ink)
                    // Its full height, up to the line limit: a photo still loading below would otherwise cut it short.
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !entry.partLabels.isEmpty {
                Text(entry.partLabels.joined(separator: " · "))
                    .font(theme.apparatus)
                    .foregroundStyle(theme.soft)
            }
            if entry.quoteCount > 0 {
                Label(entry.quoteCount == 1 ? "Quotes a post" : "Quotes \(entry.quoteCount) posts", systemImage: "quote.opening")
                    .font(theme.apparatus)
                    .foregroundStyle(theme.pencil)
            }
            if entry.hasClip {
                // Not a `Label`: a list spaces its icon widely and starts the row's divider at its words.
                (Text(Image(systemName: "play.rectangle")).accessibilityLabel("") + Text(" Video"))
                    .font(theme.apparatus)
                    .foregroundStyle(theme.pencil)
            }
            if let image = entry.imageURL {
                AsyncImage(url: image) { phase in
                    if let picture = phase.image {
                        picture.resizable().scaledToFill()
                    } else {
                        // The room most pictures take, so the row doesn't jump when this one loads.
                        theme.sunk.frame(height: 180)
                    }
                }
                // Crop from the top: a tall screenshot cropped from its middle starts mid-sentence.
                .frame(maxWidth: .infinity, maxHeight: 180, alignment: .top)
                .clipShape(.rect(cornerRadius: 2))
                .padding(.top, 2)
                .accessibilityHidden(true)
            }
            if let versionLine {
                Text(versionLine)
                    .font(theme.apparatus.italic())
                    .foregroundStyle(theme.soft)
            }
        }
        .padding(.vertical, 18)
    }

    /// The blyg and the date, in the apparatus voice; a thread is marked in the editorial blue. An entry of a plain
    /// feed is marked "rss", as wrapped content (§13.6 asks for a visible mark), and ends with an arrow: it opens outside.
    private var apparatusLine: Text {
        var line = Text("")
        if entry.document.kind == ItemKind.thread.rawValue {
            line = Text("THREAD").font(theme.label).tracking(0.6).foregroundStyle(theme.pencil) + Text(" · ")
        }
        if entry.isFeed {
            line = Text("rss").font(theme.label).foregroundStyle(theme.pencil) + Text(" · ")
        }
        // The owner's own, in their Studio's feed, that nobody else can read.
        if let notPublic = entry.notPublic {
            line = Text(notPublic.rawValue.uppercased()).font(theme.label).tracking(0.6).foregroundStyle(theme.pencil) + Text(" · ") + line
        }
        line = line + Text("\(entry.blygTitle) · \(Self.date(entry.sortDate))")
        // Read out by the row's hint ("Opens in Safari"), so the arrow itself has no label.
        if entry.isFeed { line = line + Text(" ") + Text(Image(systemName: "arrow.up.right")).accessibilityLabel("") }
        return line
            .font(theme.apparatus)
            .foregroundStyle(theme.soft)
    }

    /// "v2 — smol typo": the latest version's note, as Studio shows it. A feed has no versions (§13.6): its local
    /// edit count isn't shown.
    private var versionLine: String? {
        let document = entry.document
        guard document.version > 1, !entry.isFeed else { return nil }
        let note = document.changelog.first { $0.version == document.version }?.note?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return note.isEmpty ? "v\(document.version)" : "v\(document.version) — \(note)"
    }

    static func date(_ date: Date, now: Date = .now) -> String {
        let calendar = Calendar.current
        if calendar.isDate(date, inSameDayAs: now) { return date.formatted(date: .omitted, time: .shortened) }
        if calendar.isDate(date, equalTo: now, toGranularity: .year) { return date.formatted(.dateTime.month(.abbreviated).day()) }
        return date.formatted(.dateTime.month(.abbreviated).day().year())
    }
}

/// Sets its content high, not in the middle (Jenna, build 12: dead center sat low under the large title), and
/// scrolls it when the largest text sizes make it taller than the screen.
struct ScrollingIfNeeded<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                UpperThird { content }
                    .frame(minHeight: geometry.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }
}

/// Puts its one subview's center a quarter of the way down the space it has: under a large title that's near the
/// upper third of the screen. Never above the top, and never pushed past the bottom.
private struct UpperThird: Layout {
    static let fraction = 0.25

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let size = subviews.first?.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil)) ?? .zero
        return CGSize(width: proposal.width ?? size.width, height: max(proposal.height ?? size.height, size.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let view = subviews.first else { return }
        let size = view.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
        let top = min(max(bounds.minY, bounds.minY + bounds.height * Self.fraction - size.height / 2), bounds.maxY - size.height)
        view.place(at: CGPoint(x: bounds.minX, y: max(bounds.minY, top)), proposal: ProposedViewSize(width: bounds.width, height: size.height))
    }
}
