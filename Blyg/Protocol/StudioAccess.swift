import Foundation

/// What a connected Studio token can do, as Studio's `GET /capabilities` said when it was connected, kept with the
/// blyg so the app knows which source it reads from before the network answers. Studio lists the operations a token's
/// permissions allow, so asking writes nothing (the same reading `PostingAccess` makes).
nonisolated struct StudioAccess: Codable, Sendable, Equatable {
    /// `listReading`: the token has the read permission, and the device reads this Studio's feeds.
    var canRead: Bool
    /// `createSubscription` and `deleteSubscription`: the manage permission, which following and unfollowing need.
    var canManage: Bool
    /// `pollAllSubscriptions`: Studio can be asked to look for new posts at once (also the manage permission).
    var canPoll: Bool
    var canDraft: Bool
    var canPublish: Bool
    /// When the token stops working, from the end date the token itself carries. Nil when the token doesn't show one.
    /// For a sign-in, when the sign-in itself ends: from Studio 0.84 each renewal moves that 90 days on, before it never moves.
    var tokenEnds: Date?
    /// Signed in, rather than connected with a pasted token. Nil in a library saved before there was sign-in.
    var signedIn: Bool?

    /// Nil when the Studio lists neither operations nor permissions: then nothing is claimed either way.
    init?(_ capabilities: StudioCapabilities, credential: StudioCredential) {
        guard capabilities.operations != nil || capabilities.scopes != nil else { return nil }
        let operations = capabilities.operations
        let scopes = capabilities.scopes ?? []
        func has(_ operation: String, or scope: String) -> Bool {
            operations.map { $0.contains(operation) } ?? scopes.contains(scope)
        }
        canRead = has("listReading", or: "owner:read")
        canManage = has("createSubscription", or: "owner:manage") && has("deleteSubscription", or: "owner:manage")
        canPoll = has("pollAllSubscriptions", or: "owner:manage")
        canDraft = has("createItem", or: "owner:draft")
        canPublish = has("publishItem", or: "owner:publish")
        switch credential {
        case .pasted(let token): tokenEnds = TokenClaims.expiry(of: token)
        case .signedIn(let grant):
            signedIn = true
            tokenEnds = TokenClaims.signInEnd(of: grant.accessToken)
        }
    }

    init(canRead: Bool, canManage: Bool, canPoll: Bool? = nil, canDraft: Bool = true, canPublish: Bool = true,
         tokenEnds: Date? = nil, signedIn: Bool? = nil) {
        self.canRead = canRead; self.canManage = canManage; self.canPoll = canPoll ?? canManage
        self.canDraft = canDraft; self.canPublish = canPublish; self.tokenEnds = tokenEnds; self.signedIn = signedIn
    }

    /// A sign-in whose end moves on each time it's renewed: more than the 30 days an older Studio gives, with no end to speak of.
    func lastsWhileUsed(now: Date) -> Bool {
        signedIn == true && (tokenEnds.map { $0.timeIntervalSince(now) > 31 * 86_400 } ?? true)
    }

    /// How many days before the end the app starts to warn.
    static let warnDays = 5

    enum Notice: Equatable, Sendable {
        case none
        case endsSoon(Date)
        case ended(Date)
    }

    /// What to say about the token's end at `now`: nothing until `warnDays` before it, then when it ends, then that it has.
    func notice(now: Date) -> Notice {
        guard let ends = tokenEnds else { return .none }
        if ends <= now { return .ended(ends) }
        return ends.timeIntervalSince(now) <= Double(Self.warnDays) * 86_400 ? .endsSoon(ends) : .none
    }
}

/// What a Studio token says about itself. Studio's tokens are JWTs, so the end date is in the middle part, readable
/// without asking Studio. This only reads the claim; it never checks the signature, and nothing trusts it for access.
nonisolated enum TokenClaims {
    static func expiry(of token: String) -> Date? { date("exp", in: token) }

    /// When the sign-in a token belongs to ends, rather than the hour the token itself lasts.
    static func signInEnd(of token: String) -> Date? { date("grantExpires", in: token) }

    private static func date(_ claim: String, in token: String) -> Date? {
        let parts = token.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return nil }
        var base64 = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
        guard let data = Data(base64Encoded: base64),
              let claims = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let seconds = claims[claim] as? Double else { return nil }
        return Date(timeIntervalSince1970: seconds)
    }
}
