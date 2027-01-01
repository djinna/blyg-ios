import Foundation
import Testing
@testable import Blyg

/// A Studio's sign-in and API as strict as the real one (tried on the sandbox, Studio 0.88.0): a refresh token works once, and
/// one that comes back ends the sign-in.
final class SignInStudio: HTTPTransport, @unchecked Sendable {
    enum Trouble { case offline, answerLost, down }

    private let lock = NSLock()
    private var refresh: String?, access: Set<String> = [], count = 0
    private var asked: [URLRequest] = []
    private var troubles: [Trouble] = []
    /// How long a renewal takes, so that others arrive while it's under way.
    var renewalTakes: Duration = .zero
    var metadata = #"{"issuer":"https://sample.example/studio/auth","authorization_endpoint":"https://sample.example/studio/auth/oauth2/authorize","token_endpoint":"https://sample.example/studio/auth/oauth2/token","registration_endpoint":"https://sample.example/studio/auth/oauth2/register","revocation_endpoint":"https://sample.example/studio/auth/oauth2/revoke","scopes_supported":["openid","offline_access","owner:read","owner:private","owner:draft","owner:publish","owner:manage"]}"#
    var metadataStatus = 200

    var requests: [URLRequest] { lock.withLock { asked } }
    var renewals: Int { bodies("token").filter { $0["grant_type"] == "refresh_token" }.count }
    func next(_ trouble: Trouble...) { lock.withLock { troubles = trouble } }
    func refuseAccess() { lock.withLock { access = [] } }
    /// The owner revoked it on the Client access page.
    func revoke() { lock.withLock { refresh = nil; access = [] } }

    func bodies(_ last: String) -> [[String: String]] {
        requests.filter { $0.url?.lastPathComponent == last }.map { request in
            var parts = URLComponents()
            parts.percentEncodedQuery = request.httpBody.map { String(decoding: $0, as: UTF8.self) }
            return Dictionary((parts.queryItems ?? []).map { ($0.name, $0.value ?? "") }) { $1 }
        }
    }

    private func issue() -> String {
        count += 1
        let claims = Data(#"{"grantExpires":\#(Int(Date.now.timeIntervalSince1970) + 90 * 86_400),"n":\#(count)}"#.utf8).base64EncodedString()
            .replacingOccurrences(of: "=", with: "")
        let token = "h.\(claims).s"
        access.insert(token)
        refresh = "refresh-\(count)"
        return #"{"access_token":"\#(token)","refresh_token":"refresh-\#(count)","expires_in":3600}"#
    }

    /// A sign-in this Studio knows, its access ending `ends` from now.
    func grant(ends: TimeInterval) -> SignInGrant {
        lock.withLock {
            let tokens = try! JSONDecoder().decode(StudioSignIn.Tokens.self, from: Data(issue().utf8))
            return SignInGrant(clientID: "client", tokenEndpoint: URL(string: "https://sample.example/studio/auth/oauth2/token")!,
                               revocationEndpoint: URL(string: "https://sample.example/studio/auth/oauth2/revoke")!,
                               accessToken: tokens.access_token, accessEnds: .now.addingTimeInterval(ends), refreshToken: tokens.refresh_token!)
        }
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        lock.withLock { asked.append(request) }
        let url = request.url!
        func answer(_ status: Int, _ body: String) -> (Data, HTTPURLResponse) {
            (Data(body.utf8), HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }
        switch url.lastPathComponent {
        case "oauth-authorization-server": return answer(metadataStatus, metadata)
        case "register": return answer(201, #"{"client_id":"client"}"#)
        case "revoke": revoke(); return answer(200, "{}")
        case "token":
            let sent = bodies("token").last ?? [:]
            guard sent["grant_type"] == "refresh_token" else { return answer(200, lock.withLock { issue() }) }
            try await Task.sleep(for: renewalTakes)
            let trouble = lock.withLock { troubles.isEmpty ? nil : troubles.removeFirst() }
            if trouble == .offline { throw URLError(.notConnectedToInternet) }
            if trouble == .down { return answer(503, "{}") }
            let body: String? = lock.withLock {
                guard sent["refresh_token"] == refresh else { refresh = nil; access = []; return nil }
                return issue()
            }
            if trouble == .answerLost { throw URLError(.networkConnectionLost) }
            return body.map { answer(200, $0) } ?? answer(400, #"{"error":"invalid_grant"}"#)
        default:
            let token = request.value(forHTTPHeaderField: "Authorization")?.replacingOccurrences(of: "Bearer ", with: "") ?? ""
            guard lock.withLock({ access.contains(token) }) else { return answer(401, #"{"code":"unauthorized","message":"unauthorized"}"#) }
            return answer(200, #"{"contractVersion":"7.10.0","endpoints":{"publicBase":"https://sample.example","studio":"https://sample.example/studio","api":"https://sample.example/api"},"scopes":["owner:read","owner:draft","owner:publish","owner:manage"]}"#)
        }
    }
}

struct SignInTests {
    static let origin = URL(string: "https://sample.example/")!
    static let api = URL(string: "https://sample.example/api")!

    private func connected(_ studio: SignInStudio, ends: TimeInterval) throws -> (MemoryTokenStore, SignInKeeper) {
        let tokens = MemoryTokenStore()
        try tokens.save(.signedIn(studio.grant(ends: ends)), for: Self.origin, title: "Sample", api: Self.api)
        return (tokens, SignInKeeper(origin: Self.origin, tokens: tokens, transport: studio))
    }

    // MARK: Signing in

    @Test func theSheetOpensStudiosPageWithWhatStudioNeeds() async throws {
        let studio = SignInStudio()
        let attempt = try await StudioSignIn(origin: Self.origin, transport: studio).begin()
        let sent = Dictionary(uniqueKeysWithValues: URLComponents(url: attempt.page, resolvingAgainstBaseURL: false)!.queryItems!.map { ($0.name, $0.value!) })
        #expect(attempt.page.absoluteString.hasPrefix("https://sample.example/studio/auth/oauth2/authorize?"))
        #expect(sent["resource"] == "https://sample.example/api", "without it the token is for Studio's MCP server")
        #expect(sent["scope"] == "owner:read owner:draft owner:publish owner:manage offline_access")
        #expect(sent["redirect_uri"] == "net.jdbb.blyg:/signed-in")
        #expect(sent["code_challenge"] == StudioSignIn.challenge(for: attempt.verifier) && sent["code_challenge_method"] == "S256")
        #expect(attempt.verifier.count == 43 && attempt.state.count == 43 && attempt.state != attempt.verifier)
        // RFC 7636, appendix B.
        #expect(StudioSignIn.challenge(for: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk") == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
    }

    @Test(arguments: ["https://elsewhere.example/token", "http://sample.example/token", "https://sample.example:8443/token"])
    func aStudioThatSendsTheKeysElsewhereIsRefused(_ endpoint: String) async throws {
        let studio = SignInStudio()
        studio.metadata = studio.metadata.replacingOccurrences(of: "https://sample.example/studio/auth/oauth2/token", with: endpoint)
        await #expect(throws: StudioSignIn.notOffered) { try await StudioSignIn(origin: Self.origin, transport: studio).begin() }
        #expect(studio.requests.count == 1, "nothing was sent after its first answer")
    }

    @Test func aBlygWithoutSignInSaysSo() async throws {
        let studio = SignInStudio()
        studio.metadataStatus = 404
        await #expect(throws: StudioSignIn.notOffered) { try await StudioSignIn(origin: Self.origin, transport: studio).begin() }
    }

    @Test func onlyTheAnswerToThisSignInIsTaken() async throws {
        let studio = SignInStudio()
        let signIn = StudioSignIn(origin: Self.origin, transport: studio)
        let attempt = try await signIn.begin()
        func answer(_ query: String) -> URL { URL(string: "net.jdbb.blyg://signed-in?\(query)")! }
        let iss = "iss=https%3A%2F%2Fsample.example%2Fstudio%2Fauth"
        await #expect(throws: StudioSignIn.unclear) { try await signIn.finish(attempt, with: answer("code=c&state=other&\(iss)")) }
        await #expect(throws: StudioSignIn.unclear) { try await signIn.finish(attempt, with: answer("code=c&state=\(attempt.state)&iss=https%3A%2F%2Felsewhere.example")) }
        await #expect(throws: StudioSignIn.denied) { try await signIn.finish(attempt, with: answer("error=access_denied&state=\(attempt.state)&\(iss)")) }
        #expect(studio.bodies("token").isEmpty)
        let grant = try await signIn.finish(attempt, with: answer("code=the%2Bcode&state=\(attempt.state)&\(iss)"))
        #expect(studio.bodies("token").first?["code"] == "the+code" && studio.bodies("token").first?["code_verifier"] == attempt.verifier)
        #expect(grant.accessEnds.timeIntervalSinceNow > 3500 && grant.refreshToken == "refresh-1")
    }

    // MARK: Renewing

    @Test func aGoodTokenIsUsedAsItIs() async throws {
        let studio = SignInStudio()
        let (tokens, keeper) = try connected(studio, ends: 3600)
        #expect(try await keeper.accessToken() == tokens.token(for: Self.origin))
        #expect(studio.requests.isEmpty)
    }

    @Test func manyAskingAtOnceRenewItOnce() async throws {
        let studio = SignInStudio()
        studio.renewalTakes = .milliseconds(150)
        let (tokens, keeper) = try connected(studio, ends: 60)
        let got = try await withThrowingTaskGroup(of: String.self) { group in
            for _ in 0..<20 { group.addTask { try await keeper.accessToken() } }
            return try await group.reduce(into: Set<String>()) { $0.insert($1) }
        }
        #expect(studio.renewals == 1, "a second would end the sign-in")
        #expect(got == [try #require(tokens.token(for: Self.origin))])
        #expect(tokens.credential(for: Self.origin)?.grant?.refreshToken == "refresh-2")
    }

    @Test func aRequestGivenUpDoesntCutTheRenewalOff() async throws {
        let studio = SignInStudio()
        studio.renewalTakes = .milliseconds(200)
        let (tokens, keeper) = try connected(studio, ends: 60)
        let asking = Task { try await keeper.accessToken() }
        while studio.renewals == 0 { try await Task.sleep(for: .milliseconds(5)) }
        asking.cancel()
        _ = await asking.result
        #expect(tokens.credential(for: Self.origin)?.grant?.refreshToken == "refresh-2", "the next key was kept")
    }

    @Test func offlineOrWithStudioDownTheTokenInHandServesUntilItsEnd() async throws {
        for trouble in [SignInStudio.Trouble.offline, .down] {
            let studio = SignInStudio()
            let (tokens, keeper) = try connected(studio, ends: 60)
            let before = tokens.token(for: Self.origin)
            studio.next(trouble)
            #expect(try await keeper.accessToken() == before)
            #expect(try await keeper.accessToken() != before, "and it's renewed once it can be")

            let late = SignInStudio()
            let (_, over) = try connected(late, ends: -5)
            late.next(trouble)
            await #expect(throws: (any Error).self) { try await over.accessToken() }
            #expect(try await !over.accessToken().isEmpty, "a failure that was nobody's word ends nothing")
        }
    }

    /// What the Studio does today. Should it allow for a lost answer, the same second try carries on.
    @Test func aLostAnswerIsAskedForAgainAtOnceAndStudioEndsTheSignIn() async throws {
        let studio = SignInStudio()
        let (_, keeper) = try connected(studio, ends: -5)
        studio.next(.answerLost)
        await #expect(throws: SignInKeeper.endedError) { try await keeper.accessToken() }
        #expect(studio.renewals == 2)
    }

    @Test func aSignInDisconnectedWhileRenewingStaysDisconnected() async throws {
        let studio = SignInStudio()
        studio.renewalTakes = .milliseconds(150)
        let (tokens, keeper) = try connected(studio, ends: 60)
        let asking = Task { try await keeper.accessToken() }
        while studio.renewals == 0 { try await Task.sleep(for: .milliseconds(5)) }
        tokens.remove(for: Self.origin)
        _ = await asking.result
        #expect(tokens.credential(for: Self.origin) == nil)
    }

    // MARK: Requests

    @Test func requestsCarryTheRenewedToken() async throws {
        let studio = SignInStudio()
        let (tokens, _) = try connected(studio, ends: 60)
        let client = try #require(tokens.client(for: Self.origin, api: Self.api, transport: studio))
        _ = try await client.getCapabilities()
        #expect(studio.requests.last?.value(forHTTPHeaderField: "Authorization") == "Bearer \(tokens.token(for: Self.origin)!)")
        #expect(client.token != tokens.token(for: Self.origin))
    }

    @Test func aTokenRefusedEarlyIsRenewedAndTheRequestSentOnceMore() async throws {
        let studio = SignInStudio()
        let (tokens, _) = try connected(studio, ends: 3600)
        let client = try #require(tokens.client(for: Self.origin, api: Self.api, transport: studio))
        studio.refuseAccess()
        _ = try await client.getCapabilities()
        #expect(studio.requests.map { $0.url!.lastPathComponent } == ["capabilities", "token", "capabilities"])
        studio.revoke()
        await #expect(throws: SignInKeeper.endedError) { try await client.getCapabilities() }
    }

    @Test func aPastedTokenIsNeverRenewed() async throws {
        let studio = SignInStudio()
        let tokens = MemoryTokenStore()
        try tokens.save("pasted", for: Self.origin, title: "Sample", api: Self.api)
        let client = try #require(tokens.client(for: Self.origin, api: Self.api, transport: studio))
        await #expect(throws: StudioError.self) { try await client.getCapabilities() }
        #expect(studio.requests.count == 1)
    }

    // MARK: Keeping it

    @Test func aPastedTokenIsKeptAsEarlierBuildsKeptIt() throws {
        #expect(try StudioCredential.pasted("abc.def.ghi").stored == "abc.def.ghi")
        #expect(StudioCredential(stored: "abc.def.ghi") == .pasted("abc.def.ghi"))
        let grant = StudioCredential.signedIn(SignInStudio().grant(ends: 3600))
        #expect(StudioCredential(stored: try grant.stored).grant?.refreshToken == "refresh-1")
    }

    @Test func theKeychainGivesOneTurnAtATimeToRenew() throws {
        let origin = URL(string: "https://turns-\(UUID().uuidString.lowercased()).example/")!
        let app = KeychainTokenStore(), sheet = KeychainTokenStore(), now = Date.now
        let first = try #require(app.beginRenewal(of: origin, now: now, patience: 75))
        #expect(sheet.beginRenewal(of: origin, now: now.addingTimeInterval(70), patience: 75) == nil)
        sheet.endRenewal(of: origin, turn: "someone else's")
        #expect(sheet.beginRenewal(of: origin, now: now.addingTimeInterval(70), patience: 75) == nil, "only its holder gives it back")
        // Its holder was ended by iOS: taken over, and the old turn gives nothing back.
        let second = try #require(sheet.beginRenewal(of: origin, now: now.addingTimeInterval(80), patience: 75))
        app.endRenewal(of: origin, turn: first)
        #expect(app.beginRenewal(of: origin, now: now.addingTimeInterval(81), patience: 75) == nil)
        sheet.endRenewal(of: origin, turn: second)
        let third = try #require(app.beginRenewal(of: origin, now: now.addingTimeInterval(82), patience: 75))
        app.endRenewal(of: origin, turn: third)
    }

    @Test func theKeychainKeepsARenewedSignInAndANewName() throws {
        let origin = URL(string: "https://kept-\(UUID().uuidString.lowercased()).example/")!
        let store = KeychainTokenStore(), studio = SignInStudio()
        defer { store.remove(for: origin) }
        let old = studio.grant(ends: 60), new = studio.grant(ends: 3600)
        try store.save(.signedIn(old), for: origin, title: "Before", api: StudioClient.apiBase(forOrigin: origin))
        try store.rename(origin, to: "After")
        try store.replace(old, with: new, for: origin)
        #expect(store.credential(for: origin)?.grant?.refreshToken == new.refreshToken)
        #expect(store.connections().first { $0.origin == origin }?.title == "After")
        try store.replace(old, with: old, for: origin)
        #expect(store.credential(for: origin)?.grant?.refreshToken == new.refreshToken, "signed in again since: the late answer is dropped")
        store.remove(for: origin)
        try store.replace(new, with: new, for: origin)
        #expect(store.credential(for: origin) == nil)
    }

    // MARK: The app

    @MainActor private func model(_ studio: SignInStudio, _ tokens: MemoryTokenStore) async throws -> LibraryModel {
        let model = LibraryModel(store: nil, fetcher: FakeFetcher.sample(), tokens: tokens, transport: studio)
        _ = try await model.add("sample.example")
        return model
    }

    @MainActor @Test func signingInConnectsTheBlygAndDisconnectingTellsStudio() async throws {
        let studio = SignInStudio(), tokens = MemoryTokenStore()
        let model = try await model(studio, tokens)
        let done = try await model.signIn(Self.origin) { page in
            let state = URLComponents(url: page, resolvingAgainstBaseURL: false)!.queryItems!.first { $0.name == "state" }!.value!
            return URL(string: "\(StudioSignIn.callback)?code=c&state=\(state)")
        }
        #expect(done && model.isConnected(Self.origin))
        let access = try #require(model.blyg(Self.origin)?.studioAccess)
        #expect(access.signedIn == true && access.canPublish && access.lastsWhileUsed(now: .now) && access.notice(now: .now) == .none)
        model.disconnect(Self.origin)
        #expect(tokens.credential(for: Self.origin) == nil)
        while studio.bodies("revoke").isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        #expect(studio.bodies("revoke").first?["token"] == "refresh-1")
    }

    @MainActor @Test func closingStudiosPageChangesNothing() async throws {
        let studio = SignInStudio(), tokens = MemoryTokenStore()
        let model = try await model(studio, tokens)
        #expect(try await model.signIn(Self.origin) { _ in nil } == false)
        #expect(!model.isConnected(Self.origin) && studio.bodies("token").isEmpty)
    }

    /// Before Studio 0.84 a sign-in ends 30 days after the password was typed, however often it's renewed.
    @Test func anOlderStudiosSignInShowsItsEnd() {
        let now = Date.now
        let old = StudioAccess(canRead: true, canManage: true, tokenEnds: now.addingTimeInterval(30 * 86_400), signedIn: true)
        #expect(!old.lastsWhileUsed(now: now))
        #expect(old.notice(now: now.addingTimeInterval(26 * 86_400)) != .none)
        #expect(!StudioAccess(canRead: true, canManage: true, tokenEnds: now.addingTimeInterval(90 * 86_400)).lastsWhileUsed(now: now), "a pasted token")
    }
}
