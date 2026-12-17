import Foundation

/// Whether a connected blyg's token can post, read from the operations its Studio lists for that token in
/// `GET {api}/capabilities`. Studio lists only the operations the token's permissions allow (its
/// `operationAvailability`, read in Studio's source at 0.50.0, 0.55.0, 0.65.0 and 0.80.0), so asking writes nothing
/// and needs no permission beyond the token itself.
/// `createItem` needs the draft permission, as do the photo uploads, the edit that places them and the trial render
/// behind the Size control; `publishItem` needs the publish permission.
nonisolated struct PostingAccess: Sendable, Equatable {
    var canDraft: Bool
    var canPublish: Bool

    /// Nil when the Studio lists no operations: then nothing is claimed either way, and no warning shows.
    init?(_ capabilities: StudioCapabilities) {
        guard let operations = capabilities.operations else { return nil }
        canDraft = operations.contains("createItem")
        canPublish = operations.contains("publishItem")
    }

    init(canDraft: Bool, canPublish: Bool) {
        self.canDraft = canDraft
        self.canPublish = canPublish
    }

    /// What goes wrong when posting with this token, or nil when nothing does.
    func problem(blygTitle: String) -> String? {
        switch (canDraft, canPublish) {
        case (true, true): nil
        case (false, false): "The token for \(blygTitle) can't make drafts or publish, so posting to it will fail."
        case (false, true): "The token for \(blygTitle) can't make drafts, so posting to it will fail."
        case (true, false): "The token for \(blygTitle) can't publish, so a post would stop at a draft in Studio."
        }
    }

    /// The whole warning, or nil when nothing goes wrong: the problem, how to make a token that can post, then
    /// `reconnect`, the sentence saying where to connect again with it, which differs by screen.
    func warning(blygTitle: String, reconnect: String) -> String? {
        guard let problem = problem(blygTitle: blygTitle) else { return nil }
        return "\(problem) Make a new token in Studio → More → Client access with read, draft and publish ticked. \(reconnect)"
    }
}
