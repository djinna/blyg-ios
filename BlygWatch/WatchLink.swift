import Foundation
import WatchConnectivity

nonisolated enum WatchLinkError: Error {
    case unreachable
    case phone(String)
}

/// The watch half of WatchConnectivity. The watch holds no token: it asks the iPhone to post.
/// Shared by the screens and the Siri intent, which can run while no screen exists.
nonisolated final class WatchLink: NSObject, WCSessionDelegate, @unchecked Sendable {
    static let shared = WatchLink()

    /// Called on the main queue when the iPhone sends a new list of blygs.
    var onBlygs: (@MainActor ([WatchBlyg]) -> Void)?
    private let activated = AsyncGate()

    func start() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        session.delegate = self
        if session.activationState != .activated { session.activate() } else { activated.open() }
    }

    private static let savedKey = "blygsFromPhone"

    /// The last list the iPhone sent, or the last non-empty one this watch kept (origins and titles, never a token).
    /// The system's copy can read empty before activation or while the iPhone app isn't running. If the iPhone has
    /// really disconnected every blyg, a post still gets its plain answer from the iPhone: not connected.
    func blygs() -> [WatchBlyg] {
        guard WCSession.isSupported() else { return [] }
        let fromPhone = WatchBlyg.read(context: WCSession.default.receivedApplicationContext)
        if !fromPhone.isEmpty {
            UserDefaults.standard.set(WatchBlyg.context(fromPhone), forKey: Self.savedKey)
            return fromPhone
        }
        return WatchBlyg.read(context: UserDefaults.standard.dictionary(forKey: Self.savedKey) ?? [:])
    }

    func send(_ post: WatchPost) async throws(WatchLinkError) -> Void {
        guard WCSession.isSupported() else { throw .unreachable }
        start()
        await activated.wait()
        let session = WCSession.default
        guard session.isReachable else { throw .unreachable }
        let message = post.message
        // A phone that never answers (out of range, or Blyglet can't start) must not leave "Posting…" up forever.
        // Trying again is safe: the iPhone posts each draft id once.
        let reply: WatchReply? = await withCheckedContinuation { continuation in
            let once = Once(continuation)
            nonisolated(unsafe) let message = message
            session.sendMessage(message, replyHandler: { answer in
                nonisolated(unsafe) let answer = answer
                once.resume(WatchReply(message: answer))
            }, errorHandler: { _ in once.resume(nil) })
            DispatchQueue.global().asyncAfter(deadline: .now() + 30) { once.resume(nil) }
        }
        switch reply {
        case .posted: return
        case .failed(let words): throw .phone(words)
        case nil: throw .unreachable
        }
    }

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        if activationState == .activated { activated.open() }
        publishBlygs()
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) { publishBlygs() }

    private func publishBlygs() {
        let list = blygs()
        Task { @MainActor in onBlygs?(list) }
    }
}

/// Lets callers wait, without blocking a thread, until the session has activated.
nonisolated final class AsyncGate: @unchecked Sendable {
    private let lock = NSLock()
    private var isOpen = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func open() {
        let toResume = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
            isOpen = true
            defer { waiting = [] }
            return waiting
        }
        toResume.forEach { $0.resume() }
    }

    func wait() async {
        await withCheckedContinuation { continuation in
            let resumeNow = lock.withLock { () -> Bool in
                if isOpen { return true }
                waiting.append(continuation)
                return false
            }
            if resumeNow { continuation.resume() }
        }
    }
}

/// Resumes a continuation the first time it is asked to, however many answers arrive.
nonisolated final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<WatchReply?, Never>?

    init(_ continuation: CheckedContinuation<WatchReply?, Never>) { self.continuation = continuation }

    func resume(_ value: WatchReply?) {
        let taken = lock.withLock { () -> CheckedContinuation<WatchReply?, Never>? in
            defer { continuation = nil }
            return continuation
        }
        taken?.resume(returning: value)
    }
}
