import SwiftUI

/// The blygs you follow. A row opens that blyg's posts; its details, and connecting it to post, are a tap further
/// (tester request, build 11: most blygs you follow aren't yours, so a token is the exception, not the way in).
/// Unfollowing deletes the saved copy of that blyg from this phone, nothing else.
struct BlygsView: View {
    @Environment(LibraryModel.self) private var model
    @Binding var showingAdd: Bool

    var body: some View {
        List {
            Section {
            ForEach(model.library.blygs) { blyg in
                NavigationLink(value: Route.blygPosts(blyg.origin)) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(blyg.title).font(.headline)
                        if blyg.isFeed {
                            // A plain feed, not a blyg (§13.6): marked as the feed's rows are.
                            Text("rss").font(.footnote.weight(.semibold)).foregroundStyle(.tint)
                                .accessibilityLabel("RSS feed")
                        }
                        if model.isConnected(blyg.origin) {
                            Image(systemName: "square.and.pencil").foregroundStyle(.tint)
                                .accessibilityLabel("You can post here")
                        }
                    }
                    Text(blyg.origin.absoluteString)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                    Text(status(blyg))
                        .font(.footnote)
                        .foregroundStyle(blyg.lastError == nil ? Color.secondary : Color.red)
                }
                .padding(.vertical, 2)
                }
                .accessibilityIdentifier("blygRow")
                .swipeActions {
                    Button("Unfollow", role: .destructive) { model.remove(blyg.origin) }
                }
            }
            }
        }
        .navigationTitle("Your blygs")
        .toolbar {
            // Settings sits up here, not under a list that can run to dozens of blygs (Jenna, 2026-11-29).
            // Help and Privacy are in its About section.
            NavigationLink(value: Route.settings) { Label("Settings", systemImage: "gearshape") }
                .accessibilityIdentifier("blygsSettingsButton")
            Button { showingAdd = true } label: { Label("Add a blyg", systemImage: "plus") }
                .accessibilityIdentifier("blygsAddButton")
        }
        .refreshable { await model.refreshAll() }
    }

    private func status(_ blyg: SavedBlyg) -> String {
        let count = blyg.postCount // every saved post, not only those in the main feed's window
        var parts = [count == 1 ? "1 post" : "\(count) posts"]
        if let error = blyg.lastError {
            parts.append(error)
        } else if let refreshed = blyg.lastRefresh {
            parts.append("updated \(refreshed.formatted(.relative(presentation: .named)))")
        }
        return parts.joined(separator: " · ")
    }
}
