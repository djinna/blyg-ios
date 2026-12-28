import Foundation
import os
import UIKit

/// Whose posts a picture is kept with, so that it's deleted when they are.
nonisolated enum PicturePlace: Hashable, Sendable {
    /// A blyg or feed on this phone's own list.
    case blyg(URL)
    /// One subscription in a connected Studio's feeds, or its owner's own posts (`ReplyQuote.ownSubscription`).
    case studio(URL, subscription: String)
}

/// Whether a post's picture may be saved.
nonisolated enum PictureKeeping: Hashable, Sendable {
    /// With the saved copy of the post.
    case saved(PicturePlace)
    /// In memory only: the post isn't saved either.
    case shown
    /// In memory only, and a copy saved when a public post showed it is deleted: a draft or private post.
    case secret

    init(for entry: TimelineEntry) {
        self = if entry.notPublic != nil { .secret }
        else if !entry.isSaved { .shown }
        else if let item = entry.studioItem { .saved(.studio(item.studio, subscription: item.subscription)) }
        else { .saved(.blyg(entry.origin)) }
    }
}

/// Gets the pictures in the feeds' rows. Each is downloaded once, made at the row's own size (`RowImage`) and kept small: in
/// memory for the rows near by, and on disk (`PictureFiles`) for scrolling back and for the next launch.
///
/// Downloads go to memory, never to a file: a draft's picture must leave nothing on the phone's disk, and only what's kept on
/// purpose is written. No cookies, no credentials, no shared cache.
final class PictureLoader {
    /// The most one picture's download may hold. A 48 MP photo is about 10 MB.
    nonisolated static let mostBytes = 32 * 1024 * 1024
    /// Downloads at once, in all and from one server, so one that doesn't answer can't hold up the others' pictures.
    static let mostAtOnce = 8, mostPerHost = 4
    /// A failed picture is asked for again after this long, and twice as long after each failure that follows.
    static let firstWait = 3.0
    /// A row waits this long at most to ask again. After that the picture waits for the row to come back.
    static let longestWait = 30.0

    /// Whether posts from a place are still kept on the phone: asked before a picture is saved with them.
    var isKept: (PicturePlace) -> Bool = { _ in true }
    /// The time, and waiting: tests pass their own.
    var now: () -> Date = { .now }
    var pause: (Double) async -> Void = { try? await Task.sleep(for: .seconds($0)) }

    private let fetcher: any Fetching
    private let files: PictureFiles?
    private let maker = Maker()
    private let memory = NSCache<NSURL, Held>()

    private final class Held { let picture: RowImage; init(_ picture: RowImage) { self.picture = picture } }

    /// `directory` nil saves nothing on disk (tests, and screenshots). `warnings` is where iOS says that memory is short.
    init(fetcher: any Fetching = PictureLoader.fetcher(), directory: URL? = nil, mostInMemory: Int = 48 * 1024 * 1024,
         warnings: NotificationCenter = .default) {
        self.fetcher = fetcher
        files = directory.map { PictureFiles(folder: $0) }
        memory.totalCostLimit = mostInMemory
        warnings.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.memory.removeAllObjects() }
        }
    }

    /// Where the small copies go: iOS may empty it when the phone is short of room, and doesn't back it up.
    static func caches() -> URL { URL.cachesDirectory.appending(path: "Blyg/pictures", directoryHint: .isDirectory) }

    static func configuration() -> URLSessionConfiguration {
        let config = URLSessionFetcher.defaultConfiguration()
        config.urlCache = nil
        // A large picture on a slow network takes minutes; one that stops arriving is still given up after 20 s.
        config.timeoutIntervalForResource = 600
        config.httpAdditionalHeaders = ["Accept": "*/*"]
        return config
    }

    nonisolated static func fetcher(_ configuration: URLSessionConfiguration) -> URLSessionFetcher {
        URLSessionFetcher(configuration: configuration, limit: mostBytes)
    }

    static func fetcher() -> URLSessionFetcher { fetcher(configuration()) }

    // MARK: For a row

    /// What's in memory, for a row to draw at once.
    func inMemory(_ url: URL) -> RowImage? { memory.object(forKey: url as NSURL)?.picture }

    /// Shows the picture at `url` for a row `width` pixels wide: what's kept of it at once, then the server's, when nothing is
    /// kept, it's too small for the row, or it's time to ask whether it has changed.
    func load(_ url: URL, width: Int, keeping: PictureKeeping, show: (RowImage) -> Void) async {
        if keeping == .secret { hide(url) }
        var kept = inMemory(url)
        if kept?.fills(width) != true, case .saved(let place) = keeping, let saved = await files?.read(url, in: place) {
            guard !Task.isCancelled else { return }
            if let made = await saved.picture(width: width), kept.map({ made.width > $0.width || made.isWhole }) ?? true {
                kept = made
                remember(made, for: url)
            }
        }
        if let kept { show(kept) }
        if let kept, kept.fills(width), kept.freshness.until > now() { return }
        // Asked for when the row appears, and once more if that fails.
        for _ in 0..<2 {
            let wait = failures[url].map { $0.until.timeIntervalSince(now()) } ?? 0
            guard wait <= Self.longestWait else { return }
            if wait > 0 { await pause(wait) }
            guard !Task.isCancelled else { return }
            if let picture = await download(url, width: width, keeping: keeping, kept: kept) {
                show(picture)
                if picture.fills(width) { return }
                kept = picture // the row grew while it was on its way
            } else if kept?.fills(width) == true {
                return // it couldn't be asked whether it has changed: next time
            }
        }
    }

    // MARK: Downloads

    /// One picture on its way, whichever rows are waiting for it.
    private final class Download {
        let url: URL
        var width: Int
        var kept: RowImage?
        var places: Set<PicturePlace> = []
        var waiting: [UUID: CheckedContinuation<RowImage?, Never>] = [:]
        var started = false

        init(url: URL, width: Int, kept: RowImage?) { self.url = url; self.width = width; self.kept = kept }
        var host: String { url.host() ?? "" }
    }

    private struct Failure {
        var times: Int
        var until: Date
    }

    /// In the order they were asked for.
    private var downloads: [Download] = []
    private var failures: [URL: Failure] = [:]

    private func download(_ url: URL, width: Int, keeping: PictureKeeping, kept: RowImage?) async -> RowImage? {
        let id = UUID()
        let download: Download
        if let index = downloads.firstIndex(where: { $0.url == url }) {
            download = downloads[index]
            // Scrolled to again: next in line.
            if !download.started { downloads.append(downloads.remove(at: index)) }
        } else {
            download = Download(url: url, width: width, kept: kept)
            downloads.append(download)
        }
        download.width = max(download.width, width)
        if case .saved(let place) = keeping { download.places.insert(place) }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                download.waiting[id] = continuation
                startNext()
            }
        } onCancel: {
            Task { @MainActor in self.leave(download, id) }
        }
    }

    /// The row has gone. A download that has begun goes on, and is kept for its return; one that hasn't is dropped, so that
    /// the rows on screen come first.
    private func leave(_ download: Download, _ id: UUID) {
        download.waiting.removeValue(forKey: id)?.resume(returning: nil)
        if !download.started, download.waiting.isEmpty { downloads.removeAll { $0 === download } }
    }

    /// The last asked for goes first: it's the one on screen.
    private func startNext() {
        while downloads.count(where: \.started) < Self.mostAtOnce,
              let next = downloads.last(where: { waiting in
                  !waiting.started && downloads.count { $0.started && $0.host == waiting.host } < Self.mostPerHost
              }) {
            next.started = true
            Task { await run(next) }
        }
    }

    private func run(_ download: Download) async {
        let url = download.url
        var made: RowImage?
        var canSave = true
        do {
            // Only a copy that's good enough can stand if the server says it hasn't changed.
            let known = download.kept.flatMap { $0.fills(download.width) ? $0 : nil }
            let answer = try await Self.fetch(url, with: fetcher, headers: known?.freshness.questions ?? [:])
            canSave = !PictureFreshness.forbidsSaving(answer) && url.scheme?.lowercased() != "data"
            if answer.status == 304, var known {
                let freshness = PictureFreshness(answer, now: now(), after: known.freshness)
                known.freshness = freshness
                made = known
                failures[url] = nil
                if canSave { for place in places(for: download) { change { await $0.renew(url, in: place, freshness) } } }
            } else if answer.isOK {
                // Made one at a time, and the download's place held until then: this is what takes the memory.
                made = await maker.make(answer.data, width: download.width, freshness: PictureFreshness(answer, now: now()))
                if let made {
                    failures[url] = nil
                    if canSave { for place in places(for: download) { change { await $0.write(made, for: url, in: place) } } }
                } else {
                    failures[url] = Failure(times: 1, until: now().addingTimeInterval(86_400)) // not a picture, now or on a second look
                }
            } else {
                if answer.status == 404 || answer.status == 410 { // taken down: so is the copy
                    memory.removeObject(forKey: url as NSURL)
                    change { await $0.delete(url) }
                }
                noteFailure(of: url, passing: answer.status >= 500 || answer.status == 429 || answer.status == 408)
            }
        } catch is FetchError { // too large, or not an address to fetch
            failures[url] = Failure(times: 1, until: now().addingTimeInterval(86_400))
        } catch {
            noteFailure(of: url, passing: true, offline: (error as? URLError)?.code == .notConnectedToInternet)
        }
        if let made { remember(made, for: url) }
        downloads.removeAll { $0 === download }
        for waiting in download.waiting.values { waiting.resume(returning: made) }
        download.waiting = [:]
        startNext()
    }

    /// Where a finished download may be saved: with posts that are still kept, and never one that a private post shows.
    private func places(for download: Download) -> [PicturePlace] {
        secrets.contains(download.url) ? [] : download.places.filter(isKept)
    }

    @concurrent private nonisolated static func fetch(_ url: URL, with fetcher: any Fetching, headers: [String: String]) async throws -> FetchResult {
        let scheme = url.scheme?.lowercased()
        if scheme == "data" { // written out in the post itself
            return FetchResult(data: try Data(contentsOf: url), finalURL: url, status: 200, contentType: nil)
        }
        guard scheme == "https" || scheme == "http" else { throw FetchError.notHTTP }
        return try await fetcher.get(url, headers: headers)
    }

    /// With no network at all nobody was asked, so the wait doesn't grow.
    private func noteFailure(of url: URL, passing: Bool, offline: Bool = false) {
        let times = offline ? 1 : (failures[url]?.times ?? 0) + 1
        let wait = passing ? min(Self.firstWait * pow(2, Double(times - 1)), 60) : 300
        failures[url] = Failure(times: times, until: now().addingTimeInterval(wait))
    }

    private func remember(_ picture: RowImage, for url: URL) { memory.setObject(Held(picture), forKey: url as NSURL, cost: picture.cost) }

    /// Makes pictures one at a time: a large one takes up to 200 MB while it's read.
    private actor Maker {
        func make(_ data: Data, width: Int, freshness: PictureFreshness) -> RowImage? {
            autoreleasepool { RowImage(data: data, width: width, freshness: freshness) }
        }
    }

    // MARK: What's saved

    /// Pictures that a draft or private post has shown since the app opened: never saved, whichever other post shows them too.
    private var secrets: Set<URL> = []

    private func hide(_ url: URL) {
        guard secrets.insert(url).inserted else { return }
        change { await $0.delete(url) }
    }

    /// Deletes what's saved with a blyg that's no longer followed. Call it once `isKept` says so.
    func forget(_ place: PicturePlace) {
        memory.removeAllObjects()
        change { await $0.delete(place) }
    }

    /// Deletes what's saved of a Studio's feeds, when it's disconnected.
    func forget(studio: URL) {
        memory.removeAllObjects()
        change { await $0.delete(studio: studio) }
    }

    /// At launch: deletes what belongs to no blyg or Studio on the list, what hasn't been shown for a month, and, over the limit,
    /// what hasn't been shown for longest.
    func tidy(keeping places: [PicturePlace], studios: [URL]) {
        guard files != nil else { return }
        change { await $0.tidy(keeping: places, studios: studios) }
    }

    /// Changes on disk are made in the order they were asked for, so a picture can't be written after its blyg was unfollowed.
    private var last: Task<Void, Never>?

    private func change(_ change: @escaping @Sendable (PictureFiles) async -> Void) {
        guard let files else { return }
        last = Task { [last] in
            await last?.value
            await change(files)
        }
    }

    /// Returns once every change asked for so far is on disk.
    func written() async { await last?.value }
}
