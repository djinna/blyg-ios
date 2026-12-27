import Foundation

/// An OPML file of follows: the format Studio imports (Sources) and blogrolls publish.
nonisolated enum OPML {
    struct Entry: Equatable, Sendable {
        var title: String
        /// A blyg's own address, or a plain feed's.
        var address: URL
        /// A plain RSS or Atom feed rather than a blyg.
        var isFeed: Bool
    }

    static func escape(_ text: String) -> String {
        var out = ""
        for character in text {
            switch character {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            case "\n", "\r", "\t": out += " "
            default: out.append(character)
            }
        }
        return out
    }

    static func make(title: String, entries: [Entry]) -> Data {
        var lines = ["<?xml version=\"1.0\" encoding=\"UTF-8\"?>", "<opml version=\"2.0\">",
                     "<head><title>\(escape(title))</title></head>", "<body>"]
        for entry in entries {
            let name = escape(entry.title.isEmpty ? (entry.address.host() ?? entry.address.absoluteString) : entry.title)
            let page = escape(entry.address.absoluteString)
            // A blyg's feed sits at its origin (§11), where Studio's import finds it; a plain feed is its own address.
            let feed = entry.isFeed ? page : escape(entry.address.appending(path: "feed.xml").absoluteString)
            lines.append("<outline type=\"rss\" text=\"\(name)\" title=\"\(name)\" xmlUrl=\"\(feed)\"" + (entry.isFeed ? "/>" : " htmlUrl=\"\(page)\"/>"))
        }
        lines += ["</body>", "</opml>", ""]
        return Data(lines.joined(separator: "\n").utf8)
    }
}
