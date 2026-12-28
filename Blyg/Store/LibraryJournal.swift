import CryptoKit
import Foundation

/// What refreshes brought since library.json was last written whole: library.changes, beside it. Lines of a checksum and
/// some JSON, the first naming the library.json they belong to (its `saveID`), then one per save. A save is one line, so
/// one cut short by the app being killed is dropped whole. Lines hold values, not differences: they're applied in order.
nonisolated enum LibraryJournal {
    private struct Head: Codable { var base: String }

    /// One save: what changed since the one before, by each blyg's place in the library. Places stay put for as long as a
    /// journal does, since a change to what's followed isn't kept in one.
    struct Changes: Codable {
        /// The blygs a refresh changed, whole except for `items`, which has only the posts that are new or changed.
        var blygs: [Int: SavedBlyg] = [:]
        /// The blygs a refresh found as they were: only when that was has changed.
        var refreshed: [Int: Date] = [:]

        var isEmpty: Bool { blygs.isEmpty && refreshed.isEmpty }

        /// Nil when the change has to go into library.json itself. That's anything a refresh doesn't bring (what's
        /// followed, connected or chosen, and any member this doesn't know of), so older builds find it there too; and
        /// anything that takes a post or its content away (§13.4), or puts other content in its place: what was there has
        /// to leave the disk, not be added to.
        init?(from old: Library, to new: Library) {
            var oldRest = old, newRest = new
            oldRest.blygs = []
            newRest.blygs = []
            guard oldRest == newRest, old.blygs.count == new.blygs.count else { return nil }
            for (place, (was, now)) in zip(old.blygs, new.blygs).enumerated() {
                var refreshedOnly = was
                refreshedOnly.lastRefresh = now.lastRefresh
                if refreshedOnly == now {
                    if was.lastRefresh == now.lastRefresh { continue }
                    if let at = now.lastRefresh { refreshed[place] = at; continue }
                }
                var expected = refreshedOnly
                expected.manifest = now.manifest
                expected.lastError = now.lastError
                expected.items = now.items
                expected.feed = now.feed
                expected.publicTheme = now.publicTheme
                guard expected == now, was.isFeed == now.isFeed else { return nil }
                for (id, item) in was.items {
                    guard let kept = now.items[id], item.document == nil || kept.document == item.document else { return nil }
                }
                var change = now
                change.items = now.items.filter { was.items[$0.key] != $0.value }
                blygs[place] = change
            }
        }

        /// False, with nothing changed, if these aren't changes to this library.
        func apply(to library: inout Library) -> Bool {
            let places = library.blygs.indices
            guard refreshed.keys.allSatisfy(places.contains),
                  blygs.allSatisfy({ places.contains($0) && library.blygs[$0].origin == $1.origin }) else { return false }
            for (place, at) in refreshed { library.blygs[place].lastRefresh = at }
            for (place, change) in blygs {
                var items = library.blygs[place].items
                library.blygs[place].items = [:] // so there's one copy of them, changed in place
                items.merge(change.items) { $1 }
                library.blygs[place] = change
                library.blygs[place].items = items
            }
            return true
        }
    }

    /// The lines that add `changes` to a journal; the first ones in it begin with its head.
    static func lines(for changes: Changes, base saveID: String, first: Bool) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601 // as library.json has them
        return try (first ? line(encoder.encode(Head(base: saveID))) : Data()) + line(encoder.encode(changes))
    }

    /// Brings `library`, as read from the library.json with this `saveID`, up to the last save the journal has whole.
    /// `length`: how much of the journal that took, 0 if it belongs to another library.json; the next save goes there.
    /// `damaged`: it stopped at something other than an end cut short, so saves after that may be missing.
    static func replay(_ journal: Data, base saveID: String, onto library: inout Library) -> (length: Int, damaged: Bool) {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var length = 0
        while let end = journal[(journal.startIndex + length)...].firstIndex(of: newline) {
            guard let json = checked(journal[(journal.startIndex + length)..<end]) else { return (length, true) }
            if length == 0 {
                guard let head = try? decoder.decode(Head.self, from: json) else { return (0, true) }
                guard head.base == saveID else { return (0, false) }
            } else {
                guard let changes = try? decoder.decode(Changes.self, from: json), changes.apply(to: &library) else { return (length, true) }
            }
            length = end + 1 - journal.startIndex
        }
        return (length, false)
    }

    private static let newline = UInt8(ascii: "\n") // never inside the JSON, which escapes it
    private static let checksumLength = SHA256.byteCount * 2

    private static func checksum(_ json: Data) -> Data {
        let digits = Array("0123456789abcdef".utf8)
        return Data(SHA256.hash(data: json).flatMap { [digits[Int($0 >> 4)], digits[Int($0 & 15)]] })
    }

    private static func line(_ json: Data) -> Data { checksum(json) + Data(" ".utf8) + json + Data([newline]) }

    /// The JSON of a line, if it's as it was written.
    private static func checked(_ line: Data) -> Data? {
        let json = line.dropFirst(checksumLength + 1)
        guard !json.isEmpty, line.prefix(checksumLength + 1) == checksum(json) + Data(" ".utf8) else { return nil }
        return json
    }
}
