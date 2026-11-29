import Foundation

/// blygger.com's public directory of blygs (`blygs.json`), searched on the phone. The file is fetched whole, so
/// what's typed never leaves the phone. Listing there is opt-in, so it's never every blyg. Its shape isn't a settled
/// interface yet (blygger.org roadmap row 126), so it's read leniently: a listing that won't read is skipped.
/// A listing is only a pointer: choosing one adds its `origin` by the ordinary resolution (§12.1), so identity
/// always comes from the blyg itself, never from the directory's word.
nonisolated enum Directory {
    static let url = URL(string: "https://blygger.com/blygs.json")!
    /// A copy is kept for this long before it's fetched again.
    static let freshFor: TimeInterval = 60 * 60
    /// Typed text shorter than this isn't searched.
    static let minimumQuery = 2

    struct Listing: Sendable, Equatable, Identifiable {
        var origin: URL
        var title: String
        var author: String?
        var lastPost: Date?
        var id: URL { origin }
    }

    enum Failure: Error, Equatable { case unavailable }

    @concurrent static func fetch(with fetcher: any Fetching) async throws -> [Listing] {
        guard let result = try? await fetcher.get(url), result.isOK, let listings = decode(result.data) else {
            throw Failure.unavailable
        }
        return listings
    }

    /// nil if it isn't a directory at all (no `blygs` array); otherwise every listing that reads.
    static func decode(_ data: Data) -> [Listing]? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entries = object["blygs"] as? [Any] else { return nil }
        return entries.compactMap { entry -> Listing? in
            guard let entry = entry as? [String: Any], let text = entry["origin"] as? String,
                  let origin = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
                  let scheme = origin.scheme?.lowercased(), scheme == "https" || scheme == "http",
                  origin.host() != nil else { return nil }
            let title = (entry["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let author = ((entry["author"] as? [String: Any])?["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let lastPost = BlygDate.parse((entry["activity"] as? [String: Any])?["lastPost"] as? String)
            return Listing(origin: origin, title: title.isEmpty ? BlygURL.short(origin.absoluteString) : title,
                           author: author?.isEmpty == false ? author : nil, lastPost: lastPost)
        }
    }

    /// Typed text that can't be an address: no dot, colon or slash ("sam"). It's searched, not fetched:
    /// as an address it would be `https://sam/`, which is never a public blyg.
    static func isName(_ input: String) -> Bool {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        return !text.isEmpty && !text.contains(where: { $0 == "." || $0 == ":" || $0 == "/" })
    }

    /// The listings matching every word typed, in the title, the author's name or the address, ignoring case and
    /// accents. A typed address finds its blyg too: `https://example.com/` finds `example.com/blyg/`, and so does the
    /// near miss `blyg.example.com`. Best first: words that begin a word of the title or name, then the latest post.
    static func search(_ query: String, in listings: [Listing], limit: Int = 8) -> [Listing] {
        let words = fold(BlygURL.short(query)).split(whereSeparator: \.isWhitespace).map(String.init)
        guard words.joined().count >= minimumQuery else { return [] }
        let scored = listings.compactMap { listing -> (score: Int, listing: Listing)? in
            let title = fold(listing.title)
            let author = fold(listing.author ?? "")
            let address = fold(BlygURL.short(listing.origin.absoluteString))
            let host = fold(listing.origin.host() ?? "")
            let starts = (title + " " + author).split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            var score = 0
            for word in words {
                if starts.contains(where: { $0.hasPrefix(word) }) {
                    score += 2
                } else if title.contains(word) || author.contains(word) || address.contains(word) {
                    score += 1
                } else if word.contains("."), host.contains("."),
                          let typedHost = word.split(separator: "/").first, typedHost == host || typedHost.hasSuffix("." + host) {
                    score += 1
                } else {
                    return nil
                }
            }
            return (score, listing)
        }
        return scored.sorted { a, b in
            if a.score != b.score { return a.score > b.score }
            switch (a.listing.lastPost, b.listing.lastPost) {
            case let (x?, y?) where x != y: return x > y
            case (.some, nil): return true
            case (nil, .some): return false
            default: return a.listing.title.localizedStandardCompare(b.listing.title) == .orderedAscending
            }
        }
        .prefix(limit).map(\.listing)
    }

    static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}
