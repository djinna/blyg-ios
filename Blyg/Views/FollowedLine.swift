import Foundation

/// The result lines for following a blogroll or a Studio's list: what was followed, and what couldn't be, named,
/// each linked to its site so it can still be read there.
enum FollowedLine {
    /// "Followed 3 blygs and 2 feeds."
    static func text(blygs: Int, feeds: Int) -> String { "Followed \(count(blygs: blygs, feeds: feeds))." }

    /// "3 blygs and 2 feeds"
    static func count(_ follows: [SavedBlyg]) -> String {
        let feeds = follows.count(where: \.isFeed)
        return count(blygs: follows.count - feeds, feeds: feeds)
    }

    private static func count(blygs: Int, feeds: Int) -> String {
        let blygPart = blygs == 1 ? "1 blyg" : "\(blygs) blygs"
        guard feeds > 0 else { return blygPart }
        let feedPart = feeds == 1 ? "1 feed" : "\(feeds) feeds"
        return blygs > 0 ? "\(blygPart) and \(feedPart)" : feedPart
    }

    /// The names, comma-separated, each a link to its site when there is one.
    static func links(_ items: [LibraryModel.NotFollowed]) -> AttributedString {
        var out = AttributedString()
        for (index, item) in items.enumerated() {
            if index > 0 { out += AttributedString(", ") }
            var name = AttributedString(item.name)
            name.link = item.link
            out += name
        }
        return out
    }
}
