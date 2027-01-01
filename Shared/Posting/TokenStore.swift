import Foundation
import Security

/// A blyg this phone can post to, as the Share extension sees it: no app storage needed, just the Keychain.
nonisolated struct Connection: Sendable, Equatable, Identifiable, Hashable {
    var origin: URL
    var title: String
    var api: URL
    var id: URL { origin }
}

/// Where Studio tokens and sign-ins live: one per blyg origin, never in the bundle, logs, files or backups.
nonisolated protocol TokenStore: Sendable {
    func credential(for origin: URL) -> StudioCredential?
    func save(_ credential: StudioCredential, for origin: URL, title: String, api: URL) throws
    /// Keeps a renewed sign-in, unless the blyg has been disconnected or signed in to again since.
    func replace(_ old: SignInGrant, with new: SignInGrant, for origin: URL) throws
    /// Another name for a connected blyg. What it's connected with stays as it is, even while that is being renewed.
    func rename(_ origin: URL, to title: String) throws
    func remove(for origin: URL)
    /// Every connected blyg, sorted by title.
    func connections() -> [Connection]
    /// Takes the one turn to renew a blyg's sign-in, across the app and the share sheet: what `endRenewal` needs, or nil
    /// while another has it. A turn older than `patience` was left by a process that ended, and is taken over.
    func beginRenewal(of origin: URL, now: Date, patience: TimeInterval) -> String?
    func endRenewal(of origin: URL, turn: String)
}

nonisolated extension TokenStore {
    func token(for origin: URL) -> String? { credential(for: origin)?.accessToken }

    func save(_ token: String, for origin: URL, title: String, api: URL) throws {
        try save(.pasted(token), for: origin, title: title, api: api)
    }

    /// A client for a connected blyg's Studio, which renews a sign-in as it goes. Nil when nothing is saved for it.
    func client(for origin: URL, api: URL, transport: any HTTPTransport) -> StudioClient? {
        guard let credential = credential(for: origin) else { return nil }
        return StudioClient(api: api, token: credential.accessToken, transport: transport,
                            keeper: credential.grant == nil ? nil : SignInKeeper(origin: origin, tokens: self, transport: transport))
    }

    func save(_ token: String, for origin: URL) throws {
        try save(token, for: origin, title: origin.host() ?? origin.absoluteString, api: StudioClient.apiBase(forOrigin: origin))
    }
}

nonisolated enum TokenStoreError: Error, Equatable {
    case keychain(OSStatus)
}

/// The Keychain, in the access group the Share extension can also read.
///
/// No access group is named here on purpose. A new item goes into the app's default group, which is the first
/// entry of `keychain-access-groups` in Blyg.entitlements and BlygShare.entitlements: `$(AppIdentifierPrefix)net.jdbb.blyg.shared`,
/// shared by both. Lookups search every group the target may use. So the code works under whichever team builds it;
/// naming the group would hard-code one team's ID.
nonisolated struct KeychainTokenStore: TokenStore {
    static let service = "net.jdbb.blyg.studio-token"
    /// One item per sign-in being renewed: who has the turn, and since when.
    static let renewalService = "net.jdbb.blyg.studio-renewal"

    private func query(_ origin: URL?, service: String = Self.service) -> [String: Any] {
        var q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecUseDataProtectionKeychain as String: true,
        ]
        if let origin { q[kSecAttrAccount as String] = origin.absoluteString }
        return q
    }

    func credential(for origin: URL) -> StudioCredential? {
        data(query(origin)).flatMap { String(data: $0, encoding: .utf8) }.map(StudioCredential.init(stored:))
    }

    private func data(_ query: [String: Any]) -> Data? {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }

    func replace(_ old: SignInGrant, with new: SignInGrant, for origin: URL) throws {
        guard credential(for: origin)?.grant?.refreshToken == old.refreshToken else { return }
        try update(origin, [kSecValueData as String: Data(StudioCredential.signedIn(new).stored.utf8)])
    }

    func rename(_ origin: URL, to title: String) throws {
        try update(origin, [kSecAttrLabel as String: title])
    }

    /// Changes an item that is there; one removed meanwhile stays removed.
    private func update(_ origin: URL, _ fields: [String: Any]) throws {
        let status = SecItemUpdate(query(origin) as CFDictionary, fields as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw TokenStoreError.keychain(status) }
    }

    /// The Keychain refuses a second item under the same name, whichever process adds it, and that makes it a lock the app and
    /// the share sheet share without an App Group.
    func beginRenewal(of origin: URL, now: Date, patience: TimeInterval) -> String? {
        let turn = "\(now.timeIntervalSince1970) \(UUID().uuidString)"
        let lock = query(origin, service: Self.renewalService)
        var add = lock
        add[kSecAttrGeneric as String] = Data(turn.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        if SecItemAdd(add as CFDictionary, nil) == errSecSuccess { return turn }
        guard let held = self.turn(of: origin) else { return nil } // given back just now: the next try gets it
        let since = Date(timeIntervalSince1970: Double(held.prefix { $0 != " " }) ?? 0)
        guard abs(now.timeIntervalSince(since)) > patience else { return nil }
        // Only if it's still that same old turn, so that two can't both take it over.
        let stale = lock.merging([kSecAttrGeneric as String: Data(held.utf8)]) { $1 }
        return SecItemUpdate(stale as CFDictionary, [kSecAttrGeneric as String: Data(turn.utf8)] as CFDictionary) == errSecSuccess ? turn : nil
    }

    func endRenewal(of origin: URL, turn: String) {
        SecItemDelete(query(origin, service: Self.renewalService).merging([kSecAttrGeneric as String: Data(turn.utf8)]) { $1 } as CFDictionary)
    }

    private func turn(of origin: URL) -> String? {
        var q = query(origin, service: Self.renewalService)
        q[kSecReturnAttributes as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess, let attributes = result as? [String: Any] else { return nil }
        return (attributes[kSecAttrGeneric as String] as? Data).map { String(decoding: $0, as: UTF8.self) }
    }

    func save(_ credential: StudioCredential, for origin: URL, title: String, api: URL) throws {
        let fields: [String: Any] = [
            kSecValueData as String: Data(try credential.stored.utf8),
            kSecAttrLabel as String: title,
            kSecAttrGeneric as String: Data(api.absoluteString.utf8),
        ]
        let update = SecItemUpdate(query(origin) as CFDictionary, fields as CFDictionary)
        if update == errSecSuccess { return }
        guard update == errSecItemNotFound else { throw TokenStoreError.keychain(update) }
        var add = query(origin).merging(fields) { $1 }
        // Readable after the first unlock (so the Share extension works), never synced or restored to another phone.
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(add as CFDictionary, nil)
        guard status == errSecSuccess else { throw TokenStoreError.keychain(status) }
    }

    func remove(for origin: URL) {
        SecItemDelete(query(origin) as CFDictionary)
    }

    /// The access group an item was saved in (for tests: it must be the group the Share extension shares).
    func accessGroup(for origin: URL) -> String? {
        var q = query(origin)
        q[kSecReturnAttributes as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess,
              let attributes = result as? [String: Any] else { return nil }
        return attributes[kSecAttrAccessGroup as String] as? String
    }

    func connections() -> [Connection] {
        var q = query(nil)
        q[kSecReturnAttributes as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitAll
        var result: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess,
              let items = result as? [[String: Any]] else { return [] }
        return items.compactMap { attributes -> Connection? in
            guard let account = attributes[kSecAttrAccount as String] as? String, let origin = URL(string: account) else { return nil }
            let title = (attributes[kSecAttrLabel as String] as? String) ?? origin.host() ?? account
            let saved = (attributes[kSecAttrGeneric as String] as? Data).flatMap { URL(string: String(decoding: $0, as: UTF8.self)) }
            // Checked again on the way out: an item saved before connect checked the URL may still hold a bad one.
            // A blyg that isn't https is no connection at all.
            guard let api = StudioClient.trustedAPI(saved, forOrigin: origin) else { return nil }
            return Connection(origin: origin, title: title, api: api)
        }
        .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }
}

/// For tests, UI tests and screenshots: forgets everything when the app quits.
nonisolated final class MemoryTokenStore: TokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var held: [URL: (StudioCredential, Connection)] = [:]
    private var turns: [URL: (String, Date)] = [:]

    func credential(for origin: URL) -> StudioCredential? { lock.withLock { held[origin]?.0 } }
    func save(_ credential: StudioCredential, for origin: URL, title: String, api: URL) throws {
        lock.withLock { held[origin] = (credential, Connection(origin: origin, title: title, api: api)) }
    }
    func replace(_ old: SignInGrant, with new: SignInGrant, for origin: URL) throws {
        lock.withLock { if held[origin]?.0.grant?.refreshToken == old.refreshToken { held[origin]?.0 = .signedIn(new) } }
    }
    func rename(_ origin: URL, to title: String) throws { lock.withLock { held[origin]?.1.title = title } }
    func remove(for origin: URL) { _ = lock.withLock { held.removeValue(forKey: origin) } }
    func connections() -> [Connection] {
        lock.withLock { held.values.map(\.1) }.sorted { $0.title < $1.title }
    }
    func beginRenewal(of origin: URL, now: Date, patience: TimeInterval) -> String? {
        lock.withLock {
            if let turn = turns[origin], now.timeIntervalSince(turn.1) <= patience { return nil }
            let turn = UUID().uuidString
            turns[origin] = (turn, now)
            return turn
        }
    }
    func endRenewal(of origin: URL, turn: String) {
        lock.withLock { if turns[origin]?.0 == turn { turns[origin] = nil } }
    }
}
