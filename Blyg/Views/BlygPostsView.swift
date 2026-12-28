import SwiftUI

/// One blyg's page: every saved post, newest first. The main feed shows only a recent window (`FeedWindow`);
/// this is where the rest are read, so nothing saved is out of reach. Its details, following its blogroll and
/// connecting it to post are behind the ⓘ button.
struct BlygPostsView: View {
    @Environment(LibraryModel.self) private var model
    @Environment(\.theme) private var theme
    let origin: URL
    /// Nil until the rows have been built (off the main actor: there's a row for every post, however many).
    @State private var posts: [TimelineEntry]?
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
                            PostLink(entry: entry, identifier: "blygPostRow") { replyingTo = $0 }
                        }
                        Text(Self.endLine(posts.count, feed: blyg?.isFeed == true))
                            .font(theme.apparatus)
                            .foregroundStyle(theme.soft)
                            .accessibilityIdentifier("blygPostsEnd")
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
            let built = await model.posts(of: origin)
            if !Task.isCancelled { posts = built }
        }
    }

    static func endLine(_ count: Int, feed: Bool = false) -> String {
        let source = feed ? "feed" : "blyg"
        return count == 1 ? "That's the 1 post saved from this \(source)." : "That's all \(count) posts saved from this \(source)."
    }
}
