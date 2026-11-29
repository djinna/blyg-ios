import SwiftUI

/// One blyg's page: every saved post, newest first, and its blogroll if it publishes one. The main feed shows
/// only a recent window (`FeedWindow`); this is where the rest are read, so nothing saved is out of reach.
/// Its details, and connecting it to post, are behind the ⓘ button.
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
                    if let blyg, blyg.manifest.blogroll != nil {
                        BlogrollRow(origin: origin, owner: blyg.manifest.author?.name ?? blyg.title)
                            .listRowBackground(theme.page)
                            .listRowSeparatorTint(theme.rule)
                    }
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
        // Built again whenever the blyg has been refreshed: that's the only time its posts change.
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

/// "Follow their blogroll": reads the blyg's published blogroll (§11), asks, then follows the blygs it lists.
/// No token: a blogroll is public. It's what its publisher chose to show, not everything they read.
private struct BlogrollRow: View {
    @Environment(LibraryModel.self) private var model
    let origin: URL
    let owner: String

    @State private var loading = false
    @State private var plan: LibraryModel.BlogrollPlan?
    @State private var asking = false
    @State private var following: (done: Int, total: Int)?
    @State private var outcome: AttributedString?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button(action: read) {
                HStack {
                    Label("Follow their blogroll", systemImage: "person.2")
                    Spacer()
                    if loading { ProgressView() }
                }
            }
            .disabled(loading || following != nil)
            .accessibilityIdentifier("blogrollButton")
            if let following {
                ProgressView(value: Double(following.done), total: Double(max(following.total, 1))) {
                    Text("Following \(following.done) of \(following.total)…").font(.footnote)
                }
            } else {
                Text(outcome ?? AttributedString("The blygs \(owner) chose to list."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("blogrollNote")
            }
        }
        .padding(.vertical, 4)
        .confirmationDialog(question, isPresented: $asking, titleVisibility: .visible, presenting: plan) { plan in
            Button(plan.toFollow.count == 1 ? "Follow it" : "Follow up to \(plan.toFollow.count)") { follow(plan) }
                .accessibilityIdentifier("confirmBlogrollButton")
        } message: { plan in
            Text(plan.alreadyFollowing > 0 ? "You follow \(plan.alreadyFollowing) others on it already. \(Self.feedsNote)" : Self.feedsNote)
        }
    }

    static let feedsNote = "Plain RSS and Atom feeds are followed too, as summaries that open in Safari."

    private var question: String {
        guard let plan else { return "" }
        return plan.toFollow.count == 1 ? "Follow the 1 new entry on \(owner)'s blogroll?"
                                        : "Follow the \(plan.toFollow.count) new entries on \(owner)'s blogroll?"
    }

    private func read() {
        loading = true
        outcome = nil
        Task {
            do {
                let plan = try await model.blogrollPlan(of: origin)
                if plan.toFollow.isEmpty {
                    outcome = AttributedString(plan.alreadyFollowing > 0 ? "You follow everyone on it already." : "Its blogroll is empty.")
                } else {
                    self.plan = plan
                    asking = true
                }
            } catch LibraryModel.BlogrollFailure.unreadable(let status) {
                outcome = AttributedString(status.map { "Its blogroll answered \($0). Try again later." } ?? "Couldn't reach its blogroll. Try again later.")
            } catch {
                outcome = AttributedString("This blyg doesn't publish a blogroll.")
            }
            loading = false
        }
    }

    private func follow(_ plan: LibraryModel.BlogrollPlan) {
        following = (0, plan.toFollow.count)
        Task {
            let result = await model.followBlogroll(plan, of: origin) { done, total in following = (done, total) }
            var text = AttributedString(FollowedLine.text(blygs: result.added, feeds: result.addedFeeds))
            if result.alreadyFollowing > 0 { text += AttributedString(" \(result.alreadyFollowing) already followed.") }
            if !result.notFollowed.isEmpty {
                text += AttributedString(" Couldn't follow: ") + FollowedLine.links(result.notFollowed) + AttributedString(".")
            }
            outcome = text
            following = nil
        }
    }
}
