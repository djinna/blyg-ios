import Foundation

/// The boxes on Studio's token form (More → Client access → Create a manual token), in Studio's order, each with the
/// words Studio writes beside it and what ticking it does in Blyglet. This is the one place that holds them: the token
/// explainer and the Connected screen read from here, and BUILD.md's Studio check list says to compare them with
/// Studio's `SCOPE_DESCRIPTIONS` (src/auth-scopes.ts) each month.
nonisolated enum StudioBoxes {
    /// The Studio release the labels were copied from.
    static let studioVersion = "0.80.0"

    struct Box: Identifiable, Equatable, Sendable {
        /// Studio's own name for the permission.
        var scope: String
        /// Studio's words, in full.
        var label: String
        /// What it does in Blyglet: one line.
        var inBlyglet: String
        /// Blyglet uses this box in the Everyday token.
        var everyday: Bool
        var id: String { scope }

        /// The first words, before Studio's first comma: what the explainer shows so a person finds the box by its name.
        var firstWords: String { String(label.prefix { $0 != "," }) }
    }

    static let all: [Box] = [
        Box(scope: "owner:read", label: "Read private drafts, reading material, media, and settings",
            inBlyglet: "Shows your Studio's feeds: Feed, Mentions, Saved, Background, Raw and your hoppers.", everyday: true),
        Box(scope: "owner:private", label: "Read and change private items, the notebook: their working copies, private versions and media",
            inBlyglet: "Not used in this version of Blyglet. Leave it off.", everyday: false),
        Box(scope: "owner:draft", label: "Create and edit drafts, upload media, and use configured AI generation",
            inBlyglet: "Writes your posts as drafts and sends their photos.", everyday: true),
        Box(scope: "owner:publish", label: "Publish, withdraw, refresh, pin, and change public item responses or media",
            inBlyglet: "Publishes your posts.", everyday: true),
        Box(scope: "owner:manage", label: "Change settings, subscriptions, signals, collections, and response moderation",
            inBlyglet: "Follows and unfollows blygs in your Studio, and asks it to look for new posts.", everyday: true),
        Box(scope: "reading:state", label: "Mark reading entries read or unread",
            inBlyglet: "Not used by Blyglet. Leave it off.", everyday: false),
        Box(scope: "owner:editorial", label: "Read the editorial queue that quote refresh leaves (flags and blocked threads), dismiss entries, and mark blocked threads for editing",
            inBlyglet: "Not used by Blyglet. Leave it off.", everyday: false),
    ]

    /// Where a Studio makes tokens (More, Client access).
    static func accessPage(of origin: URL) -> URL { origin.appending(path: "studio/access") }

    /// Where a Studio lists the blygs and feeds it follows, so a person can follow or unfollow there when the token can't.
    static func sourcesPage(of origin: URL) -> URL {
        URL(string: origin.appending(path: "studio/reading").absoluteString + "?view=sources") ?? origin.appending(path: "studio")
    }

    static func box(_ scope: String) -> Box? { all.first { $0.scope == scope } }

    /// The box following and unfollowing need.
    static var manage: Box { box("owner:manage") ?? all[4] }
}
