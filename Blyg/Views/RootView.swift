import SwiftUI
import UIKit

enum Route: Hashable {
    case post(TimelineEntry)
    case blygs
    case blyg(URL)
    /// Every saved post of one blyg.
    case blygPosts(URL)
    /// A blyg's own page with its connect steps open: the way in for someone connecting their own blyg.
    case connect(URL)
    case settings
    /// A followed blyg or feed in the connected Studio, by its subscription id.
    case subscription(String)
}

/// Hands an address to the system. SwiftUI's `openURL` inside `RootView` is the app's own link handler, which keeps
/// posts you follow in the app; this is for the taps that promise the web.
func openInSafari(_ url: URL) {
    UIApplication.shared.open(url)
}

struct RootView: View {
    @Environment(LibraryModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @State private var wasInBackground = false
    @State private var path: [Route] = []
    @State private var showingAdd = false
    /// Adding the person's own blyg, to connect it next.
    @State private var addingMine = false
    @State private var connectNext: URL?
    @State private var showingComposer = false

    var body: some View {
        NavigationStack(path: $path) {
            TimelineScreen(showingAdd: $showingAdd, addingMine: $addingMine, showingComposer: $showingComposer)
                .navigationDestination(for: Route.self) { route in
                    switch route {
                    case .post(let entry): PostView(entry: entry)
                    case .blygs:
                        if model.readsFromStudio { StudioFollowsView(showingAdd: $showingAdd, addingMine: $addingMine) } else { BlygsView(showingAdd: $showingAdd) }
                    case .subscription(let id): StudioSubscriptionView(id: id)
                    case .blyg(let origin): BlygDetailView(origin: origin)
                    case .connect(let origin): BlygDetailView(origin: origin, startConnecting: true)
                    case .blygPosts(let origin): BlygPostsView(origin: origin)
                    case .settings: SettingsView()
                    }
                }
        }
        // A link to a post on a blyg you follow opens here, not in Safari (`openInSafari` is for the ways out).
        .environment(\.openURL, OpenURLAction { url in
            guard let entry = model.entry(forPage: url) else { return .systemAction }
            path.append(.post(entry))
            return .handled
        })
        .sheet(isPresented: $showingAdd) {
            AddBlygView()
        }
        .sheet(isPresented: $addingMine, onDismiss: {
            if let origin = connectNext { path.append(.connect(origin)) }
            connectNext = nil
        }) {
            AddBlygView(mine: true) { connectNext = $0 }
        }
        .sheet(isPresented: $showingComposer) {
            ComposerView()
        }
        .task { await launch() }
        .task { SparePostPage.shared.start() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                wasInBackground = true
                model.enteredBackground() // saves now whatever a refresh was holding back for its end
            }
            if phase == .active {
                model.becameActive()
                Task { await model.followRequested() }
                // Only on coming back from the background (launch() refreshes everything; Control Center doesn't count).
                if wasInBackground {
                    wasInBackground = false
                    Task { await model.refreshStale() }
                }
            }
        }
    }

    private func launch() async {
        // Alongside the rest: what was asked for from the share sheet shouldn't wait for every blyg to refresh.
        Task { await model.followRequested() }
        #if DEBUG
        if LaunchFlags.has(LaunchFlags.resetConnectNudge) { UserDefaults.standard.removeObject(forKey: "connectNudgeDismissed") }
        if LaunchFlags.has(LaunchFlags.resetTintSetting) { UserDefaults.standard.removeObject(forKey: RowWash.storageKey) }
        if LaunchFlags.has(LaunchFlags.openAdd) { showingAdd = true }
        if LaunchFlags.has(LaunchFlags.openAddMine) { addingMine = true }
        var seeded: URL?
        if let seed = LaunchFlags.value(after: LaunchFlags.seedBlyg) { seeded = try? await model.add(seed) }
        // Before connecting: a phone follows by itself only while no Studio is connected.
        if let feed = LaunchFlags.value(after: LaunchFlags.seedFeed) { _ = try? await model.add(feed) }
        if let seeded, LaunchFlags.has(LaunchFlags.signedIn) { _ = try? await model.signIn(seeded) { Fixtures.signInAnswer(to: $0) } }
        if let seeded, let token = LaunchFlags.value(after: LaunchFlags.connectToken) { try? await model.connect(seeded, token: token) }
        // Several hosts get a token here, so only the pretend ones, with nothing kept in the Keychain.
        if LaunchFlags.has(LaunchFlags.useFixtures), LaunchFlags.has(LaunchFlags.inMemory),
           let others = LaunchFlags.value(after: LaunchFlags.alsoConnect) {
            for other in others.split(separator: ",") {
                if let origin = try? await model.add(String(other)) {
                    try? await model.connect(origin, token: Fixtures.fixtureToken)
                }
            }
        }
        if LaunchFlags.has(LaunchFlags.openComposer) { showingComposer = true }
        if let id = LaunchFlags.value(after: LaunchFlags.openPost),
           let entry = model.timeline.first(where: { $0.document.id == id }) {
            path = [.post(entry)]
            return
        }
        if LaunchFlags.has(LaunchFlags.openBlygs) { path = [.blygs] }
        if LaunchFlags.has(LaunchFlags.openSettings) { path = [.settings] }
        if LaunchFlags.has(LaunchFlags.openBlyg), let first = model.library.blygs.first {
            path = [.blygs, .blygPosts(first.origin), LaunchFlags.has(LaunchFlags.startConnecting) ? .connect(first.origin) : .blyg(first.origin)]
        }
        if LaunchFlags.has(LaunchFlags.openBlygPosts), let first = model.library.blygs.first {
            path = [.blygs, .blygPosts(first.origin)]
        }
        #endif
        await model.refreshAtLaunch()
    }
}
