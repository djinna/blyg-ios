import SwiftUI

@main
struct BlygApp: App {
    @State private var model: LibraryModel
    private let watch: WatchBridge

    init() {
        BundledFonts.register()
        // The model and the bridge share one Keychain: the watch posts with the token this phone already holds.
        let model = BlygApp.makeModel()
        let bridge = WatchBridge(handler: WatchPostHandler(tokens: model.tokenStore, transport: BlygApp.apiTransport()))
        model.onConnectionsChanged = { bridge.publish() }
        bridge.start()
        _model = State(initialValue: model)
        watch = bridge
    }

    var body: some Scene {
        WindowGroup {
            ThemedRoot()
                .environment(model)
        }
    }

    static func makeModel() -> LibraryModel {
        var store: LibraryStore? = LibraryStore.appSupport()
        var tokens: any TokenStore = KeychainTokenStore()
        var follows: any FollowStore = KeychainFollowStore()
        var buildTimeline: @Sendable (Library) -> [TimelineEntry] = { $0.timeline() }
        var readingCache = ReadingCache(directory: store?.directory)
        var pictureFolder: URL? = PictureLoader.caches()
        #if DEBUG
        if LaunchFlags.has(LaunchFlags.inMemory) {
            store = nil
            readingCache = ReadingCache()
            pictureFolder = nil
            tokens = MemoryTokenStore()
            follows = MemoryFollowStore()
        }
        if LaunchFlags.has(LaunchFlags.useFixtures) {
            // The fixture blyg's posts are dated November 2026. The feed's window is measured from then (or from
            // `-feedNow`), so the UI tests and screenshots don't change as the calendar moves on.
            let now = LaunchFlags.value(after: LaunchFlags.feedNow).flatMap(BlygDate.parse) ?? Fixtures.now
            buildTimeline = { $0.timeline(now: now) }
        }
        #endif
        return LibraryModel(store: store, fetcher: fetcher(), tokens: tokens, follows: follows, transport: apiTransport(),
                            buildTimeline: buildTimeline, readingCache: readingCache, pictures: PictureLoader(fetcher: pictureFetcher(), directory: pictureFolder))
    }

    /// The fetcher of pictures in the feeds, with the DEBUG fixture network when the app runs with -useFixtures.
    static func pictureFetcher() -> URLSessionFetcher {
        let config = PictureLoader.configuration()
        #if DEBUG
        if LaunchFlags.has(LaunchFlags.useFixtures) { config.protocolClasses = [FixtureURLProtocol.self] }
        #endif
        return PictureLoader.fetcher(config)
    }

    /// The public-file fetcher, with the DEBUG fixture network when the app runs with -useFixtures.
    static func fetcher() -> URLSessionFetcher {
        let config = URLSessionFetcher.defaultConfiguration()
        #if DEBUG
        if LaunchFlags.has(LaunchFlags.useFixtures) { config.protocolClasses = [FixtureURLProtocol.self] }
        #endif
        return URLSessionFetcher(configuration: config)
    }

    /// The owner-API transport, with the DEBUG fixture network when the app runs with -useFixtures.
    static func apiTransport() -> URLSessionTransport {
        let config = URLSessionTransport.defaultConfiguration()
        #if DEBUG
        if LaunchFlags.has(LaunchFlags.useFixtures) { config.protocolClasses = [FixtureURLProtocol.self] }
        #endif
        return URLSessionTransport(configuration: config)
    }
}

/// Reads the Appearance setting in a view, not in the App: a change then updates the views below
/// instead of re-evaluating the whole scene (which left Settings unable to take a second tap).
struct ThemedRoot: View {
    @AppStorage(Appearance.storageKey) private var appearance: Appearance = Appearance.defaultValue
    @AppStorage(ColorTheme.storageKey) private var colors: ColorTheme = .pencilBlue

    var body: some View {
        let theme = Theme(appearance: appearance, colors: colors)
        RootView()
            .environment(\.theme, theme)
            .tint(theme.pencil)
            .preferredColorScheme(colors.scheme)
    }
}
