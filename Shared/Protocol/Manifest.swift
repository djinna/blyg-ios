import Foundation

// The manifest of a blyg (spec 0.4, blygger.org/spec/0.4/), shared so the Share extension can resolve one.
// The rest of the public documents are in the app (`Documents.swift`).

/// `blyg.json`: the manifest (§6.1).
nonisolated struct Manifest: Codable, Sendable, Hashable {
    var blyg: String
    var title: String?
    var updated: String?
    var site: String?
    var generator: String?
    var author: Author?
    /// Where the feed and archive index live, origin-relative or absolute. Absent means the default path.
    var feed: String?
    var items: String?
    /// RFC 6570 level-1 templates for item and pinned-version documents (§6.1).
    var item: String?
    var pin: String?
    /// The publisher's curated blogroll, an OPML file (§11): origin-relative, and present only when it lists anyone.
    var blogroll: String?

    init(blyg: String, title: String? = nil, updated: String? = nil, site: String? = nil, generator: String? = nil,
         author: Author? = nil, feed: String? = nil, items: String? = nil, item: String? = nil, pin: String? = nil,
         blogroll: String? = nil) {
        self.blyg = blyg; self.title = title; self.updated = updated; self.site = site; self.generator = generator
        self.author = author; self.feed = feed; self.items = items; self.item = item; self.pin = pin
        self.blogroll = blogroll
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // The one test of "is this a manifest" (§12.1 step 2): a JSON object with a "blyg" version key.
        blyg = try c.decode(String.self, forKey: .blyg)
        title = c.lenient(String.self, .title)
        updated = c.lenient(String.self, .updated)
        site = c.lenient(String.self, .site)
        generator = c.lenient(String.self, .generator)
        author = c.lenient(Author.self, .author)
        feed = c.lenient(String.self, .feed)
        items = c.lenient(String.self, .items)
        item = c.lenient(String.self, .item)
        pin = c.lenient(String.self, .pin)
        blogroll = c.lenient(String.self, .blogroll)
    }
}

/// The opaque, self-asserted author object (§5.5). Only the display members are read.
nonisolated struct Author: Codable, Sendable, Hashable {
    var name: String?
    var url: String?
    var bio: String?

    init(name: String? = nil, url: String? = nil, bio: String? = nil) {
        self.name = name; self.url = url; self.bio = bio
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = c.lenient(String.self, .name)
        url = c.lenient(String.self, .url)
        bio = c.lenient(String.self, .bio)
    }
}

/// Decodes a value or yields nil, so one bad array element doesn't sink its neighbours.
nonisolated struct Lossy<T: Decodable & Sendable>: Decodable, Sendable {
    var value: T?
    init(from decoder: Decoder) throws { value = try? T(from: decoder) }
}

nonisolated extension KeyedDecodingContainer {
    func lenient<T: Decodable>(_ type: T.Type, _ key: Key) -> T? {
        (try? decodeIfPresent(type, forKey: key)) ?? nil
    }
}
