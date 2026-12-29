import Foundation
import UIKit

/// Gets the pictures in the feeds' rows. Each is made at the row's own size (`RowImage`) and kept small while the app runs, so
/// scrolling back doesn't download it again. Nothing is written to disk, which holds for a draft's picture as for any other.
/// Where nothing is kept it does what `AsyncImage` does: it asks the server each time a row appears.
final class PictureLoader {
    static let shared: PictureLoader = {
        // Until build 18 the rows' pictures went through the system's cache on disk, drafts' among them. Nothing uses it now.
        Task.detached(priority: .utility) { URLCache.shared.removeAllCachedResponses() }
        return PictureLoader()
    }()

    /// The most one picture's download may hold. A 48 MP photo is about 10 MB.
    nonisolated static let mostBytes = 64 * 1024 * 1024
    /// Downloads at once: more than the rows a screen shows, so a row on screen never waits for a place.
    static let mostAtOnce = 8

    /// The time, and the wait before a failed picture is asked for once more: tests pass their own.
    var now: () -> Date = { .now }
    var pause: () async -> Void = { try? await Task.sleep(for: .seconds(3)) }

    private let fetcher: any Fetching
    private let maker = Maker()
    /// Ready to draw, for the rows near by.
    private let ready = NSCache<NSURL, Box<RowImage>>()
    /// Packed, about 150 KB each: a feed's worth.
    private let packed = NSCache<NSURL, Box<PackedRowImage>>()

    private final class Box<Value> { let value: Value; init(_ value: Value) { self.value = value } }

    /// `warnings` is where iOS says that memory is short.
    init(fetcher: any Fetching = URLSessionFetcher(configuration: PictureLoader.configuration(), limit: PictureLoader.mostBytes),
         mostReady: Int = 16 * 1024 * 1024, mostPacked: Int = 32 * 1024 * 1024, warnings: NotificationCenter = .default) {
        self.fetcher = fetcher
        ready.totalCostLimit = mostReady
        packed.totalCostLimit = mostPacked
        warnings.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.ready.removeAllObjects()
                self?.packed.removeAllObjects()
            }
        }
    }

    /// Waits as long for an answer as `AsyncImage` does, but leaves nothing on disk and sends no cookies.
    static func configuration() -> URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpShouldSetCookies = false
        return config
    }

    // MARK: For a row

    /// What's ready, for a row to draw at once.
    func inMemory(_ url: URL) -> RowImage? { ready.object(forKey: url as NSURL)?.value }

    /// Shows the picture at `url` for a row `width` pixels wide: what's kept of it at once, then the server's, unless the kept
    /// one is wide enough and the server said it's still good.
    func load(_ url: URL, width: Int, show: (RowImage) -> Void) async {
        var kept = inMemory(url)
        if kept == nil, let made = await packed.object(forKey: url as NSURL)?.value.unpacked() {
            guard !Task.isCancelled else { return }
            keepReady(made, for: url)
            kept = made
        }
        if let kept {
            show(kept)
            if kept.fills(width), kept.freshness.until > now() { return }
        }
        for isLast in [false, true] {
            let answer = await download(url, width: width, kept: kept)
            // A row that shows another picture by now is left alone.
            guard !Task.isCancelled else { return }
            if let picture = answer.picture {
                show(picture)
                kept = picture
            }
            if isLast || kept?.fills(width) == true { return }
            if answer.picture == nil { // otherwise the row grew while it was made, and it's asked for again at once
                guard answer.mayPass else { return }
                await pause()
                guard !Task.isCancelled else { return }
            }
        }
    }

    // MARK: Downloads

    private struct Answer {
        var picture: RowImage?
        /// It failed in a way that may pass: no connection, or a server in trouble.
        var mayPass = false
    }

    /// One picture on its way, whichever rows are waiting for it.
    private final class Download {
        let url: URL
        var width: Int
        let kept: RowImage?
        var waiting: [UUID: CheckedContinuation<Answer, Never>] = [:]
        /// Nil until it has begun.
        var task: Task<Void, Never>?

        init(url: URL, width: Int, kept: RowImage?) { self.url = url; self.width = width; self.kept = kept }
    }

    /// In the order they were asked for.
    private var downloads: [Download] = []

    private func download(_ url: URL, width: Int, kept: RowImage?) async -> Answer {
        let id = UUID()
        let download = downloads.first { $0.url == url } ?? Download(url: url, width: width, kept: kept)
        download.width = max(download.width, width)
        // Last in the list is next in line, also when it's scrolled to again.
        downloads.removeAll { $0 === download }
        downloads.append(download)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                download.waiting[id] = continuation
                startNext()
            }
        } onCancel: {
            Task { @MainActor in self.leave(download, id) }
        }
    }

    /// The row has gone. A download that has begun goes on while there's room, and is kept for the row's return.
    private func leave(_ download: Download, _ id: UUID) {
        download.waiting.removeValue(forKey: id)?.resume(returning: Answer())
        if download.task == nil, download.waiting.isEmpty { downloads.removeAll { $0 === download } }
    }

    private func startNext() {
        while let next = downloads.last(where: { $0.task == nil }) {
            if downloads.count(where: { $0.task != nil }) >= Self.mostAtOnce {
                // A row on screen takes the place of a download that no row waits for any more.
                guard let left = downloads.first(where: { $0.task != nil && $0.waiting.isEmpty }) else { return }
                left.task?.cancel()
                downloads.removeAll { $0 === left }
            }
            next.task = Task { await run(next) }
        }
    }

    private func run(_ download: Download) async {
        let answer = await ask(download)
        downloads.removeAll { $0 === download }
        for waiting in download.waiting.values { waiting.resume(returning: answer) }
        download.waiting = [:]
        startNext()
    }

    private func ask(_ download: Download) async -> Answer {
        let url = download.url
        // Only a copy that's good enough can stand if the server says it hasn't changed.
        let known = download.kept.flatMap { $0.fills(download.width) ? $0 : nil }
        do {
            let answer = try await Self.fetch(url, with: fetcher, headers: known?.freshness.questions ?? [:])
            if answer.status == 304, var known {
                known.freshness = PictureFreshness(answer, now: now(), after: known.freshness)
                keepReady(known, for: url)
                if var small = packed.object(forKey: url as NSURL)?.value {
                    small.freshness = known.freshness
                    keepPacked(small, for: url)
                }
                return Answer(picture: known)
            }
            if answer.status == 404 || answer.status == 410 { // taken down: so is the copy
                ready.removeObject(forKey: url as NSURL)
                packed.removeObject(forKey: url as NSURL)
            }
            guard answer.isOK else { return Answer(mayPass: answer.status >= 500) }
            // The download's place is held until it's made: this is what takes the memory.
            let made = await maker.make(answer.data, width: download.width, freshness: PictureFreshness(answer, now: now()))
            guard let made else { return Answer() }
            keepReady(made.picture, for: url)
            if let small = made.packed { keepPacked(small, for: url) }
            return Answer(picture: made.picture)
        } catch is FetchError { // too large, or not an address to fetch
            return Answer()
        } catch {
            return Answer(mayPass: true)
        }
    }

    @concurrent private nonisolated static func fetch(_ url: URL, with fetcher: any Fetching, headers: [String: String]) async throws -> FetchResult {
        switch url.scheme?.lowercased() {
        case "data": return FetchResult(data: try Data(contentsOf: url), finalURL: url, status: 200) // written out in the post itself
        case "https", "http": return try await fetcher.get(url, headers: headers)
        default: throw FetchError.notHTTP
        }
    }

    private func keepReady(_ picture: RowImage, for url: URL) { ready.setObject(Box(picture), forKey: url as NSURL, cost: picture.cost) }
    private func keepPacked(_ picture: PackedRowImage, for url: URL) { packed.setObject(Box(picture), forKey: url as NSURL, cost: picture.data.count) }

    /// Makes pictures one at a time: a large one can take as much memory as all of it unpacked while it's read.
    private actor Maker {
        func make(_ data: Data, width: Int, freshness: PictureFreshness) -> (picture: RowImage, packed: PackedRowImage?)? {
            autoreleasepool {
                RowImage(data: data, width: width, freshness: freshness).map { ($0, PackedRowImage($0)) }
            }
        }
    }
}
