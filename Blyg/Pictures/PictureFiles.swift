import CryptoKit
import Foundation
import os

/// The small copies of the feeds' pictures, in this app's Caches folder: one folder for each blyg or Studio, in it one for each
/// of a Studio's subscriptions, so that deleting a folder deletes everything kept with those posts. Names are hashes, so they
/// don't say what was read. `PictureLoader` decides what may be saved, and in what order.
actor PictureFiles {
    /// One file: the small copy, and what's needed to ask whether the server's has changed.
    nonisolated struct Saved: Codable, Sendable {
        var image: Data
        var width: Int
        var isWhole: Bool
        var freshness: PictureFreshness

        /// For a row `width` pixels wide, or as near as this copy comes.
        @concurrent func picture(width: Int) async -> RowImage? {
            guard var made = RowImage(data: image, width: width, freshness: freshness) else { return nil }
            if made.isWhole { // this copy has nothing to spare: it's as good as when it was saved
                made.width = self.width
                made.isWhole = isWhole
            }
            return made
        }
    }

    /// About 600 pictures: three feeds' worth of 200.
    static let mostBytes = 100 * 1024 * 1024
    static let longestUnused = 30.0 * 86_400

    private let folder: URL
    private let mostBytes: Int
    /// What the files take together, once they've been counted.
    private var total: Int?

    init(folder: URL, mostBytes: Int = PictureFiles.mostBytes) { self.folder = folder; self.mostBytes = mostBytes }

    func read(_ url: URL, in place: PicturePlace) -> Saved? {
        let file = file(url, in: place)
        guard let data = try? Data(contentsOf: file), let saved = try? PropertyListDecoder().decode(Saved.self, from: data) else { return nil }
        // Its date says when it was last shown: the ones longest unused go first.
        try? FileManager.default.setAttributes([.modificationDate: Date.now], ofItemAtPath: file.path(percentEncoded: false))
        return saved
    }

    func write(_ picture: RowImage, for url: URL, in place: PicturePlace) {
        guard let image = picture.encoded else { return }
        write(Saved(image: image, width: picture.width, isWhole: picture.isWhole, freshness: picture.freshness), to: file(url, in: place))
        if let total, total > mostBytes { trim() }
    }

    /// The server says the picture is still the same.
    func renew(_ url: URL, in place: PicturePlace, _ freshness: PictureFreshness) {
        guard var saved = read(url, in: place) else { return }
        saved.freshness = freshness
        write(saved, to: file(url, in: place))
    }

    private func write(_ saved: Saved, to file: URL) {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        do {
            let data = try encoder.encode(saved)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            let before = total == nil ? 0 : (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            try data.write(to: file, options: .atomic)
            total = total.map { $0 + data.count - before }
        } catch {
            Log.store.error("couldn't save a feed picture: \(error.localizedDescription, privacy: .public)")
        }
        if total == nil { total = all().reduce(0) { $0 + $1.bytes } }
    }

    // MARK: Deleting

    /// One picture, whichever posts it was saved with.
    func delete(_ url: URL) {
        let name = Self.hash(url.absoluteString)
        for file in all() where file.url.lastPathComponent == name { remove(file.url) }
    }

    func delete(_ place: PicturePlace) { remove(folder(of: place)) }
    func delete(studio: URL) { remove(folder(ofStudio: studio)) }

    private func remove(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
        total = nil
    }

    func tidy(keeping places: [PicturePlace], studios: [URL], now: Date = .now) {
        // Until build 18 the feed's pictures went through the system's own cache, drafts' among them. Nothing uses it now.
        if URLCache.shared.currentDiskUsage > 0 { URLCache.shared.removeAllCachedResponses() }
        let kept = Set((places.map(folder(of:)) + studios.map(folder(ofStudio:))).map(\.lastPathComponent))
        let found = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for source in found where !kept.contains(source.lastPathComponent) { remove(source) }
        for file in all() where now.timeIntervalSince(file.used) > Self.longestUnused { remove(file.url) }
        trim()
    }

    /// Over the limit, the ones longest unused go, down to four fifths of it so that this isn't done for every picture.
    private func trim() {
        let files = all().sorted { $0.used < $1.used }
        var bytes = files.reduce(0) { $0 + $1.bytes }
        if bytes > mostBytes {
            for file in files where bytes > mostBytes / 5 * 4 {
                try? FileManager.default.removeItem(at: file.url)
                bytes -= file.bytes
            }
        }
        total = bytes
    }

    private func all() -> [(url: URL, bytes: Int, used: Date)] {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        guard let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: Array(keys)) else { return [] }
        return files.compactMap { item in
            guard let url = item as? URL, let about = try? url.resourceValues(forKeys: keys), about.isRegularFile == true else { return nil }
            return (url, about.fileSize ?? 0, about.contentModificationDate ?? .distantPast)
        }
    }

    // MARK: Names

    private func file(_ url: URL, in place: PicturePlace) -> URL { folder(of: place).appending(path: Self.hash(url.absoluteString)) }

    private func folder(of place: PicturePlace) -> URL {
        switch place {
        case .blyg(let origin): folder.appending(path: Self.hash("blyg " + origin.absoluteString), directoryHint: .isDirectory)
        case .studio(let origin, let subscription):
            folder(ofStudio: origin).appending(path: Self.hash(subscription), directoryHint: .isDirectory)
        }
    }

    private func folder(ofStudio origin: URL) -> URL {
        folder.appending(path: Self.hash("studio " + origin.absoluteString), directoryHint: .isDirectory)
    }

    private static func hash(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
