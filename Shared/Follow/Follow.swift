import Foundation
import Security

/// A follow asked for in the Share extension. The extension can't open the app or write its library (no App
/// Group), so it leaves this in the Keychain and the app follows it when it next opens.
nonisolated struct FollowRequest: Codable, Sendable, Equatable {
    /// The blyg's identity origin, as the extension resolved it.
    var address: URL
    var title: String
    var asked: Date
    /// Times the app has tried to follow it and failed.
    var tries = 0

    /// Asking again is a new request, with its own tries.
    var id: String { "\(address.absoluteString) \(asked.timeIntervalSinceReferenceDate)" }
}

/// What the app and the Share extension tell each other about following. The extension writes requests; the app
/// reads and clears them, and writes the addresses it follows.
nonisolated protocol FollowStore: Sendable {
    /// Waiting requests, oldest first.
    func requests() -> [FollowRequest]
    /// Saves a request, replacing any for the same address.
    func save(_ request: FollowRequest) throws
    /// Writes back, or drops, only the request with this `id`: the extension may have replaced it with a new tap
    /// since it was read.
    func update(_ request: FollowRequest) throws
    func remove(_ request: FollowRequest)
    /// Drops whatever is waiting for this address.
    func removeRequest(_ address: URL)
    func followed() -> Set<URL>
    func saveFollowed(_ addresses: Set<URL>) throws
}

/// What the share sheet says about the blyg a shared page belongs to.
nonisolated enum FollowOffer: Sendable, Equatable {
    case offer(address: URL, title: String)
    /// Asked for, and waiting for the app to open.
    case requested(title: String)
    case followed(title: String)

    /// Nothing left to do about it here.
    var isSettled: Bool {
        if case .offer = self { false } else { true }
    }

    /// Resolves `page` as Add a blyg would (spec §12.1). Nil for a page that isn't a blyg's, a plain feed's
    /// included, and when its site can't be reached.
    @concurrent static func check(_ page: URL, fetcher: any Fetching, store: any FollowStore) async -> FollowOffer? {
        guard let found = try? await Resolver(fetcher: fetcher, blygsOnly: true).resolve(page.absoluteString) else { return nil }
        let named = found.manifest.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let title = named.isEmpty ? BlygURL.short(found.origin.absoluteString) : named
        if store.followed().contains(found.origin) { return .followed(title: title) }
        if store.requests().contains(where: { $0.address == found.origin }) { return .requested(title: title) }
        return .offer(address: found.origin, title: title)
    }
}

/// The Keychain, in the access group the tokens use (see `KeychainTokenStore`). One item per request, so the
/// extension adding one and the app clearing another can't overwrite each other, and one for the followed list.
nonisolated struct KeychainFollowStore: FollowStore {
    var requestService = "net.jdbb.blyg.follow-request"
    var followedService = "net.jdbb.blyg.followed"

    private func query(_ service: String, _ account: String? = nil) -> [String: Any] {
        var q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecUseDataProtectionKeychain as String: true,
        ]
        if let account { q[kSecAttrAccount as String] = account }
        return q
    }

    /// The one item holding this very request: its `id` is kept beside it, so a write can be conditional on it.
    private func query(_ request: FollowRequest) -> [String: Any] {
        var q = query(requestService, request.address.absoluteString)
        q[kSecAttrGeneric as String] = Data(request.id.utf8)
        return q
    }

    private func write(_ data: Data, _ service: String, _ account: String, id: String? = nil) throws {
        var fields: [String: Any] = [kSecValueData as String: data]
        if let id { fields[kSecAttrGeneric as String] = Data(id.utf8) }
        let update = SecItemUpdate(query(service, account) as CFDictionary, fields as CFDictionary)
        if update == errSecSuccess { return }
        guard update == errSecItemNotFound else { throw TokenStoreError.keychain(update) }
        var add = query(service, account).merging(fields) { $1 }
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(add as CFDictionary, nil)
        guard status == errSecSuccess else { throw TokenStoreError.keychain(status) }
    }

    private func read(_ service: String, _ account: String) -> Data? {
        var q = query(service, account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }

    func requests() -> [FollowRequest] {
        // The accounts first, then each one's data: the Keychain won't return data for every match at once.
        var q = query(requestService)
        q[kSecReturnAttributes as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitAll
        var result: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess,
              let items = result as? [[String: Any]] else { return [] }
        return items.compactMap { $0[kSecAttrAccount as String] as? String }
            .compactMap { read(requestService, $0) }
            .compactMap { try? JSONDecoder().decode(FollowRequest.self, from: $0) }
            .sorted { $0.asked < $1.asked }
    }

    func save(_ request: FollowRequest) throws {
        try write(JSONEncoder().encode(request), requestService, request.address.absoluteString, id: request.id)
    }

    func update(_ request: FollowRequest) throws {
        let fields = [kSecValueData as String: try JSONEncoder().encode(request)]
        let status = SecItemUpdate(query(request) as CFDictionary, fields as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw TokenStoreError.keychain(status) }
    }

    func remove(_ request: FollowRequest) {
        SecItemDelete(query(request) as CFDictionary)
    }

    func removeRequest(_ address: URL) {
        SecItemDelete(query(requestService, address.absoluteString) as CFDictionary)
    }

    func followed() -> Set<URL> {
        read(followedService, "followed").flatMap { try? JSONDecoder().decode(Set<URL>.self, from: $0) } ?? []
    }

    func saveFollowed(_ addresses: Set<URL>) throws {
        try write(JSONEncoder().encode(addresses), followedService, "followed")
    }
}

/// For tests, UI tests and screenshots: forgets everything when the app quits.
nonisolated final class MemoryFollowStore: FollowStore, @unchecked Sendable {
    private let lock = NSLock()
    private var waiting: [URL: FollowRequest] = [:]
    private var addresses: Set<URL> = []

    func requests() -> [FollowRequest] { lock.withLock { waiting.values.sorted { $0.asked < $1.asked } } }
    func save(_ request: FollowRequest) throws { lock.withLock { waiting[request.address] = request } }
    func update(_ request: FollowRequest) throws {
        lock.withLock { if waiting[request.address]?.id == request.id { waiting[request.address] = request } }
    }
    func remove(_ request: FollowRequest) {
        lock.withLock { if waiting[request.address]?.id == request.id { waiting[request.address] = nil } }
    }
    func removeRequest(_ address: URL) { _ = lock.withLock { waiting.removeValue(forKey: address) } }
    func followed() -> Set<URL> { lock.withLock { addresses } }
    func saveFollowed(_ new: Set<URL>) throws { lock.withLock { addresses = new } }
}
