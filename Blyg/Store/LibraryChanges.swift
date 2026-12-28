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
    /// connected or chosen, and any member this doesn't know of), and when a post library.json has is edited or taken
    /// away (§13.4): then its text has to leave the disk.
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
            expected.manifest = now.manifest
            expected.lastError = now.lastError
            expected.items = now.items
            expected.feed = now.feed
            expected.publicTheme = now.publicTheme
            guard expected == now, was.isFeed == now.isFeed, was.items.allSatisfy({ id, item in
                now.items[id].map { item.document == nil || $0.document == item.document } ?? false
            }) else { return nil }
            var change = now
            change.items = now.items.filter { was.items[$0.key] != $0.value }
            blygs[place] = change
        }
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
