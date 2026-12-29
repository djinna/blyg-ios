import Foundation
import WatchConnectivity

/// Posts what the Apple Watch app sends, with the token in this phone's Keychain. The watch holds no token.
actor WatchPostHandler {
    private let tokens: any TokenStore
    private let transport: any HTTPTransport
    private let log: WatchPostLog
    /// One per draft id, not one for all: the same words in a new draft are a new post.
    private var unfinished: [String: UnfinishedPost] = [:]
    private var running: [String: Task<WatchReply, Never>] = [:]

    /// `directory` keeps how far each post got (`WatchPostLog`); without one it's forgotten when the app closes.
    init(tokens: any TokenStore, transport: any HTTPTransport, directory: URL? = nil) {
        log = WatchPostLog(directory: directory)
        self.tokens = tokens
        self.transport = transport
    }

    /// The blygs the watch may choose from.
    nonisolated func blygs() -> [WatchBlyg] {
        tokens.connections().map { WatchBlyg(origin: $0.origin, title: $0.title) }
    }

    /// A draft id that already posted answers "posted" without posting again (a retry after a lost answer);
    /// a draft id still posting shares that one post. A failed draft tried again carries on from where it stopped, and one that
    /// may have been published is looked up in its Studio first, also after the app was closed in between.
    func handle(_ post: WatchPost) async -> WatchReply {
        if log.isPosted(post) { return .posted }
        if let task = running[post.id] { return await task.value }
        let task = Task { await publish(post) }
        running[post.id] = task
        let reply = await task.value
        running[post.id] = nil
        if reply == .posted {
            log.notePosted(post)
            unfinished[post.id] = nil
        }
        return reply
    }

    private func publish(_ post: WatchPost) async -> WatchReply {
        guard let connection = tokens.connections().first(where: { $0.origin == post.origin }),
              let token = tokens.token(for: post.origin) else {
            return .failed(WatchWire.notConnected)
        }
        let draft = PostDraft(text: post.text)
        if draft.isEmpty { return .failed("There was nothing to post.") }
        let poster = Poster(client: StudioClient(api: connection.api, token: token, transport: transport), origin: post.origin)
        do throws(PostFailure) {
            _ = try await poster.post(draft, unfinished: await unfinished(for: post, as: .init(api: connection.api, origin: post.origin, draft: draft)))
            return .posted
        } catch {
            return .failed(Poster.describe(error, blygTitle: connection.title))
        }
    }

    private func unfinished(for post: WatchPost, as draft: UnfinishedPost.Post) async -> UnfinishedPost {
        if let known = unfinished[post.id] { return known }
        let made = UnfinishedPost { [log] in log.keep($0, for: post) }
        unfinished[post.id] = made
        if let earlier = log.sent(for: post) { await made.keep(earlier, for: draft) }
        return made
    }
}

/// The iPhone half of WatchConnectivity: tells the watch which blygs are connected, and answers its posts.
nonisolated final class WatchBridge: NSObject, WCSessionDelegate, @unchecked Sendable {
    private let handler: WatchPostHandler

    init(handler: WatchPostHandler) {
        self.handler = handler
        super.init()
    }

    func start() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    /// Sends the connected blygs' origins and titles, never a token. The watch keeps the latest.
    func publish() {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated else { return }
        try? WCSession.default.updateApplicationContext(WatchBlyg.context(handler.blygs()))
    }

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        publish()
    }

    func sessionWatchStateDidChange(_ session: WCSession) { publish() }
    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionDidDeactivate(_ session: WCSession) { session.activate() }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        guard let post = WatchPost(message: message) else {
            replyHandler(WatchReply.failed("Blyglet on your iPhone didn't understand that. Update both apps.").message)
            return
        }
        nonisolated(unsafe) let reply = replyHandler
        Task { reply(await handler.handle(post).message) }
    }
}
