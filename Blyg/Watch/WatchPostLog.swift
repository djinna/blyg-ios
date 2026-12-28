import Foundation
import os
import Synchronization

/// How far each post from the watch got, by the watch's draft id, so Try again never posts it twice. It's kept in a file
/// because iOS may close Blyglet between two tries, or while it waits to hear whether a post was published.
/// The file holds ids and progress only: never the words, never a token.
nonisolated final class WatchPostLog: Sendable {
    private struct Entry: Codable {
        var id: String
        var origin: URL
        /// The draft in the blyg's Studio, as in `UnfinishedPost.Sent`.
        var item: String?
        var revision = 0
        var isWhole = false
        var mayBePublic = false
        var posted = false
    }

    /// The watch holds one draft at a time, so a retry is always of a recent one.
    private static let limit = 20

    private let file: URL?
    private let entries: Mutex<[Entry]>

    /// Without a `directory`, nothing outlives this object.
    init(directory: URL?) {
        file = directory?.appending(path: "watch-posts.json")
        var saved: [Entry] = []
        if let file, FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) {
            do { saved = try JSONDecoder().decode([Entry].self, from: Data(contentsOf: file)) }
            catch { Log.store.error("watch posts unreadable: \(error.localizedDescription, privacy: .public)") }
        }
        // The app may have closed while publishing the whole post, before it could note that the answer was lost.
        for index in saved.indices where saved[index].isWhole { saved[index].mayBePublic = true }
        entries = Mutex(saved)
    }

    func isPosted(_ post: WatchPost) -> Bool { entries.withLock { $0.contains { $0.id == post.id && $0.posted } } }

    func sent(for post: WatchPost) -> UnfinishedPost.Sent? {
        entries.withLock { entries in
            guard let entry = entries.first(where: { $0.id == post.id && $0.origin == post.origin }), let item = entry.item else { return nil }
            // The text is only needed to add photos or a quote to it, which a watch post never has.
            return .init(id: item, contentMd: "", revision: entry.revision, isWhole: entry.isWhole, mayBePublic: entry.mayBePublic)
        }
    }

    func keep(_ sent: UnfinishedPost.Sent, for post: WatchPost) {
        put(Entry(id: post.id, origin: post.origin, item: sent.id, revision: sent.revision, isWhole: sent.isWhole, mayBePublic: sent.mayBePublic))
    }

    func notePosted(_ post: WatchPost) { put(Entry(id: post.id, origin: post.origin, posted: true)) }

    /// Written before it returns: the caller goes on to publish.
    private func put(_ entry: Entry) {
        entries.withLock { entries in
            entries.removeAll { $0.id == entry.id }
            entries.append(entry)
            entries.removeFirst(max(0, entries.count - Self.limit))
            guard let file else { return }
            do {
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try JSONEncoder().encode(entries).write(to: file, options: .atomic)
            } catch { Log.store.error("watch posts not saved: \(error.localizedDescription, privacy: .public)") }
        }
    }
}
