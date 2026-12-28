import SwiftUI

/// One blyg's page: every saved post, newest first. The main feed shows only a recent window (`FeedWindow`);
/// this is where the rest are read, so nothing saved is out of reach. Its details, following its blogroll and
/// connecting it to post are behind the ⓘ button.
struct BlygPostsView: View {
    @Environment(LibraryModel.self) private var model
    @Environment(\.theme) private var theme
    let origin: URL
    /// The page shows this many rows, more than fill a screen, before it makes the rest.
    static let firstRows = 30
    /// Nil until the first rows have been built (off the main actor: there's a row for every post, however many).
    @State private var posts: [TimelineEntry]?
    /// Whether `posts` is every saved post, not only the first of them. The end line waits for this.
    @State private var hasAll = false
    /// The blyg as it was when `posts` was made from it. See `task` below.
    @State private var made: SavedBlyg?
    /// Replying to a feed entry, from its row's long press.
    @State private var replyingTo: ReplyTarget?

    var body: some View {
        let blyg = model.blyg(origin)
        Group {
            if let posts {
                List {
                    if posts.isEmpty {
                        ContentUnavailableView {
                            Label("No posts saved", systemImage: "tray")
                        } description: {
                            Text(blyg?.isFeed == true ? "Nothing from this feed is saved on this phone yet."
                                                      : "Nothing from this blyg is saved on this phone yet.")
                        }
                        .listRowSeparator(.hidden)
                        .listRowBackground(theme.page)
                    } else {
                        ForEach(posts) { entry in
                            BlygPostRow(entry: entry) { replyingTo = $0 }.equatable()
                        }
                        Group {
                            if hasAll {
                                Text(Self.endLine(posts.count, feed: blyg?.isFeed == true))
                                    .accessibilityIdentifier("blygPostsEnd")
                            } else {
                                ProgressView().frame(maxWidth: .infinity)
                            }
                        }
                        .font(theme.apparatus)
                        .foregroundStyle(theme.soft)
                        .listRowSeparator(.hidden, edges: .bottom)
                        .listRowBackground(theme.page)
                        .listRowSeparatorTint(theme.rule)
                        .listRowInsets(EdgeInsets(top: 18, leading: 24, bottom: 28, trailing: 16))
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .refreshable { await model.refresh(origin) }
                .sheet(item: $replyingTo) { ComposerView(replyTo: $0) }
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.page)
        .navigationTitle(blyg?.title ?? "Posts")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if blyg != nil {
                NavigationLink(value: Route.blyg(origin)) {
                    Label(blyg?.isFeed == true ? "About this feed" : "About this blyg", systemImage: "info.circle")
                }
                .accessibilityIdentifier("blygInfoButton")
            }
        }
        // Built again whenever the blyg has been refreshed: the only time its posts change, but for its first refresh, whose
        // posts are saved as they come in.
        // When that happens SwiftUI cancels the build under way, which still finishes: its rows are out of date
        // and are dropped, so a slow old build can't land on top of a newer one.
        .task(id: blyg?.lastRefresh) {
            // This runs again on the way back from a post, too. With nothing changed but when the blyg was last asked,
            // and how that went, its rows would be the same ones: they aren't made again.
            var now = model.blyg(origin)
            now?.lastRefresh = nil
            now?.lastError = nil
            if hasAll, now == made { return }
            // Opening: the first screenful, then all of them in its place. Rows already showing stay until then.
            if posts == nil {
                let first = await model.posts(of: origin, first: Self.firstRows)
                if Task.isCancelled { return }
                posts = first
                hasAll = first.count < Self.firstRows
                made = now
                if hasAll { return }
            }
            let built = await model.posts(of: origin)
            if Task.isCancelled { return }
            posts = built
            hasAll = true
            made = now
        }
    }

    static func endLine(_ count: Int, feed: Bool = false) -> String {
        let source = feed ? "feed" : "blyg"
        return count == 1 ? "That's the 1 post saved from this \(source)." : "That's all \(count) posts saved from this \(source)."
    }
}

/// A row that's the same as long as its whole post is. Given `PostLink` itself, SwiftUI runs its body for every post
/// listed, not only those on screen, each time the list changes: with 5,000 posts, that held up scrolling for a third
/// of a second when the rest of them came in.
struct BlygPostRow: View, Equatable {
    let entry: TimelineEntry
    let reply: (ReplyTarget) -> Void

    nonisolated static func == (a: BlygPostRow, b: BlygPostRow) -> Bool { a.entry == b.entry }

    var body: some View { PostLink(entry: entry, identifier: "blygPostRow", reply: reply) }
}
