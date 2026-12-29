import CryptoKit
import Foundation

/// What refreshes brought since library.json was last written whole: library.changes, beside it. It's written anew at each
/// save, from the library as it is, so a mistake in one doesn't last to the next.
nonisolated struct LibraryChanges: Codable {
    /// The `saveID` of the library.json these belong to. They're never read with another.
    private var base: String
    /// The blygs a refresh changed, by their place in the library: whole except for `items`, which has only the posts added.
    private var blygs: [Int: SavedBlyg] = [:]
    /// The blygs a refresh found as they were: only when that was has changed.
    private var refreshed: [Int: Date] = [:]

    /// Nil when library.json has to be written whole. That's for any change a refresh doesn't bring (what's followed,
    /// connected or chosen, and any member this doesn't know of), and when something library.json has in an author's own
    /// words is edited or taken away, a post (§13.4) or the blyg's name: then the old words have to leave the disk.
    init?(from old: Library, to new: Library, base: String) {
        self.base = base
        var oldRest = old, newRest = new
        oldRest.blygs = []
        newRest.blygs = []
        guard oldRest == newRest, old.blygs.count == new.blygs.count else { return nil }
        for (place, (was, now)) in zip(old.blygs, new.blygs).enumerated() {
            var expected = was
            expected.lastRefresh = now.lastRefresh
            if expected == now {
                if was.lastRefresh == now.lastRefresh { continue }
                if let at = now.lastRefresh { refreshed[place] = at; continue }
            }
            expected.manifest.updated = now.manifest.updated // the rest is the author's to change, and rarely does
            expected.lastError = now.lastError
            expected.items = now.items
            expected.feed?.etag = now.feed?.etag
            expected.feed?.lastModified = now.feed?.lastModified
            expected.publicTheme = now.publicTheme
            expected.indexValidator = now.indexValidator
            guard expected == now, was.items.allSatisfy({ Self.isKept($1, in: now.items[$0]) }) else { return nil }
            var change = now
            change.items = now.items.filter { was.items[$0.key] != $0.value }
            blygs[place] = change
        }
    }

    /// Whether all that a saved post says is still there. A newer version may say the same.
    private static func isKept(_ was: SavedItem, in now: SavedItem?) -> Bool {
        guard let now else { return false }
        var expected = was
        expected.kind = now.kind
        expected.version = now.version
        expected.versionSeenAt = now.versionSeenAt
        if was.document == nil { expected.document = now.document }
        return expected == now
    }

    /// Nil if they aren't changes to this library.
    func applied(to library: Library) -> Library? {
        var library = library
        for (place, at) in refreshed {
            guard library.blygs.indices.contains(place) else { return nil }
            library.blygs[place].lastRefresh = at
        }
        for (place, change) in blygs {
            guard library.blygs.indices.contains(place), library.blygs[place].origin == change.origin else { return nil }
            let items = library.blygs[place].items.merging(change.items) { $1 }
            library.blygs[place] = change
            library.blygs[place].items = items
        }
        return library
    }

    /// The file: a checksum, then JSON.
    func data() throws -> Data {
        let json = try LibraryStore.encoder().encode(self)
        return Data(SHA256.hash(data: json)) + json
    }

    /// Nil if the file is damaged, or belongs to another library.json than `base`.
    init?(_ data: Data, for base: String) {
        let json = data.dropFirst(SHA256.byteCount)
        guard data.prefix(SHA256.byteCount) == Data(SHA256.hash(data: json)),
              let changes = try? LibraryStore.decoder().decode(Self.self, from: json), changes.base == base else { return nil }
        self = changes
    }
}
