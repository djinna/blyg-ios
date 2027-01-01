import CryptoKit
import Foundation
import Security

/// What the Keychain holds for a connected blyg: a token pasted from Studio's Client access page, or a sign-in, whose
/// access is good for an hour and renewed here (`SignInKeeper`).
nonisolated enum StudioCredential: Sendable, Equatable {
    case pasted(String)
    case signedIn(SignInGrant)

    /// What goes in a request's Authorization header. A sign-in's may be out of date: `SignInKeeper` renews it.
    var accessToken: String {
        switch self {
        case .pasted(let token): token
        case .signedIn(let grant): grant.accessToken
        }
    }

    var grant: SignInGrant? { if case .signedIn(let grant) = self { grant } else { nil } }

    /// A pasted token is kept as it is, as every build before sign-in kept it.
    private static let prefix = "blyglet-sign-in:"

    init(stored: String) {
        if stored.hasPrefix(Self.prefix),
           let grant = try? JSONDecoder().decode(SignInGrant.self, from: Data(stored.dropFirst(Self.prefix.count).utf8)) {
            self = .signedIn(grant)
        } else {
            self = .pasted(stored)
        }
    }

    var stored: String {
        get throws {
            switch self {
            case .pasted(let token): token
            case .signedIn(let grant): Self.prefix + String(decoding: try JSONEncoder().encode(grant), as: UTF8.self)
            }
        }
    }
}

/// A sign-in's keys. Studio takes each refresh token once: the answer to a renewal brings the next, and one used twice
/// ends the sign-in.
nonisolated struct SignInGrant: Codable, Sendable, Equatable {
    var clientID: String
    var tokenEndpoint: URL
    var revocationEndpoint: URL?
    var accessToken: String
    var accessEnds: Date
    var refreshToken: String
}

/// Signing in to a blyg's own Studio: OAuth with PKCE, in the system's sign-in sheet, so the password is typed on the
/// Studio's page and never reaches the app. Every address used is https on the blyg's own host and port.
nonisolated struct StudioSignIn: Sendable {
    let origin: URL
    let transport: any HTTPTransport

    /// Where Studio sends the sheet back to. Only the sheet that asked sees it: it isn't a URL scheme the app registers.
    static let callbackScheme = "net.jdbb.blyg"
    static let callback = "net.jdbb.blyg:/signed-in"
    /// What Studio's page names as asking.
    static let clientName = "Blyglet"
    /// The everyday boxes (`StudioBoxes`), and leave to renew.
    static let scopes = ["owner:read", "owner:draft", "owner:publish", "owner:manage"]
    static let renewing = "offline_access"

    static let notOffered = StudioError(status: 404, code: "sign-in-not-offered",
                                        message: "This blyg's Studio doesn't offer sign-in. Connect with a token instead.")
    static let denied = StudioError(status: 403, code: "sign-in-denied", message: "You chose not to allow Blyglet, so nothing was connected.")
    static let unclear = StudioError(status: 0, code: "sign-in-unclear", message: "Signing in didn't finish. Try again, or connect with a token.")

    private struct Metadata: Decodable {
        var issuer: String
        var authorization_endpoint: URL
        var token_endpoint: URL
        var registration_endpoint: URL?
        var revocation_endpoint: URL?
        var scopes_supported: [String]?
    }

    /// A sign-in under way, from the page it opens to the answer that page hands back.
    struct Attempt: Sendable {
        var page: URL
        var state: String
        var verifier: String
        var clientID: String
        var issuer: String
        var tokenEndpoint: URL
        var revocationEndpoint: URL?
    }

    /// Asks the Studio where to sign in and introduces the app to it.
    func begin() async throws -> Attempt {
        guard StudioClient.isHTTPS(origin) else { throw StudioClient.needsHTTPS }
        let issuer = origin.appending(path: "studio/auth")
        var request = URLRequest(url: issuer.appending(path: ".well-known/oauth-authorization-server"))
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await transport.send(request)
        if response.statusCode >= 500 || response.statusCode == 429 { throw StudioClient.error(status: response.statusCode, data: data) }
        guard response.statusCode == 200, let studio = try? JSONDecoder().decode(Metadata.self, from: data),
              studio.issuer == issuer.absoluteString, let registration = studio.registration_endpoint,
              [studio.authorization_endpoint, studio.token_endpoint, registration].allSatisfy({ StudioClient.sameHTTPSServer($0, origin) })
        else { throw Self.notOffered }
        let scopes = (Self.scopes + [Self.renewing]).filter { studio.scopes_supported?.contains($0) ?? true }

        var introduction = URLRequest(url: registration)
        introduction.httpMethod = "POST"
        introduction.setValue("application/json", forHTTPHeaderField: "Content-Type")
        introduction.setValue("application/json", forHTTPHeaderField: "Accept")
        introduction.httpBody = try JSONSerialization.data(withJSONObject: [
            "client_name": Self.clientName, "application_type": "native", "token_endpoint_auth_method": "none",
            "grant_types": ["authorization_code", "refresh_token"], "response_types": ["code"],
            "redirect_uris": [Self.callback], "scope": scopes.joined(separator: " "),
        ], options: [.sortedKeys])
        struct Registered: Decodable { var client_id: String }
        let (answer, registered) = try await transport.send(introduction)
        guard (200..<300).contains(registered.statusCode) else { throw StudioClient.error(status: registered.statusCode, data: answer) }
        guard let client = try? JSONDecoder().decode(Registered.self, from: answer) else { throw Self.notOffered }

        let verifier = Self.random(), state = Self.random()
        let page = studio.authorization_endpoint.absoluteString + "?" + Self.form([
            ("response_type", "code"), ("client_id", client.client_id), ("redirect_uri", Self.callback),
            ("scope", scopes.joined(separator: " ")), ("state", state), ("prompt", "consent"),
            // Without it Studio gives a token for its MCP server, which its REST API refuses.
            ("resource", StudioClient.apiBase(forOrigin: origin).absoluteString),
            ("code_challenge", Self.challenge(for: verifier)), ("code_challenge_method", "S256"),
        ])
        guard let page = URL(string: page) else { throw Self.unclear }
        return Attempt(page: page, state: state, verifier: verifier, clientID: client.client_id, issuer: studio.issuer, tokenEndpoint: studio.token_endpoint,
                       revocationEndpoint: studio.revocation_endpoint.flatMap { StudioClient.sameHTTPSServer($0, origin) ? $0 : nil })
    }

    /// Trades the page's answer for the sign-in's keys.
    func finish(_ attempt: Attempt, with answer: URL, now: Date = .now) async throws -> SignInGrant {
        let items = URLComponents(url: answer, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        guard value("state") == attempt.state, value("iss").map({ $0 == attempt.issuer }) ?? true else { throw Self.unclear }
        if let error = value("error") { throw error == "access_denied" ? Self.denied : Self.unclear }
        guard let code = value("code") else { throw Self.unclear }
        let (data, response) = try await transport.send(Self.post(attempt.tokenEndpoint, [
            ("grant_type", "authorization_code"), ("code", code), ("client_id", attempt.clientID),
            ("redirect_uri", Self.callback), ("code_verifier", attempt.verifier),
        ]))
        guard response.statusCode == 200, let tokens = try? JSONDecoder().decode(Tokens.self, from: data), let refresh = tokens.refresh_token
        else { throw Self.unclear }
        return SignInGrant(clientID: attempt.clientID, tokenEndpoint: attempt.tokenEndpoint, revocationEndpoint: attempt.revocationEndpoint,
                           accessToken: tokens.access_token, accessEnds: now.addingTimeInterval(tokens.expires_in), refreshToken: refresh)
    }

    /// Tells the Studio the sign-in is over, so it leaves the list on its Client access page. Nothing waits for it.
    static func end(_ grant: SignInGrant, transport: any HTTPTransport) async {
        guard let endpoint = grant.revocationEndpoint else { return }
        _ = try? await transport.send(post(endpoint, [
            ("token", grant.refreshToken), ("token_type_hint", "refresh_token"), ("client_id", grant.clientID),
        ]))
    }

    struct Tokens: Decodable {
        var access_token: String
        var refresh_token: String?
        var expires_in: Double
    }

    static func post(_ url: URL, _ fields: [(String, String)]) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = Data(form(fields).utf8)
        return request
    }

    static func form(_ fields: [(String, String)]) -> String {
        let plain = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return fields.map { "\($0.0)=\($0.1.addingPercentEncoding(withAllowedCharacters: plain) ?? "")" }.joined(separator: "&")
    }

    static func challenge(for verifier: String) -> String { base64URL(Data(SHA256.hash(data: Data(verifier.utf8)))) }

    private static func random() -> String {
        base64URL(SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) })
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

/// Hands each request a token that still works, renewing a sign-in's when it's nearly over. The app, the share sheet and
/// a post from the watch can all want that at once, and the same refresh token sent twice ends the sign-in, so one
/// renews while the others wait for what it brings (`TokenStore.beginRenewal`).
nonisolated struct SignInKeeper: Sendable {
    let origin: URL
    let tokens: any TokenStore
    let transport: any HTTPTransport
    var now: @Sendable () -> Date = { .now }

    /// Renewed this long before its end. Until then a renewal that can't get through does no harm.
    static let margin: TimeInterval = 600
    /// Longer than one renewal can take: two tries of the transport's 30 s each.
    static let patience: TimeInterval = 75

    /// Studio's word that the sign-in is over: unused for 90 days, ended in Studio, or its key used twice.
    static let ended = "sign-in-ended"
    static let endedError = StudioError(status: 401, code: ended, message: "Your sign-in to this Studio has ended. Sign in again.")

    /// `refused`: a token the Studio has just refused, so it's renewed whatever its end says.
    func accessToken(refused: String? = nil) async throws -> String {
        guard let credential = tokens.credential(for: origin) else {
            throw StudioError(status: 0, code: "no-token", message: "This phone's Keychain didn't give Blyglet your sign-in. Unlock the phone and try again, or sign in again.")
        }
        guard let grant = credential.grant, !isGood(grant, refused: refused) else { return credential.accessToken }
        // A task of its own: a view that goes away cancels its request, and a renewal cut off loses the next refresh token.
        return try await Task.detached { try await renewed(refused: refused) }.value
    }

    private func isGood(_ grant: SignInGrant, refused: String?) -> Bool {
        grant.accessToken != refused && grant.accessEnds.timeIntervalSince(now()) > Self.margin
    }

    private func renewed(refused: String?) async throws -> String {
        let waitingSince = ContinuousClock.now
        var turn: String?
        while turn == nil {
            turn = tokens.beginRenewal(of: origin, now: now(), patience: Self.patience)
            if turn != nil { break }
            guard ContinuousClock.now - waitingSince < .seconds(Self.patience) else {
                throw StudioError(status: 0, code: "sign-in-busy", message: "Renewing your sign-in took too long. Try again.")
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        defer { if let turn { tokens.endRenewal(of: origin, turn: turn) } }
        // Read again now that it's this one's turn: whoever had it before may have renewed it, or disconnected.
        guard let credential = tokens.credential(for: origin) else { throw Self.endedError }
        guard let grant = credential.grant, !isGood(grant, refused: refused) else { return credential.accessToken }
        do {
            return try await StaysAwake.while("Renewing your Studio sign-in") { try await renew(grant) }
        } catch let error as StudioError where error.code == Self.ended {
            throw error
        } catch {
            // Offline, or the Studio is down: the token in hand works until its own end.
            guard grant.accessToken != refused, grant.accessEnds > now() else { throw error }
            return grant.accessToken
        }
    }

    private func renew(_ grant: SignInGrant) async throws -> String {
        let request = StudioSignIn.post(grant.tokenEndpoint, [
            ("grant_type", "refresh_token"), ("refresh_token", grant.refreshToken), ("client_id", grant.clientID),
        ])
        let data: Data, response: HTTPURLResponse
        do {
            (data, response) = try await transport.send(request)
        } catch let error as URLError where error.code == .networkConnectionLost || error.code == .timedOut {
            // The Studio may have renewed it and the answer been lost. At once is the best time to ask again: a Studio that
            // allows for this allows a minute or so.
            (data, response) = try await transport.send(request)
        }
        struct Refusal: Decodable { var error: String }
        guard response.statusCode == 200, let fresh = try? JSONDecoder().decode(StudioSignIn.Tokens.self, from: data) else {
            let refusal = try? JSONDecoder().decode(Refusal.self, from: data)
            if refusal?.error == "invalid_grant" || refusal?.error == "invalid_client" { throw Self.endedError }
            throw StudioError(status: response.statusCode, code: "sign-in-not-renewed",
                              message: "The Studio couldn't renew your sign-in (it answered \(response.statusCode)). Try again in a minute.")
        }
        var next = grant
        next.accessToken = fresh.access_token
        next.accessEnds = now().addingTimeInterval(fresh.expires_in)
        next.refreshToken = fresh.refresh_token ?? grant.refreshToken
        try tokens.replace(grant, with: next, for: origin)
        return next.accessToken
    }
}

/// Asks iOS not to suspend the app or the share sheet until something short is done.
nonisolated enum StaysAwake {
    static func `while`<T: Sendable>(_ reason: String, _ work: @Sendable () async throws -> T) async rethrows -> T {
        let done = DispatchSemaphore(value: 0)
        // iOS holds off for as long as this block runs, and calls it a second time, with true, when it can't any longer.
        ProcessInfo.processInfo.performExpiringActivity(withReason: reason) { expired in
            if expired { done.signal() } else { done.wait() }
        }
        defer { done.signal() }
        return try await work()
    }
}
