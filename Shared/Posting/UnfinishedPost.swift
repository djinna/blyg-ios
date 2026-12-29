import Foundation

/// What a post that failed partway already has on its blyg, so tapping Post again carries on from there instead of sending
/// everything again and leaving a second draft. The screen that posts keeps one, in memory only: it goes when the screen does.
/// A post from the watch has its own too, and `onKeep` saves how far it got (`WatchPostLog`).
///
/// Only the very same post carries on: the same words, link, files, descriptions, sizes and order, answering and quoting the
/// same, to the same blyg. Anything changed means starting again with a new draft: Studio keeps the description a file was
/// first sent with, for one, so a draft can't always be put right.
actor UnfinishedPost {
    nonisolated struct Post: Sendable, Equatable {
        var api: URL
        var origin: URL
        var draft: PostDraft
        var replyTo: ReplyTarget?
        var quote: ReplyQuote?
    }

    /// The draft in Studio, as the last answer left it.
    nonisolated struct Sent: Sendable, Equatable {
        var id: String
        /// The text Studio made the draft with.
        var contentMd: String
        /// Studio raises it by one at every change, whoever makes it, so the same number means nothing has changed.
        var revision: Int
        /// One image line per file uploaded so far, in the post's order.
        var lines: [String] = []
        /// The draft holds the whole post: only publishing is left.
        var isWhole = false
        /// An answer to publishing was lost, so the post may be public already.
        var mayBePublic = false
    }

    /// Every version of the post that got as far as a draft, so changing it and changing it back finds its own again.
    private var kept: [(post: Post, sent: Sent)] = []

    /// Called at each `keep`, before it returns, so what it saves is saved before the next request goes out.
    private let onKeep: (@Sendable (Sent) -> Void)?

    init(onKeep: (@Sendable (Sent) -> Void)? = nil) { self.onKeep = onKeep }

    func sent(for post: Post) -> Sent? { kept.first { $0.post == post }?.sent }

    func keep(_ sent: Sent, for post: Post) {
        kept.removeAll { $0.post == post }
        kept.append((post, sent))
        onKeep?(sent)
    }
}
